import Foundation
import XCTest
@testable import ReportsCore

/// The receiver without the internet: its HTTP reading, the multipart body, the zip check, the reports' checks, the
/// folder and the page it keeps, its limits, and the server itself on a port of this Mac.
final class ReportsCoreTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("reports-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private let key = String(repeating: "ab", count: 32)

    // MARK: HTTP

    func testARefusedHeadIsAnsweredBeforeItsBody() {
        let reader = RequestReader(maxBody: 1000) { head in head.header("x-metalhorizon-key") == nil ? .error(401, "no key") : nil }
        guard case .reject(let response) = reader.feed(Data("POST /v1/reports HTTP/1.1\r\nContent-Length: 500\r\n\r\n".utf8)) else {
            return XCTFail("refused at once")
        }
        XCTAssertEqual(response.status, 401)
    }

    func testABodyThatComesInPiecesIsReadWhole() {
        let reader = RequestReader(maxBody: 1000)
        let body = String(repeating: "x", count: 300)
        let raw = Data("POST /v1/reports HTTP/1.1\r\nHost: a\r\nContent-Length: 300\r\n\r\n\(body)".utf8)
        var event = RequestReader.Event.needMore
        for start in stride(from: 0, to: raw.count, by: 7) {
            event = reader.feed(raw.subdata(in: start..<min(start + 7, raw.count)))
            if case .complete = event { break }
        }
        guard case .complete(let request) = event else { return XCTFail("complete") }
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/v1/reports")
        XCTAssertEqual(request.header("Host"), "a")
        XCTAssertEqual(request.body, Data(body.utf8))
    }

    func testAChunkedBodyIsJoined() {
        let reader = RequestReader(maxBody: 1000)
        let raw = "POST /v1/reports?x=1 HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n5;ext=1\r\nhello\r\n6\r\n world\r\n0\r\nX-Trailer: 1\r\n\r\n"
        var event = RequestReader.Event.needMore
        for byte in Data(raw.utf8) {
            event = reader.feed(Data([byte]))
            if case .complete = event { break }
        }
        guard case .complete(let request) = event else { return XCTFail("complete") }
        XCTAssertEqual(request.path, "/v1/reports", "the query is not part of the path")
        XCTAssertEqual(String(decoding: request.body, as: UTF8.self), "hello world")
    }

    func testWhatHTTPDoesNotAllowIsRefused() {
        func status(_ raw: String, maxBody: Int = 1000) -> Int? {
            if case .reject(let response) = RequestReader(maxBody: maxBody).feed(Data(raw.utf8)) { return response.status }
            return nil
        }
        XCTAssertEqual(status("POST / HTTP/1.1\r\nContent-Length: 3\r\nTransfer-Encoding: chunked\r\n\r\nabc"), 400, "both framings: smuggling")
        XCTAssertEqual(status("POST / HTTP/1.1\r\n\r\n"), 411)
        XCTAssertEqual(status("POST / HTTP/1.1\r\nContent-Length: 5000\r\n\r\n"), 413)
        XCTAssertEqual(status("GARBAGE\r\n\r\n"), 400)
        XCTAssertEqual(status("GET / HTTP/1.1\r\nX: " + String(repeating: "a", count: 20_000)), 431)
        XCTAssertEqual(status("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\nzz\r\n"), 400)
        XCTAssertEqual(status("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n3e8\r\n", maxBody: 100), 413)
    }

    func testAnAnswerClosesTheConnection() {
        let text = String(decoding: HTTPResponse.json(201, ["ok": true]).serialized, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 201 Created\r\n"))
        XCTAssertTrue(text.contains("Connection: close\r\n"))
        XCTAssertTrue(text.contains("Content-Length: 11\r\n"))
        XCTAssertTrue(text.hasSuffix("\r\n\r\n{\"ok\":true}"))
    }

    // MARK: Multipart

    private func multipart(_ parts: [(name: String, filename: String?, type: String, data: Data)], boundary: String) -> Data {
        var body = Data()
        for part in parts {
            var head = "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(part.name)\""
            if let filename = part.filename { head += "; filename=\"\(filename)\"" }
            head += "\r\nContent-Type: \(part.type)\r\n\r\n"
            body += Data(head.utf8) + part.data + Data("\r\n".utf8)
        }
        return body + Data("--\(boundary)--\r\n".utf8)
    }

    func testThePartsComeOutAsSent() throws {
        let binary = Data([0x50, 0x4B, 0x03, 0x04, 0x0D, 0x0A, 0x2D, 0x2D, 0x00, 0xFF]) + Data("\r\n--other".utf8)
        let body = multipart([("report", nil, "application/json", Data("{\"a\":1}".utf8)),
                              ("summary", "REPORT.md", "text/markdown", Data("# Hi\r\n\r\nline".utf8)),
                              ("logs", "../../etc/passwd", "application/zip", binary)], boundary: "MH-123")
        XCTAssertEqual(Multipart.boundary(contentType: "multipart/form-data; boundary=MH-123"), "MH-123")
        XCTAssertEqual(Multipart.boundary(contentType: "multipart/form-data; charset=utf-8; boundary=\"MH-123\""), "MH-123")
        XCTAssertNil(Multipart.boundary(contentType: "application/json"))
        let parts = try Multipart.parse(body, boundary: "MH-123")
        XCTAssertEqual(parts.map(\.name), ["report", "summary", "logs"])
        XCTAssertEqual(parts[0].data, Data("{\"a\":1}".utf8))
        XCTAssertEqual(parts[1].data, Data("# Hi\r\n\r\nline".utf8))
        XCTAssertEqual(parts[2].data, binary, "binary bytes, CRLF and dashes included")
        XCTAssertEqual(parts[2].filename, "../../etc/passwd", "read, and never used as a path")
        XCTAssertThrowsError(try Multipart.parse(Data("nothing".utf8), boundary: "MH-123"))
    }

    // MARK: The zip check

    /// A zip of stored entries, as small as can be: (name, unix mode).
    private func zip(_ entries: [(String, UInt32)]) -> Data {
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)] }
        func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24 & 0xFF)] }
        var local: [UInt8] = [], central: [UInt8] = []
        for (name, mode) in entries {
            let n = Array(name.utf8), content = Array("data".utf8), offset = UInt32(local.count)
            local += le32(0x0403_4B50) + le16(10) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0)
                + le32(UInt32(content.count)) + le32(UInt32(content.count)) + le16(n.count) + le16(0) + n + content
            central += le32(0x0201_4B50) + le16(0x031E) + le16(10) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0)
                + le32(UInt32(content.count)) + le32(UInt32(content.count)) + le16(n.count) + le16(0) + le16(0)
                + le16(0) + le16(0) + le32(mode << 16) + le32(offset) + n
        }
        let end = le32(0x0605_4B50) + le16(0) + le16(0) + le16(entries.count) + le16(entries.count)
            + le32(UInt32(central.count)) + le32(UInt32(local.count)) + le16(0)
        return Data(local + central + end)
    }

    func testOnlyAHarmlessZipIsKept() throws {
        let fine = try ZipCheck.inspect(zip([("MetalHorizon-diagnostics/report.json", 0o100644), ("MetalHorizon-diagnostics/a.log", 0o100644)]))
        XCTAssertEqual(fine.entries, 2)
        XCTAssertEqual(fine.unpackedBytes, 8)
        XCTAssertThrowsError(try ZipCheck.inspect(zip([("../escape.sh", 0o100755)])), "climbs out")
        XCTAssertThrowsError(try ZipCheck.inspect(zip([("/etc/x", 0o100644)])), "absolute")
        XCTAssertThrowsError(try ZipCheck.inspect(zip([("link", 0o120777)])), "a link")
        XCTAssertThrowsError(try ZipCheck.inspect(Data("not a zip at all, just text....".utf8)))
    }

    func testAZipMadeByDittoAsTheAppMakesItPasses() throws {
        let logs = folder.appendingPathComponent("MetalHorizon-diagnostics-x")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: logs.appendingPathComponent("report.json"))
        try Data(String(repeating: "line\n", count: 1000).utf8).write(to: logs.appendingPathComponent("output.log"))
        let archive = folder.appendingPathComponent("d.zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--keepParent", logs.path, archive.path]
        try ditto.run()
        ditto.waitUntilExit()
        let summary = try ZipCheck.inspect(Data(contentsOf: archive))
        XCTAssertTrue(summary.names.contains("MetalHorizon-diagnostics-x/output.log"), "\(summary.names)")
        XCTAssertEqual(summary.unpackedBytes >= 5002, true)
    }

    // MARK: Reports

    private func report(_ extra: [String: Any] = [:]) -> [String: Any] {
        var r: [String: Any] = ["schema": 1, "id": UUID().uuidString, "kind": "feedback", "installation": UUID().uuidString,
                                "app": ["version": "2.2.0", "edition": "xbox"], "mac": ["macos": "27.2", "chip": "Apple M1 Pro"],
                                "rating": 4, "comment": "Runs well <b>but</b> the pad",
                                "session": ["id": "2026-11-22T10-00-00-play", "duration_s": 3725],
                                "survey": ["reached": "drove", "features": ["controller": "problem", "sound": "works"]],
                                "findings": [["id": "dxgi-fail", "title": "x"]]]
        for (k, v) in extra { r[k] = v }
        return r
    }

    private func json(_ object: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: object) }

    func testAReportIsCheckedBeforeItIsKept() throws {
        XCTAssertNoThrow(try ReportValidation.report(json(report())))
        func refused(_ extra: [String: Any]) -> Int? {
            do { _ = try ReportValidation.report(json(report(extra))); return nil } catch let r as ReportRefusal { return r.status } catch { return -1 }
        }
        XCTAssertEqual(refused(["schema": 2]), 422)
        XCTAssertEqual(refused(["id": "../../x"]), 422)
        XCTAssertEqual(refused(["kind": "anything"]), 422)
        XCTAssertEqual(refused(["rating": 9]), 422)
        XCTAssertEqual(refused(["installation": "me@example.com"]), 422)
        XCTAssertEqual(refused(["comment": String(repeating: "a", count: 6000)]), 422)
        XCTAssertThrowsError(try ReportValidation.report(Data("[1,2]".utf8)))
    }

    func testAKeptReportHasItsFolderItsLineAndItsRowOnThePage() throws {
        let store = try ReportStore(root: folder)
        let r = report()
        let id = (r["id"] as! String).lowercased()
        let when = ISO8601DateFormatter().date(from: "2026-11-22T10:47:02Z")!
        let kept = try store.save(r, summary: Data("# report".utf8), logs: zip([("a/b.log", 0o100644)]), received: when)
        XCTAssertTrue(kept.path.hasPrefix(folder.path + "/2026-11-22/"))
        XCTAssertTrue(kept.lastPathComponent.hasSuffix("-feedback-\(id.prefix(8))"), kept.lastPathComponent)
        for file in ["report.json", "REPORT.md", "logs.zip"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: kept.appendingPathComponent(file).path), file)
        }
        XCTAssertTrue(store.contains(id))
        let rows = store.rows()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].rating, 4)
        XCTAssertEqual(rows[0].problems, ["controller"])
        XCTAssertEqual(rows[0].findings, ["dxgi-fail"])
        XCTAssertEqual(rows[0].duration, 3725)
        XCTAssertEqual(rows[0].reached, "drove")
        // a store opened again knows what it keeps
        XCTAssertTrue(try ReportStore(root: folder).contains(id))
        try store.writePage(now: when)
        let page = try String(contentsOf: store.pageURL, encoding: .utf8)
        XCTAssertTrue(page.contains("Runs well &lt;b&gt;but&lt;/b&gt; the pad"), "escaped")
        XCTAssertFalse(page.contains("<b>but</b>"))
        XCTAssertTrue(page.contains("★★★★☆"))
        XCTAssertTrue(page.contains("manette"))
        XCTAssertTrue(page.contains("1 h 02 min"))
    }

    func testPlayTimeCountsEachRunOnce() {
        let base = report()
        let session = IndexRow(report: base.merging(["kind": "session"]) { $1 }, received: Date(), folder: "a")
        let rating = IndexRow(report: base.merging(["id": UUID().uuidString]) { $1 }, received: Date(), folder: "b")
        let other = IndexRow(report: report(["session": ["id": "another", "duration_s": 100]]), received: Date(), folder: "c")
        let stats = ReportStats([session, rating, other])
        XCTAssertEqual(stats.reports, 3)
        XCTAssertEqual(stats.playSeconds, 3825, "the rated run once, and the other")
        XCTAssertEqual(stats.averageRating, 4)
        XCTAssertEqual(stats.topProblems.first?.id, "controller")
    }

    func testTheLimitsSayWhenToComeBack() {
        let limiter = RateLimiter(perSource: 2, overall: 3, window: 3600)
        let now = Date()
        XCTAssertNil(limiter.admit("a", now: now))
        XCTAssertNil(limiter.admit("a", now: now))
        XCTAssertEqual(limiter.admit("a", now: now), 3600)
        XCTAssertNil(limiter.admit("b", now: now))
        XCTAssertNotNil(limiter.admit("c", now: now), "all of them: 3 an hour")
        XCTAssertNil(limiter.admit("a", now: now.addingTimeInterval(3601)), "an hour later")
    }

    func testTheKey() throws {
        XCTAssertTrue(ReceiverKey.matches(key, key))
        XCTAssertFalse(ReceiverKey.matches(String(key.dropLast()), key))
        XCTAssertFalse(ReceiverKey.matches(nil, key))
        XCTAssertFalse(ReceiverKey.matches("", ""))
        let made = try ReceiverKey.load(in: folder)
        XCTAssertEqual(made.count, 64)
        XCTAssertEqual(try ReceiverKey.load(in: folder), made, "kept")
        let mode = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(".receiver-key").path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    // MARK: The server on this Mac

    private func request(_ port: UInt16, _ method: String, _ path: String, key: String?, body: Data? = nil,
                         type: String? = nil) async throws -> (Int, [String: Any]) {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!, timeoutInterval: 10)
        request.httpMethod = method
        if let key { request.setValue(key, forHTTPHeaderField: "X-MetalHorizon-Key") }
        if let type { request.setValue(type, forHTTPHeaderField: "Content-Type") }
        let data: Data, response: URLResponse
        if let body { (data, response) = try await URLSession.shared.upload(for: request, from: body) }
        else { (data, response) = try await URLSession.shared.data(for: request) }
        let object = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, object)
    }

    func testTheServerTakesAReportOnceAndRefusesStrangers() async throws {
        var configuration = ReportsServer.Configuration(root: folder, key: key)
        configuration.port = 0
        configuration.maxBody = 4000
        configuration.log = { _ in }
        var notified: [String] = []
        configuration.notify = { notified.append($0) }
        let server = try ReportsServer(configuration)
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            do { try server.start(ready: { continuation.resume(returning: $0) }, failed: { continuation.resume(throwing: $0) }) }
            catch { continuation.resume(throwing: error) }
        }
        defer { server.stop() }

        let (noKey, _) = try await request(port, "GET", "/v1/ping", key: nil)
        XCTAssertEqual(noKey, 401)
        let (ping, pong) = try await request(port, "GET", "/v1/ping", key: key)
        XCTAssertEqual(ping, 200)
        XCTAssertEqual(pong["service"] as? String, "metalhorizon-reports")
        let (unknown, _) = try await request(port, "GET", "/etc/passwd", key: key)
        XCTAssertEqual(unknown, 404)

        let r = report()
        let body = multipart([("report", nil, "application/json", json(r)),
                              ("summary", "REPORT.md", "text/markdown", Data("# x".utf8)),
                              ("logs", "logs.zip", "application/zip", zip([("d/a.log", 0o100644)]))], boundary: "B-1")
        let (created, answer) = try await request(port, "POST", "/v1/reports", key: key, body: body, type: "multipart/form-data; boundary=B-1")
        XCTAssertEqual(created, 201)
        XCTAssertEqual(answer["id"] as? String, (r["id"] as! String).lowercased())
        let (again, second) = try await request(port, "POST", "/v1/reports", key: key, body: body, type: "multipart/form-data; boundary=B-1")
        XCTAssertEqual(again, 200, "sent again by an outbox that lost the answer")
        XCTAssertEqual(second["duplicate"] as? Bool, true)
        XCTAssertEqual(server.store.rows().count, 1, "kept once")
        XCTAssertEqual(notified.count, 1)
        XCTAssertTrue(notified[0].contains("★★★★☆"), notified[0])

        let (wrongKey, _) = try await request(port, "POST", "/v1/reports", key: String(repeating: "cd", count: 32), body: body,
                                              type: "multipart/form-data; boundary=B-1")
        XCTAssertEqual(wrongKey, 401)
        let evil = multipart([("report", nil, "application/json", json(report())),
                              ("logs", "logs.zip", "application/zip", zip([("../../x", 0o100644)]))], boundary: "B-2")
        let (refused, why) = try await request(port, "POST", "/v1/reports", key: key, body: evil, type: "multipart/form-data; boundary=B-2")
        XCTAssertEqual(refused, 422)
        XCTAssertTrue((why["error"] as? String ?? "").contains("unsafe name"))
        let (big, _) = try await request(port, "POST", "/v1/reports", key: key, body: Data(count: 6000), type: "multipart/form-data; boundary=B-3")
        XCTAssertEqual(big, 413)
    }
}
