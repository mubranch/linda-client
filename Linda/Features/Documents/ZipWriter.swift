import Foundation

/// A minimal ZIP writer (stored entries, no compression), enough for Office Open XML packages
/// (.docx, .pptx), which are ZIP archives of XML parts.
struct ZipWriter {
    private struct Entry {
        let name: Data
        let crc: UInt32
        let size: UInt32
        let offset: UInt32
    }

    private var data = Data()
    private var entries: [Entry] = []

    mutating func add(_ path: String, _ text: String) { add(path, data: Data(text.utf8)) }

    mutating func add(_ path: String, data contents: Data) {
        let name = Data(path.utf8)
        let crc = Self.crc32(contents)
        let offset = UInt32(data.count)
        // Local file header.
        append32(0x04034b50)
        append16(20)          // version needed
        append16(0x0800)      // flags: UTF-8 names
        append16(0)           // method: stored
        append16(0); append16(0x21) // time, date (1980-01-01)
        append32(crc)
        append32(UInt32(contents.count)); append32(UInt32(contents.count))
        append16(UInt16(name.count)); append16(0)
        data.append(name)
        data.append(contents)
        entries.append(Entry(name: name, crc: crc, size: UInt32(contents.count), offset: offset))
    }

    /// The finished archive.
    mutating func finish() -> Data {
        let start = UInt32(data.count)
        for entry in entries {
            append32(0x02014b50)
            append16(20); append16(20)
            append16(0x0800); append16(0)
            append16(0); append16(0x21)
            append32(entry.crc)
            append32(entry.size); append32(entry.size)
            append16(UInt16(entry.name.count))
            append16(0); append16(0); append16(0); append16(0)
            append32(0)
            append32(entry.offset)
            data.append(entry.name)
        }
        let size = UInt32(data.count) - start
        append32(0x06054b50)
        append16(0); append16(0)
        append16(UInt16(entries.count)); append16(UInt16(entries.count))
        append32(size); append32(start)
        append16(0)
        return data
    }

    private mutating func append16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    private mutating func append32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }

    private static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for byte in data { c = table[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }
}

/// Escapes text for XML content and attributes.
extension String {
    var xmlEscaped: String {
        var out = ""
        out.reserveCapacity(count)
        for ch in unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default:
                // Control characters other than tab and newlines aren't allowed in XML 1.0.
                if ch.value < 0x20 && ch != "\t" && ch != "\n" && ch != "\r" { continue }
                out.unicodeScalars.append(ch)
            }
        }
        return out
    }
}
