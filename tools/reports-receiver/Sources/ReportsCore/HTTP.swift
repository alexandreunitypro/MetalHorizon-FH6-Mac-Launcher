import Foundation

// Just enough HTTP/1.1 for the receiver: one request per connection (the answer closes it), a body framed by
// Content-Length or chunked, and every size bounded before it is read. The head is checked (path, key, size) as soon
// as it has arrived, so a request that would be refused is refused before its body is taken.

public struct HTTPHead {
    public var method: String
    public var path: String
    public var headers: [String: String]   // names lowercased; a repeated header keeps its last value

    public func header(_ name: String) -> String? { headers[name.lowercased()] }
    public var contentLength: Int? { header("content-length").flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } }
    public var chunked: Bool { header("transfer-encoding")?.lowercased().contains("chunked") == true }
}

public struct HTTPRequest {
    public var head: HTTPHead
    public var body: Data
    public var method: String { head.method }
    public var path: String { head.path }
    public func header(_ name: String) -> String? { head.header(name) }
}

public struct HTTPResponse {
    public var status: Int
    public var headers: [(String, String)] = []
    public var body = Data()

    public init(status: Int, headers: [(String, String)] = [], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    public static func json(_ status: Int, _ object: [String: Any], headers: [(String, String)] = []) -> HTTPResponse {
        let body = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return HTTPResponse(status: status, headers: [("Content-Type", "application/json")] + headers, body: body)
    }

    public static func error(_ status: Int, _ message: String, headers: [(String, String)] = []) -> HTTPResponse {
        json(status, ["ok": false, "error": message], headers: headers)
    }

    public var serialized: Data {
        var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
        for (name, value) in headers { head += "\(name): \(value)\r\n" }
        head += "Content-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n"
        return Data(head.utf8) + body
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 201: return "Created"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 408: return "Request Timeout"
        case 411: return "Length Required"
        case 413: return "Payload Too Large"
        case 415: return "Unsupported Media Type"
        case 422: return "Unprocessable Content"
        case 429: return "Too Many Requests"
        case 431: return "Request Header Fields Too Large"
        case 500: return "Internal Server Error"
        case 501: return "Not Implemented"
        case 503: return "Service Unavailable"
        case 507: return "Insufficient Storage"
        default: return "Status"
        }
    }
}

/// Reads one request from the bytes of a connection, as they come.
public final class RequestReader {
    public enum Event {
        case needMore
        case reject(HTTPResponse)
        case complete(HTTPRequest)
    }

    public let maxHead: Int
    public let maxBody: Int
    /// Called once the head has arrived: an answer refuses the request before its body is read.
    private let checkHead: (HTTPHead) -> HTTPResponse?

    private var buffer = Data()
    private var head: HTTPHead?
    private var body = Data()
    private var expected: Int?           // Content-Length
    private var chunkState = ChunkState.size
    private var finished = false

    private enum ChunkState { case size, data(Int), dataEnd, trailers }
    private static let crlf = Data("\r\n".utf8)
    private static let headEnd = Data("\r\n\r\n".utf8)

    public init(maxHead: Int = 16_384, maxBody: Int, checkHead: @escaping (HTTPHead) -> HTTPResponse? = { _ in nil }) {
        self.maxHead = maxHead
        self.maxBody = maxBody
        self.checkHead = checkHead
    }

    public func feed(_ data: Data) -> Event {
        guard !finished else { return .needMore }
        buffer.append(data)
        if head == nil {
            guard let end = buffer.range(of: Self.headEnd) else {
                return buffer.count > maxHead ? fail(.error(431, "the request's head is too large")) : .needMore
            }
            let headBytes = buffer.subdata(in: buffer.startIndex..<end.lowerBound)
            guard headBytes.count <= maxHead else { return fail(.error(431, "the request's head is too large")) }
            guard let parsed = Self.parseHead(headBytes) else { return fail(.error(400, "malformed request")) }
            if let refusal = checkHead(parsed) { return fail(refusal) }
            head = parsed
            buffer = buffer.subdata(in: end.upperBound..<buffer.endIndex)
            if parsed.chunked {
                expected = nil
            } else if let length = parsed.contentLength {
                guard length >= 0 else { return fail(.error(400, "bad Content-Length")) }
                guard length <= maxBody else { return fail(.error(413, "the report is too large")) }
                expected = length
            } else if parsed.method == "POST" || parsed.method == "PUT" {
                return fail(.error(411, "Content-Length is required"))
            } else {
                expected = 0
            }
        }
        guard let head else { return .needMore }
        if let expected {
            body.append(buffer)
            buffer.removeAll(keepingCapacity: false)
            if body.count > expected { body = body.prefix(expected) }   // anything after the body is not ours
            guard body.count == expected else { return .needMore }
            finished = true
            return .complete(HTTPRequest(head: head, body: body))
        }
        return readChunks(head)
    }

    private func readChunks(_ head: HTTPHead) -> Event {
        while true {
            switch chunkState {
            case .size:
                guard let lineEnd = buffer.range(of: Self.crlf) else {
                    return buffer.count > 1024 ? fail(.error(400, "bad chunk")) : .needMore
                }
                let line = String(decoding: buffer.subdata(in: buffer.startIndex..<lineEnd.lowerBound), as: UTF8.self)
                let sizeText = line.split(separator: ";", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                guard !sizeText.isEmpty, sizeText.count <= 8, let size = Int(sizeText, radix: 16), size >= 0 else {
                    return fail(.error(400, "bad chunk size"))
                }
                buffer = buffer.subdata(in: lineEnd.upperBound..<buffer.endIndex)
                if size == 0 {
                    chunkState = .trailers
                } else {
                    guard body.count + size <= maxBody else { return fail(.error(413, "the report is too large")) }
                    chunkState = .data(size)
                }
            case .data(let size):
                guard buffer.count >= size else { return .needMore }
                body.append(buffer.subdata(in: buffer.startIndex..<(buffer.startIndex + size)))
                buffer = buffer.subdata(in: (buffer.startIndex + size)..<buffer.endIndex)
                chunkState = .dataEnd
            case .dataEnd:
                guard buffer.count >= 2 else { return .needMore }
                guard buffer.prefix(2) == Self.crlf else { return fail(.error(400, "bad chunk end")) }
                buffer = buffer.subdata(in: (buffer.startIndex + 2)..<buffer.endIndex)
                chunkState = .size
            case .trailers:
                // trailer lines, if any, then an empty line
                guard let lineEnd = buffer.range(of: Self.crlf) else {
                    return buffer.count > maxHead ? fail(.error(431, "trailers too large")) : .needMore
                }
                let empty = lineEnd.lowerBound == buffer.startIndex
                buffer = buffer.subdata(in: lineEnd.upperBound..<buffer.endIndex)
                if empty {
                    finished = true
                    return .complete(HTTPRequest(head: head, body: body))
                }
            }
        }
    }

    private func fail(_ response: HTTPResponse) -> Event {
        finished = true
        buffer = Data()
        body = Data()
        return .reject(response)
    }

    static func parseHead(_ data: Data) -> HTTPHead? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        var lines = text.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let requestLine = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: true)
        guard requestLine.count == 3, requestLine[2].hasPrefix("HTTP/1.") else { return nil }
        let method = String(requestLine[0])
        guard method.allSatisfy({ $0.isUppercase }), !method.isEmpty, method.count <= 10 else { return nil }
        let target = String(requestLine[1])
        guard target.hasPrefix("/") else { return nil }
        let path = String(target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        var headers: [String: String] = [:]
        guard lines.count <= 100 else { return nil }
        for line in lines where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            guard !name.isEmpty, !name.contains(" ") else { return nil }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        // a request with both is ambiguous (request smuggling): refused
        if headers["transfer-encoding"] != nil && headers["content-length"] != nil { return nil }
        return HTTPHead(method: method, path: path, headers: headers)
    }
}
