import Foundation
import Network

// The receiver itself: listens on 127.0.0.1 only (Tailscale Funnel, or another tunnel, brings the players' HTTPS to it),
// answers two requests, and closes each connection after its answer.
//
//   GET  /v1/ping      is the Mac online and taking reports? (the outbox asks before sending a big one)
//   POST /v1/reports   multipart: report (JSON), summary (REPORT.md, optional), logs (zip, optional)
//
// Both need the X-MetalHorizon-Key header. A report already kept (the same UUID) is answered as kept, so an outbox
// that lost the answer can send it again without making a second copy.

public final class ReportsServer {
    public struct Configuration {
        public var host = "127.0.0.1"
        public var port: UInt16 = 47811
        public var root: URL
        public var key: String
        public var maxBody = 64 * 1024 * 1024
        public var maxStoreBytes: Int64 = 20 * 1024 * 1024 * 1024
        public var minFreeBytes: Int64 = 2 * 1024 * 1024 * 1024
        public var maxConnections = 8
        public var idleTimeout: TimeInterval = 30
        public var deadline: TimeInterval = 600
        public var notify: ((String) -> Void)?
        public var log: (String) -> Void = { line in print(line); fflush(stdout) }

        public init(root: URL, key: String) {
            self.root = root
            self.key = key
        }
    }

    public let config: Configuration
    public let store: ReportStore
    public let limiter: RateLimiter
    let queue = DispatchQueue(label: "metalhorizon.reports.server")
    private var listener: NWListener?
    private var sessions: [ObjectIdentifier: Session] = [:]

    public init(_ config: Configuration, limiter: RateLimiter = RateLimiter()) throws {
        precondition(config.key.count >= 32, "the key is too short")
        self.config = config
        self.store = try ReportStore(root: config.root)
        self.limiter = limiter
        try store.writePage()
    }

    /// Starts listening. `ready` gets the port it listens on (the one asked, or the one given for port 0).
    public func start(ready: @escaping (UInt16) -> Void = { _ in }, failed: @escaping (Error) -> Void = { _ in }) throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(config.host), port: NWEndpoint.Port(rawValue: config.port) ?? .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: ready(listener.port?.rawValue ?? 0)
            case .failed(let error): failed(error)
            default: break
            }
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    public func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            sessions.values.forEach { $0.connection.cancel() }
        }
    }

    private func accept(_ connection: NWConnection) {
        let session = Session(connection: connection, server: self)
        if sessions.count >= config.maxConnections {
            session.refuse(.error(503, "busy, try again later", headers: [("Retry-After", "30")]))
            return
        }
        sessions[ObjectIdentifier(session)] = session
        session.begin()
    }

    fileprivate func ended(_ session: Session) {
        sessions.removeValue(forKey: ObjectIdentifier(session))
    }

    // MARK: Requests

    /// The head alone: refused here, the body is not read.
    func checkHead(_ head: HTTPHead) -> HTTPResponse? {
        let ping = head.path == "/v1/ping", reports = head.path == "/v1/reports"
        guard ping || reports else { return .error(404, "not found") }
        guard (ping && head.method == "GET") || (reports && head.method == "POST") else { return .error(405, "method not allowed") }
        guard ReceiverKey.matches(head.header("x-metalhorizon-key"), config.key) else { return .error(401, "unknown key") }
        if reports {
            guard Multipart.boundary(contentType: head.header("content-type")) != nil else { return .error(415, "multipart/form-data expected") }
            guard hasRoom() else { return .error(507, "the reports Mac has no room left", headers: [("Retry-After", "86400")]) }
        }
        return nil
    }

    func handle(_ request: HTTPRequest) -> HTTPResponse {
        if let refusal = checkHead(request.head) { return refusal }
        if request.path == "/v1/ping" {
            return .json(200, ["ok": true, "service": "metalhorizon-reports", "api": 1, "accepting": hasRoom()])
        }
        return take(request)
    }

    private func take(_ request: HTTPRequest) -> HTTPResponse {
        guard let boundary = Multipart.boundary(contentType: request.header("content-type")) else { return .error(415, "multipart/form-data expected") }
        guard let parts = try? Multipart.parse(request.body, boundary: boundary) else { return .error(400, "malformed multipart body") }
        guard let reportPart = parts.first(where: { $0.name == "report" }) else { return .error(422, "no report part") }
        let report: [String: Any]
        do {
            report = try ReportValidation.report(reportPart.data)
        } catch let refusal as ReportRefusal {
            return .error(refusal.status, refusal.reason)
        } catch {
            return .error(422, "bad report")
        }
        let id = ReportValidation.text(report, "id").lowercased()
        if store.contains(id) { return .json(200, ["ok": true, "id": id, "duplicate": true]) }
        let summary = parts.first(where: { $0.name == "summary" })?.data
        if let summary, summary.count > ReportValidation.maxSummaryBytes { return .error(413, "REPORT.md is too large") }
        var logs = parts.first(where: { $0.name == "logs" })?.data
        if logs?.isEmpty == true { logs = nil }
        if let logs {
            guard logs.count <= ReportValidation.maxLogsBytes else { return .error(413, "the logs zip is too large") }
            do { _ = try ZipCheck.inspect(logs) } catch { return .error(422, "logs zip refused: \(error)") }
        }
        let source = ReportValidation.text(report, "installation").lowercased()
        if let wait = limiter.admit(source.isEmpty ? "anonymous" : source) {
            return .error(429, "too many reports, try again later", headers: [("Retry-After", String(wait))])
        }
        do {
            let folder = try store.save(report, summary: summary, logs: logs)
            try? store.writePage()
            config.log("\(Self.stamp()) report \(id) (\(ReportValidation.text(report, "kind"))) kept in \(folder.path)")
            config.notify?(Self.notification(report))
            return .json(201, ["ok": true, "id": id])
        } catch {
            config.log("\(Self.stamp()) could not keep report \(id): \(error)")
            return .error(500, "could not keep the report")
        }
    }

    func hasRoom() -> Bool {
        guard store.bytesUsed < config.maxStoreBytes else { return false }
        let free = (try? config.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? Int64.max
        return free > config.minFreeBytes
    }

    /// What the Mac's notification says: the kind, the stars, the edition and version, and the start of the comment.
    static func notification(_ report: [String: Any]) -> String {
        let kind = ReportStore.kindName(ReportValidation.text(report, "kind"))
        let rating = (report["rating"] as? Int).flatMap { $0 > 0 ? String(repeating: "★", count: $0) + String(repeating: "☆", count: 5 - $0) : nil }
        let where_ = [ReportValidation.text(report, "app", "edition"), ReportValidation.text(report, "app", "version")].filter { !$0.isEmpty }.joined(separator: " ")
        let comment = ReportValidation.text(report, "comment")
        let said = comment.isEmpty ? ReportValidation.text(report, "headline") : comment
        return [kind, rating, where_.isEmpty ? nil : where_, said.isEmpty ? nil : "« \(said.prefix(120)) »"].compactMap { $0 }.joined(separator: " · ")
    }

    static func stamp() -> String { ISO8601DateFormatter().string(from: Date()) }
}

/// One connection: its bytes into a RequestReader, one answer, then closed. Too slow or too long, it is closed too.
private final class Session {
    let connection: NWConnection
    let server: ReportsServer
    private lazy var reader = RequestReader(maxBody: server.config.maxBody) { [unowned self] head in self.server.checkHead(head) }
    private var idle: DispatchWorkItem?
    private var deadline: DispatchWorkItem?
    private var answered = false
    private var ended = false

    init(connection: NWConnection, server: ReportsServer) {
        self.connection = connection
        self.server = server
    }

    func begin() {
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .failed, .cancelled: end()
            default: break
            }
        }
        connection.start(queue: server.queue)
        let deadline = DispatchWorkItem { [weak self] in self?.answer(.error(408, "the request took too long")) }
        self.deadline = deadline
        server.queue.asyncAfter(deadline: .now() + server.config.deadline, execute: deadline)
        armIdle()
        receive()
    }

    func refuse(_ response: HTTPResponse) {
        connection.start(queue: server.queue)
        connection.send(content: response.serialized, completion: .contentProcessed { [connection] _ in connection.cancel() })
    }

    private func armIdle() {
        idle?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.answer(.error(408, "no data for too long")) }
        idle = work
        server.queue.asyncAfter(deadline: .now() + server.config.idleTimeout, execute: work)
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [self] data, _, isComplete, error in
            guard !answered else { return }
            if let data, !data.isEmpty {
                armIdle()
                switch reader.feed(data) {
                case .needMore: break
                case .reject(let response): answer(response); return
                case .complete(let request): answer(server.handle(request)); return
                }
            }
            if isComplete || error != nil { end(); return }
            receive()
        }
    }

    private func answer(_ response: HTTPResponse) {
        guard !answered, !ended else { return }
        answered = true
        idle?.cancel()
        connection.send(content: response.serialized, completion: .contentProcessed { [self] _ in connection.cancel() })
    }

    private func end() {
        guard !ended else { return }
        ended = true
        idle?.cancel()
        deadline?.cancel()
        connection.cancel()
        server.ended(self)
    }
}
