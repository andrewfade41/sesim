import CryptoKit
import Foundation
import Security

/// Ses bankasını eğitim sunucusuna (sunucu/worker) gönderir, durumu sorar ve hazır modeli indirir.
/// Android'deki VoiceTraining.kt ile aynı protokol: 8 MB'lık parçalar, kopan yükleme eksik parçalardan sürer.
struct TrainingStatus: Equatable {
    let id: String
    let state: String          // yukleniyor | sirada | egitiliyor | hazir | hata
    let progress: Double
    let message: String
    let minutesLeft: Int?
    let modelBytes: Int?
    var uploadedParts: [Int] = []
    var partCount = 0
    var partSize = 0
}

struct TrainingRights: Equatable { let limit: Int; let used: Int; let left: Int; let code: String }

enum TrainingError: LocalizedError {
    case notFound
    case server(String)
    var errorDescription: String? {
        switch self {
        case .notFound: return "İş sunucuda bulunamadı"
        case .server(let m): return m
        }
    }
}

final class VoiceTraining: @unchecked Sendable {
    static let defaultServer = "https://egitim.boralabs.app"
    private let defaults = UserDefaults.standard
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 120
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    /// Sunucu adresi; yalnızca hata ayıklama sürümünde "egitim_sunucu" ayarıyla değiştirilebilir (yerel deneme).
    private var server: String {
        #if DEBUG
        if let s = defaults.string(forKey: "egitim_sunucu"), !s.isEmpty { return s }
        #endif
        return Self.defaultServer
    }

    /// Cihazın eğitim hakkı için anonim kimliği: Anahtar Zinciri'nde saklanan rastgele bir kimliğin SHA-256 özeti.
    /// Anahtar Zinciri uygulama silinip yeniden kurulsa da korunur. Ham kimlik telefondan çıkmaz.
    private lazy var deviceHash: String = {
        let key = "sesim.cihaz"
        var id = Keychain.read(key)
        if id == nil { id = UUID().uuidString; Keychain.write(key, id!) }
        return Self.sha256Hex(Data("sesim-cihaz:\(id!)".utf8))
    }()

    static func sha256Hex(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    /// Ses bankası kayıtlarının parmak izi: aynı kayıtlarla ikinci kez eğitim yapılmasın diye.
    static func fingerprint(_ files: [URL]) -> String {
        var h = SHA256()
        for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            h.update(data: Data(f.lastPathComponent.utf8))
            let inner = (try? Data(contentsOf: f, options: .mappedIfSafe)).map { Data(SHA256.hash(data: $0)) } ?? Data()
            h.update(data: inner)
        }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func rights() async throws -> TrainingRights {
        let o = try await json("GET", "/v1/haklar")
        return TrainingRights(limit: o["limit"] as? Int ?? 2, used: o["kullanilan"] as? Int ?? 0,
                              left: o["kalan"] as? Int ?? 0, code: o["kod"] as? String ?? "")
    }

    var jobId: String? {
        get { defaults.string(forKey: "egitim_is") }
        set { defaults.set(newValue, forKey: "egitim_is") }
    }

    func create(size: Int, sentences: Int, version: String, fingerprint: String) async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["boyut": size, "cumle": sentences, "platform": "ios", "surum": version, "parmakizi": fingerprint])
        let o = try await json("POST", "/v1/isler", body: body, type: "application/json")
        guard let id = o["id"] as? String else { throw TrainingError.server("Geçersiz yanıt") }
        jobId = id
        return id
    }

    func status(_ id: String) async throws -> TrainingStatus { parse(try await json("GET", "/v1/isler/\(id)")) }

    /// Eksik parçaları yükler ve eğitimi başlatır.
    func upload(_ id: String, zip: URL, progress: @escaping @Sendable (Double) -> Void, cancelled: @escaping @Sendable () -> Bool) async throws {
        let s = try await status(id)
        guard s.state == "yukleniyor" else { return }
        var done = Set(s.uploadedParts)
        let h = try FileHandle(forReadingFrom: zip)
        defer { try? h.close() }
        let total = (try FileManager.default.attributesOfItem(atPath: zip.path)[.size] as? Int) ?? 0
        for n in 1...max(s.partCount, 1) {
            if cancelled() { throw CancellationError() }
            if !done.contains(n) {
                let start = (n - 1) * s.partSize
                try h.seek(toOffset: UInt64(start))
                let data = h.readData(ofLength: min(s.partSize, total - start))
                try await retry(3) { _ = try await self.json("PUT", "/v1/isler/\(id)/parca/\(n)", body: data, type: "application/octet-stream") }
                done.insert(n)
            }
            progress(Double(done.count) / Double(max(s.partCount, 1)))
        }
        try await retry(3) { _ = try await self.json("POST", "/v1/isler/\(id)/tamamla", body: Data(), type: "application/json") }
    }

    /// Hata veren eğitimi sunucudaki kayıtlarla yeniden başlatır.
    func retry(_ id: String) async throws -> TrainingStatus {
        parse(try await json("POST", "/v1/isler/\(id)/yeniden", body: Data(), type: "application/json"))
    }

    /// Hazır modeli geçici bir dosyaya indirir.
    func download(_ id: String) async throws -> URL {
        var r = URLRequest(url: URL(string: server + "/v1/isler/\(id)/model")!)
        r.timeoutInterval = 600
        let (tmp, resp) = try await session.download(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw TrainingError.server("İndirilemedi (\(code))") }
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("sesim_modeli.zip")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    /// Sunucudaki her şeyi siler (kayıtlar ve model).
    func delete(_ id: String) async throws {
        do { _ = try await json("DELETE", "/v1/isler/\(id)") } catch TrainingError.notFound {}
        if jobId == id { jobId = nil }
    }

    // MARK: HTTP

    private func json(_ method: String, _ path: String, body: Data? = nil, type: String? = nil) async throws -> [String: Any] {
        var r = URLRequest(url: URL(string: server + path)!)
        r.httpMethod = method
        r.setValue("application/json", forHTTPHeaderField: "accept")
        r.setValue(deviceHash, forHTTPHeaderField: "x-sesim-cihaz")
        if let type { r.setValue(type, forHTTPHeaderField: "content-type") }
        let (data, resp): (Data, URLResponse)
        if let body { (data, resp) = try await session.upload(for: r, from: body) } else { (data, resp) = try await session.data(for: r) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if code == 404 { throw TrainingError.notFound }
        guard (200...299).contains(code) else { throw TrainingError.server(o["hata"] as? String ?? "Sunucu hatası (\(code))") }
        return o
    }

    private func retry(_ times: Int, _ block: () async throws -> Void) async throws {
        var last: Error?
        for attempt in 0..<times {
            do { return try await block() } catch TrainingError.notFound { throw TrainingError.notFound } catch {
                last = error
                try await Task.sleep(nanoseconds: UInt64(2_000_000_000 * (attempt + 1)))
            }
        }
        throw last!
    }

    private func parse(_ o: [String: Any]) -> TrainingStatus {
        TrainingStatus(
            id: o["id"] as? String ?? "",
            state: o["durum"] as? String ?? "",
            progress: o["ilerleme"] as? Double ?? 0,
            message: o["mesaj"] as? String ?? "",
            minutesLeft: o["kalanDakika"] as? Int,
            modelBytes: o["modelBoyutu"] as? Int,
            uploadedParts: o["yuklenenParcalar"] as? [Int] ?? [],
            partCount: o["parcaSayisi"] as? Int ?? 0,
            partSize: o["parcaBoyutu"] as? Int ?? 0)
    }
}

/// Küçük Anahtar Zinciri yardımcısı (yalnızca bu cihazda, yedeğe/iCloud'a taşınmaz).
enum Keychain {
    static func read(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func write(_ key: String, _ value: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}
