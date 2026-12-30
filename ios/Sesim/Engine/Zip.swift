import Compression
import Foundation

/// Küçük zip yardımcıları: iOS'ta hazır zip API'si olmadığı için.
/// Yazma: sıkıştırmasız (WAV zaten iyi sıkışmaz). Okuma: sıkıştırmasız ve deflate.
enum Zip {
    // MARK: CRC-32
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        data.withUnsafeBytes { raw in for b in raw.bindMemory(to: UInt8.self) { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) } }
        return c ^ 0xFFFFFFFF
    }

    // MARK: Yazma

    final class Writer {
        private let h: FileHandle
        private var central = Data()
        private var count = 0
        private var offset: UInt64 = 0

        init(url: URL) throws {
            FileManager.default.createFile(atPath: url.path, contents: nil)
            h = try FileHandle(forWritingTo: url)
        }

        func add(_ name: String, data: Data) throws {
            let nameData = Data(name.utf8), crc = Zip.crc32(data), size = UInt32(data.count)
            var local = Data()
            local.le32(0x04034b50); local.le16(20); local.le16(0x0800); local.le16(0)  // UTF-8 adlar, sıkıştırmasız
            local.le16(0); local.le16(0x21)  // saat/tarih (1980-01-01)
            local.le32(crc); local.le32(size); local.le32(size); local.le16(UInt16(nameData.count)); local.le16(0)
            local.append(nameData)
            try h.write(contentsOf: local); try h.write(contentsOf: data)

            central.le32(0x02014b50); central.le16(20); central.le16(20); central.le16(0x0800); central.le16(0)
            central.le16(0); central.le16(0x21); central.le32(crc); central.le32(size); central.le32(size)
            central.le16(UInt16(nameData.count)); central.le16(0); central.le16(0); central.le16(0); central.le16(0)
            central.le32(0); central.le32(UInt32(offset)); central.append(nameData)
            offset += UInt64(local.count + data.count); count += 1
        }

        func close() throws {
            var end = Data()
            end.le32(0x06054b50); end.le16(0); end.le16(0); end.le16(UInt16(count)); end.le16(UInt16(count))
            end.le32(UInt32(central.count)); end.le32(UInt32(offset)); end.le16(0)
            try h.write(contentsOf: central); try h.write(contentsOf: end); try h.close()
        }
    }

    // MARK: Okuma

    /// Zip'i [dest] klasörüne açar. Klasör dışına yazmaya çalışan girdileri reddeder.
    static func extract(_ url: URL, to dest: URL) throws {
        let d = try Data(contentsOf: url, options: .alwaysMapped)
        func u16(_ o: Int) -> Int { Int(d[o]) | Int(d[o+1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        // Merkez dizin sonu kaydını sondan ara
        var eocd = -1
        var i = d.count - 22
        while i >= max(0, d.count - 65557) { if u32(i) == 0x06054b50 { eocd = i; break }; i -= 1 }
        guard eocd >= 0 else { throw SesimError("Geçersiz zip dosyası") }
        let entries = u16(eocd + 10)
        var p = u32(eocd + 16)
        let root = dest.standardizedFileURL.path + "/"
        for _ in 0..<entries {
            guard u32(p) == 0x02014b50 else { throw SesimError("Geçersiz zip dosyası") }
            let method = u16(p + 10), csize = u32(p + 20), usize = u32(p + 24)
            let nlen = u16(p + 28), elen = u16(p + 30), clen = u16(p + 32), lho = u32(p + 42)
            let name = String(decoding: d[(p + 46)..<(p + 46 + nlen)], as: UTF8.self)
            p += 46 + nlen + elen + clen
            let out = dest.appendingPathComponent(name).standardizedFileURL
            guard out.path.hasPrefix(root) || out.path + "/" == root else { throw SesimError("Geçersiz zip") }
            if name.hasSuffix("/") { try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true); continue }
            let start = lho + 30 + u16(lho + 26) + u16(lho + 28)
            let comp = d[start..<(start + csize)]
            let data: Data
            switch method {
            case 0: data = Data(comp)
            case 8: data = try inflate(Data(comp), size: usize)
            default: throw SesimError("Desteklenmeyen zip sıkıştırması")
            }
            try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: out)
        }
    }

    private static func inflate(_ input: Data, size: Int) throws -> Data {
        if size == 0 { return Data() }
        var out = Data(count: size)
        let n = out.withUnsafeMutableBytes { dst in
            input.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, size,
                                          src.bindMemory(to: UInt8.self).baseAddress!, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n == size else { throw SesimError("Zip açılamadı") }
        return out
    }
}

private extension Data {
    mutating func le16(_ v: UInt16) { var x = v.littleEndian; append(Data(bytes: &x, count: 2)) }
    mutating func le32(_ v: UInt32) { var x = v.littleEndian; append(Data(bytes: &x, count: 4)) }
}
