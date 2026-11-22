import Foundation
import ReportsCore

// metalhorizon-reports: the receiver of MetalHorizon X's reports on the developer's Mac (README.md).
//
//   metalhorizon-reports serve [--port 47811] [--dir ~/MetalHorizon\ Reports] [--notify] [--max-gb 20]
//   metalhorizon-reports endpoint https://<this Mac's public address> [--write app/report-endpoint.json]
//   metalhorizon-reports stats | page | key [--dir ...]

let arguments = Array(CommandLine.arguments.dropFirst())

func option(_ name: String) -> String? {
    guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
    return arguments[i + 1]
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let root = URL(fileURLWithPath: option("--dir") ?? NSHomeDirectory() + "/MetalHorizon Reports", isDirectory: true)

/// A notification on this Mac: the text goes to osascript as an argument, never into the script itself.
func notify(_ text: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = ["-e", "on run argv", "-e", "display notification (item 1 of argv) with title \"MetalHorizon\" subtitle \"Nouveau rapport\"",
                         "-e", "end run", String(text.prefix(300))]
    try? process.run()
}

switch arguments.first ?? "help" {
case "serve":
    do {
        let key = try ReceiverKey.load(in: root)
        var configuration = ReportsServer.Configuration(root: root, key: key)
        if let port = option("--port") { configuration.port = UInt16(port) ?? { fail("bad port \(port)") }() }
        if let gb = option("--max-gb") { configuration.maxStoreBytes = (Int64(gb) ?? { fail("bad --max-gb \(gb)") }()) << 30 }
        if arguments.contains("--notify") { configuration.notify = notify }
        let server = try ReportsServer(configuration)
        try server.start(ready: { port in
            print("\(ISO8601DateFormatter().string(from: Date())) MetalHorizon reports: listening on 127.0.0.1:\(port), kept in \(root.path)")
            fflush(stdout)
        }, failed: { error in fail("could not listen: \(error)") })
        signal(SIGTERM) { _ in exit(0) }
        dispatchMain()
    } catch {
        fail("could not start: \(error)")
    }

case "endpoint":
    guard var url = arguments.dropFirst().first(where: { $0.hasPrefix("https://") }) else {
        fail("usage: metalhorizon-reports endpoint https://<this Mac's public address> [--write <file>]")
    }
    while url.hasSuffix("/") { url.removeLast() }
    do {
        let key = try ReceiverKey.load(in: root)
        let json = try JSONSerialization.data(withJSONObject: ["kind": "metalhorizon", "url": url, "key": key],
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        if let file = option("--write") {
            try (json + Data("\n".utf8)).write(to: URL(fileURLWithPath: file))
            print("written: \(file)")
        } else {
            print(String(decoding: json, as: UTF8.self))
        }
    } catch {
        fail("\(error)")
    }

case "key":
    do { print(try ReceiverKey.load(in: root)) } catch { fail("\(error)") }

case "page":
    do {
        let store = try ReportStore(root: root)
        try store.writePage()
        print(store.pageURL.path)
    } catch {
        fail("\(error)")
    }

case "stats":
    do {
        let rows = try ReportStore(root: root).rows()
        let stats = ReportStats(rows)
        print("reports: \(stats.reports) (\(stats.byKind.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")))")
        print("rating: \(stats.averageRating.map { String(format: "%.2f", $0) } ?? "-") from \(stats.rated) ratings")
        print("play time reported: \(ReportStore.duration(stats.playSeconds)), Macs: \(stats.installations)")
        if !stats.topProblems.isEmpty { print("problems: " + stats.topProblems.map { "\($0.id) \($0.count)" }.joined(separator: ", ")) }
        if !stats.topFindings.isEmpty { print("findings: " + stats.topFindings.map { "\($0.id) \($0.count)" }.joined(separator: ", ")) }
    } catch {
        fail("\(error)")
    }

default:
    print("""
        metalhorizon-reports serve [--port 47811] [--dir <folder>] [--notify] [--max-gb 20]
        metalhorizon-reports endpoint https://<public address> [--write app/report-endpoint.json]
        metalhorizon-reports stats | page | key [--dir <folder>]
        Reports are kept in \(root.path) (index.html lists them).
        """)
}
