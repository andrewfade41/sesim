import Foundation

/// Kendi sesinden kaydedilmiş, olduğu gibi çalınan ifade.
struct Clip: Codable, Equatable, Identifiable {
    var file: String
    var label: String
    var id: String { file }
    enum CodingKeys: String, CodingKey { case file = "f", label = "l" }
}

/// Basit kalıcı depolama: hazır cümleler, kayıtlar, ayarlar (Android ile aynı anahtar adları).
final class Store {
    private let d = UserDefaults.standard
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    let support: URL

    init() {
        support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    }

    var clipDir: URL { dir(support.appendingPathComponent("kayitlarim")) }
    /// Ses bankası Dosyalar uygulamasında görünür (Sesim klasörü), yedeğe girer.
    var bankDir: URL { dir(docs.appendingPathComponent("ses_bankasi/wavs")) }
    var shareDir: URL { dir(FileManager.default.temporaryDirectory.appendingPathComponent("paylasim")) }

    private func dir(_ u: URL) -> URL { try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }

    var speed: Float {
        get { d.object(forKey: "hiz") as? Float ?? 1.0 }
        set { d.set(newValue, forKey: "hiz") }
    }
    var bankIndex: Int {
        get { d.integer(forKey: "banka_sira") }
        set { d.set(newValue, forKey: "banka_sira") }
    }
    var useClone: Bool {
        get { d.bool(forKey: "klon_kullan") }
        set { d.set(newValue, forKey: "klon_kullan") }
    }
    var clonePack: String? {
        get { d.string(forKey: "klon_paket") }
        set { d.set(newValue, forKey: "klon_paket") }
    }
    /// MaskGIT adım sayısı: 32 = varsayılan kalite, 16 = daha hızlı.
    var cloneSteps: Int {
        get { d.object(forKey: "klon_adim") as? Int ?? 16 }
        set { d.set(newValue, forKey: "klon_adim") }
    }
    var activeModel: String? {
        get { d.string(forKey: "aktif_model") }
        set { d.set(newValue, forKey: "aktif_model") }
    }
    var tourSeen: Bool {
        get { d.bool(forKey: "tur_goruldu") }
        set { d.set(newValue, forKey: "tur_goruldu") }
    }

    func modelNames() -> [String: String] { d.dictionary(forKey: "model_adlari") as? [String: String] ?? [:] }
    func setModelName(_ folder: String, _ name: String?) {
        var m = modelNames(); m[folder] = name; d.set(m, forKey: "model_adlari")
    }

    func phrases() -> [String] { d.stringArray(forKey: "cumleler") ?? Self.defaultPhrases }
    func savePhrases(_ l: [String]) { d.set(l, forKey: "cumleler") }

    func clips() -> [Clip] {
        guard let data = d.data(forKey: "kayitlar"), let l = try? JSONDecoder().decode([Clip].self, from: data) else { return [] }
        return l.filter { FileManager.default.fileExists(atPath: clipDir.appendingPathComponent($0.file).path) }
    }
    func saveClips(_ l: [Clip]) { d.set(try? JSONEncoder().encode(l), forKey: "kayitlar") }

    /// Ses bankasında okunacak cümleler (cumleler.txt, Android ile ortak).
    lazy var bankSentences: [String] = {
        guard let u = Bundle.main.url(forResource: "cumleler", withExtension: "txt"), let s = try? String(contentsOf: u) else { return [] }
        return s.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }()

    func bankFile(_ i: Int) -> URL { bankDir.appendingPathComponent(String(format: "cumle_%04d.wav", i + 1)) }

    /**
     Ses bankasını (ve isteğe bağlı kayıtları) eğitime hazır bir zip olarak paketler (LJSpeech/Piper biçimi):
       wavs/cumle_0001.wav ...   metadata.csv  ->  cumle_0001|Cümle metni
       kayitlarim/kayit_N.wav    kayitlarim.csv ->  dosya|etiket
     */
    func exportZip(includeClips: Bool = true) throws -> URL {
        let zipURL = shareDir.appendingPathComponent("ses_bankasi.zip")
        try? FileManager.default.removeItem(at: zipURL)
        let z = try Zip.Writer(url: zipURL)
        var meta = ""
        for (i, s) in bankSentences.enumerated() {
            let f = bankFile(i)
            guard let data = try? Data(contentsOf: f) else { continue }
            try z.add("wavs/\(f.lastPathComponent)", data: data)
            meta += "\(f.deletingPathExtension().lastPathComponent)|\(s)\n"
        }
        try z.add("metadata.csv", data: Data(meta.utf8))
        if includeClips {
            var clipMeta = ""
            for c in clips() {
                guard let data = try? Data(contentsOf: clipDir.appendingPathComponent(c.file)) else { continue }
                try z.add("kayitlarim/\(c.file)", data: data)
                clipMeta += "\(c.file)|\(c.label)\n"
            }
            try z.add("kayitlarim.csv", data: Data(clipMeta.utf8))
        }
        try z.close()
        return zipURL
    }

    static let defaultPhrases = [
        "Evet", "Hayır", "Teşekkür ederim", "Lütfen bekle",
        "Su istiyorum", "Acıktım", "Ağrım var", "Üşüyorum",
        "Sıcakladım", "Yoruldum, dinlenmek istiyorum", "Tuvalete gitmem gerekiyor",
        "Beni çevirir misin?", "Doktoru çağırır mısın?", "İyiyim, merak etme",
        "Şimdi değil, sonra", "Seni seviyorum",
    ]
}

/// Ses modelleri: uygulamayla gelen Türkçe ses + kullanıcının içe aktardığı kendi modeli (.zip).
final class Models {
    private let root: URL
    init(root: URL) {
        self.root = root.appendingPathComponent("modeller", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
    }

    /// Gömülü model uygulama paketinde durur; kopyalamaya gerek yok.
    var defaultDir: URL { Bundle.main.resourceURL!.appendingPathComponent("model") }
    var defaultEspeak: URL { defaultDir.appendingPathComponent("espeak-ng-data") }

    func resolve(_ active: String?) -> (URL, URL) {
        var isDir: ObjCBool = false
        var dir = defaultDir
        if let a = active, FileManager.default.fileExists(atPath: root.appendingPathComponent(a).path, isDirectory: &isDir), isDir.boolValue {
            dir = root.appendingPathComponent(a)
        }
        let esp = dir.appendingPathComponent("espeak-ng-data")
        return (dir, FileManager.default.fileExists(atPath: esp.path) ? esp : defaultEspeak)
    }

    /// İçe aktarılmış modellerin klasör adları (eskiden yeniye).
    func customFolders() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
            .filter { $0.hasPrefix("ozel_") && !$0.hasSuffix(".acilan") }.sorted()
    }

    func delete(_ folder: String) {
        if folder.hasPrefix("ozel_") { try? FileManager.default.removeItem(at: root.appendingPathComponent(folder)) }
    }

    /// Zip içinden model içe aktarır (bir .onnx ve tokens.txt bulunmalı). Klasör adını döner.
    func importZip(_ url: URL) throws -> String {
        let name = "ozel_\(Int(Date().timeIntervalSince1970 * 1000))"
        let tmp = root.appendingPathComponent(name + ".acilan")
        try? FileManager.default.removeItem(at: tmp)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try Zip.extract(url, to: tmp)
        let all = FileManager.default.enumerator(at: tmp, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        guard let onnx = all.first(where: { $0.pathExtension == "onnx" }) else { throw SesimError("Zip içinde .onnx ve tokens.txt bulunamadı") }
        let modelDir = onnx.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: modelDir.appendingPathComponent("tokens.txt").path) else {
            throw SesimError("Zip içinde .onnx ve tokens.txt bulunamadı")
        }
        try FileManager.default.moveItem(at: modelDir, to: root.appendingPathComponent(name))
        return name
    }
}
