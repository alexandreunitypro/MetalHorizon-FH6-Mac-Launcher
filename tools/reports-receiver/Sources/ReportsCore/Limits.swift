import Foundation
import Security

/// So many reports per hour from one Mac (its anonymous installation ID) and from all of them together. A refusal says
/// when to come back, and MetalHorizon's outbox waits that long.
public final class RateLimiter {
    public let perSource: Int
    public let overall: Int
    public let window: TimeInterval
    private var bySource: [String: [Date]] = [:]
    private var all: [Date] = []

    public init(perSource: Int = 30, overall: Int = 300, window: TimeInterval = 3600) {
        self.perSource = perSource
        self.overall = overall
        self.window = window
    }

    /// nil when the report may come in now (and it is counted), else the seconds to wait.
    public func admit(_ source: String, now: Date = Date()) -> Int? {
        let since = now.addingTimeInterval(-window)
        all.removeAll { $0 < since }
        var mine = (bySource[source] ?? []).filter { $0 >= since }
        if all.count >= overall { return wait(all, now) }
        if mine.count >= perSource { return wait(mine, now) }
        mine.append(now)
        all.append(now)
        bySource[source] = mine
        if bySource.count > 10_000 { bySource = bySource.filter { !$0.value.isEmpty && $0.value.last! >= since } }
        return nil
    }

    private func wait(_ dates: [Date], _ now: Date) -> Int {
        guard let oldest = dates.min() else { return Int(window) }
        return max(1, Int(oldest.addingTimeInterval(window).timeIntervalSince(now).rounded(.up)))
    }
}

public enum ReceiverKey {
    /// A new key: 32 random bytes, in hex.
    public static func generate() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "no random bytes")
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// The same key, compared in a time that does not depend on where they differ.
    public static func matches(_ given: String?, _ key: String) -> Bool {
        guard let given else { return false }
        let a = Array(given.utf8), b = Array(key.utf8)
        var difference = UInt8(a.count == b.count ? 0 : 1)
        for i in 0..<max(a.count, b.count) {
            difference |= (i < a.count ? a[i] : 0) ^ (i < b.count ? b[i] : 0)
        }
        return difference == 0 && !key.isEmpty
    }

    /// The key kept in the reports folder (made on first use, readable only by this user).
    public static func load(in root: URL) throws -> String {
        let file = root.appendingPathComponent(".receiver-key")
        if let text = try? String(contentsOf: file, encoding: .utf8) {
            let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if key.count >= 32 { return key }
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let key = generate()
        try Data((key + "\n").utf8).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return key
    }
}
