import Foundation

// The logs zip is kept only when it looks like what MetalHorizon makes (ditto of a folder of logs): its central
// directory is read, never extracted. Refused: names that climb out of the folder or are absolute, links, encrypted
// entries, too many entries, or more than 1 GB once unpacked. So opening a kept zip on this Mac stays harmless.

public struct ZipSummary: Equatable {
    public var entries: Int
    public var unpackedBytes: Int64
    public var names: [String]
}

public struct ZipRefusal: Error, Equatable, CustomStringConvertible {
    public var reason: String
    public var description: String { reason }
}

public enum ZipCheck {
    public static let maxEntries = 500
    public static let maxUnpacked: Int64 = 1 << 30

    public static func inspect(_ data: Data) throws -> ZipSummary {
        let bytes = [UInt8](data)
        guard bytes.count >= 22, bytes.starts(with: [0x50, 0x4B, 0x03, 0x04]) || bytes.starts(with: [0x50, 0x4B, 0x05, 0x06]) else {
            throw ZipRefusal(reason: "not a zip")
        }
        // the end of central directory record, within the last 64 KB (its comment) + 22 bytes
        let floor = max(0, bytes.count - 22 - 65_535)
        var eocd: Int?
        var i = bytes.count - 22
        while i >= floor {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4B, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard let end = eocd else { throw ZipRefusal(reason: "no central directory") }
        var count = Int(u16(bytes, end + 10))
        var offset = Int(u32(bytes, end + 16))
        if count == 0xFFFF || offset == 0xFFFF_FFFF {
            // zip64: the locator sits just before the record
            let locator = end - 20
            guard locator >= 0, u32(bytes, locator) == 0x0706_4B50 else { throw ZipRefusal(reason: "bad zip64 locator") }
            let record = Int(u64(bytes, locator + 8))
            guard record >= 0, record + 56 <= bytes.count, u32(bytes, record) == 0x0606_4B50 else { throw ZipRefusal(reason: "bad zip64 record") }
            count = Int(clamping: u64(bytes, record + 32))
            offset = Int(clamping: u64(bytes, record + 48))
        }
        guard count <= maxEntries else { throw ZipRefusal(reason: "too many entries (\(count))") }
        var names: [String] = []
        var unpacked: Int64 = 0
        var p = offset
        for _ in 0..<count {
            guard p >= 0, p + 46 <= bytes.count, u32(bytes, p) == 0x0201_4B50 else { throw ZipRefusal(reason: "bad central directory") }
            let madeBy = u16(bytes, p + 4) >> 8
            let flags = u16(bytes, p + 8)
            var size = Int64(u32(bytes, p + 24))
            let nameLength = Int(u16(bytes, p + 28))
            let extraLength = Int(u16(bytes, p + 30))
            let commentLength = Int(u16(bytes, p + 32))
            let external = u32(bytes, p + 38)
            let nameStart = p + 46
            guard nameStart + nameLength + extraLength + commentLength <= bytes.count else { throw ZipRefusal(reason: "truncated entry") }
            let name = String(decoding: bytes[nameStart..<(nameStart + nameLength)], as: UTF8.self)
            if flags & 1 != 0 { throw ZipRefusal(reason: "encrypted entry \(name)") }
            if madeBy == 3, (external >> 16) & 0o170000 == 0o120000 { throw ZipRefusal(reason: "link entry \(name)") }
            guard safe(name) else { throw ZipRefusal(reason: "unsafe name \(name)") }
            if size == 0xFFFF_FFFF {
                // the zip64 extra field (id 1) carries the real size first
                var e = nameStart + nameLength
                let extraEnd = e + extraLength
                while e + 4 <= extraEnd {
                    let id = u16(bytes, e), length = Int(u16(bytes, e + 2))
                    if id == 1, length >= 8, e + 4 + 8 <= extraEnd { size = Int64(clamping: u64(bytes, e + 4)); break }
                    e += 4 + length
                }
            }
            unpacked += size
            guard unpacked <= maxUnpacked else { throw ZipRefusal(reason: "more than 1 GB once unpacked") }
            names.append(name)
            p = nameStart + nameLength + extraLength + commentLength
        }
        return ZipSummary(entries: count, unpackedBytes: unpacked, names: names)
    }

    /// A relative name that stays inside the folder it is unpacked in.
    static func safe(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("/"), !name.contains("\\"), !name.contains("\0"), name.count <= 1024 else { return false }
        return !name.split(separator: "/", omittingEmptySubsequences: false).contains("..")
    }

    private static func u16(_ b: [UInt8], _ i: Int) -> UInt16 {
        guard i >= 0, i + 2 <= b.count else { return 0 }
        return UInt16(b[i]) | UInt16(b[i + 1]) << 8
    }

    private static func u32(_ b: [UInt8], _ i: Int) -> UInt32 {
        guard i >= 0, i + 4 <= b.count else { return 0 }
        return UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
    }

    private static func u64(_ b: [UInt8], _ i: Int) -> UInt64 {
        UInt64(u32(b, i)) | UInt64(u32(b, i + 4)) << 32
    }
}
