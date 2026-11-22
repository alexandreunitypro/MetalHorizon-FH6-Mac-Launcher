import Foundation

// multipart/form-data, as MetalHorizon sends a report: a "report" part (the JSON), an optional "summary" part
// (REPORT.md) and an optional "logs" part (the diagnostics zip). Part names are read; file names never become paths.

public struct MultipartPart {
    public var name: String
    public var filename: String?
    public var contentType: String?
    public var data: Data
}

public enum MultipartError: Error, Equatable {
    case noBoundary, malformed, tooManyParts
}

public enum Multipart {
    /// The boundary of a `multipart/form-data; boundary=...` content type.
    public static func boundary(contentType: String?) -> String? {
        guard let contentType, contentType.lowercased().hasPrefix("multipart/form-data") else { return nil }
        for parameter in contentType.split(separator: ";").dropFirst() {
            let pair = parameter.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2, pair[0].lowercased() == "boundary" else { continue }
            let value = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            guard (1...70).contains(value.count) else { return nil }
            return value
        }
        return nil
    }

    public static func parse(_ body: Data, boundary: String, maxParts: Int = 10) throws -> [MultipartPart] {
        let delimiter = Data("--\(boundary)".utf8)
        let next = Data("\r\n--\(boundary)".utf8)
        let crlf = Data("\r\n".utf8)
        let headEnd = Data("\r\n\r\n".utf8)
        guard let first = body.range(of: delimiter) else { throw MultipartError.malformed }
        var cursor = first.upperBound
        var parts: [MultipartPart] = []
        while true {
            // after a delimiter: "--" ends the body, CRLF starts a part
            guard body.count - (cursor - body.startIndex) >= 2 else { throw MultipartError.malformed }
            let marker = body.subdata(in: cursor..<(cursor + 2))
            if marker == Data("--".utf8) { return parts }
            guard marker == crlf else { throw MultipartError.malformed }
            let start = cursor + 2
            guard let end = body.range(of: next, in: start..<body.endIndex) else { throw MultipartError.malformed }
            guard parts.count < maxParts else { throw MultipartError.tooManyParts }
            let raw = body.subdata(in: start..<end.lowerBound)
            parts.append(try part(raw, headEnd: headEnd))
            cursor = end.upperBound
        }
    }

    private static func part(_ raw: Data, headEnd: Data) throws -> MultipartPart {
        guard let split = raw.range(of: headEnd) else { throw MultipartError.malformed }
        let headText = String(decoding: raw.subdata(in: raw.startIndex..<split.lowerBound), as: UTF8.self)
        guard headText.utf8.count <= 4096 else { throw MultipartError.malformed }
        var name: String?
        var filename: String?
        var type: String?
        for line in headText.components(separatedBy: "\r\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if key == "content-type" { type = value }
            if key == "content-disposition" {
                name = parameter("name", in: value)
                filename = parameter("filename", in: value)
            }
        }
        guard let name, !name.isEmpty else { throw MultipartError.malformed }
        return MultipartPart(name: name, filename: filename, contentType: type,
                             data: raw.subdata(in: split.upperBound..<raw.endIndex))
    }

    /// `name="logs"` in `form-data; name="logs"; filename="x.zip"` (and not the `name` inside `filename`).
    static func parameter(_ key: String, in value: String) -> String? {
        for piece in value.split(separator: ";").dropFirst() {
            let pair = piece.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2, pair[0].lowercased() == key else { continue }
            var text = pair[1]
            if text.hasPrefix("\""), text.hasSuffix("\""), text.count >= 2 { text = String(text.dropFirst().dropLast()) }
            return text
        }
        return nil
    }
}
