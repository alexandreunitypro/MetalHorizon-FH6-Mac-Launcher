import Foundation

// Where the reports go: ~/MetalHorizon Reports/<day>/<time>-<kind>-<id>/ with report.json, REPORT.md and logs.zip,
// one line per report in index.tsv, and index.html, a page of them all to open in Safari. Every path is made here, from
// the time, the kind (one of four words) and the report's UUID: nothing a player sent becomes a file name.

public struct ReportRefusal: Error, Equatable, CustomStringConvertible {
    public var status: Int
    public var reason: String
    public var description: String { reason }
}

public enum ReportValidation {
    public static let kinds: Set<String> = ["session", "feedback", "problem", "crash"]
    public static let maxReportBytes = 512 * 1024
    public static let maxSummaryBytes = 2 * 1024 * 1024
    public static let maxLogsBytes = 60 * 1024 * 1024

    /// The report's JSON, checked: schema 1, a UUID, one of the four kinds, a rating from 0 to 5, a comment that fits.
    public static func report(_ data: Data) throws -> [String: Any] {
        guard data.count <= maxReportBytes else { throw ReportRefusal(status: 413, reason: "report.json is too large") }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ReportRefusal(status: 422, reason: "report is not a JSON object")
        }
        guard (object["schema"] as? Int) == 1 else { throw ReportRefusal(status: 422, reason: "unknown schema") }
        guard let id = object["id"] as? String, UUID(uuidString: id) != nil else { throw ReportRefusal(status: 422, reason: "bad id") }
        guard let kind = object["kind"] as? String, kinds.contains(kind) else { throw ReportRefusal(status: 422, reason: "bad kind") }
        if let installation = object["installation"] {
            guard let text = installation as? String, UUID(uuidString: text) != nil else { throw ReportRefusal(status: 422, reason: "bad installation") }
        }
        if let rating = object["rating"] {
            guard let value = rating as? Int, (0...5).contains(value) else { throw ReportRefusal(status: 422, reason: "bad rating") }
        }
        if let comment = object["comment"] {
            guard let text = comment as? String, text.count <= 5000 else { throw ReportRefusal(status: 422, reason: "bad comment") }
        }
        return object
    }

    public static func value(_ object: [String: Any], _ path: String...) -> Any? {
        var current: Any? = object
        for key in path { current = (current as? [String: Any])?[key] }
        return current
    }

    public static func text(_ object: [String: Any], _ path: String...) -> String {
        var current: Any? = object
        for key in path { current = (current as? [String: Any])?[key] }
        switch current {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        default: return ""
        }
    }
}

public struct IndexRow: Equatable {
    public var received: String
    public var id: String
    public var kind: String
    public var rating: Int?
    public var edition: String
    public var appVersion: String
    public var macos: String
    public var chip: String
    public var duration: Int?
    public var session: String       // the run the report is about, so its play time counts once
    public var installation: String
    public var reached: String
    public var problems: [String]
    public var findings: [String]
    public var folder: String
    public var excerpt: String

    static let header = "received\tid\tkind\trating\tedition\tapp\tmacos\tchip\tduration_s\tsession\tinstallation\treached\tproblems\tfindings\tfolder\texcerpt"

    var line: String {
        [received, id, kind, rating.map(String.init) ?? "", edition, appVersion, macos, chip, duration.map(String.init) ?? "",
         session, installation, reached, problems.joined(separator: ","), findings.joined(separator: ","), folder, excerpt]
            .map(Self.clean).joined(separator: "\t")
    }

    init?(line: String) {
        let f = line.components(separatedBy: "\t")
        guard f.count >= 16, f[0] != "received" else { return nil }
        received = f[0]; id = f[1]; kind = f[2]; rating = Int(f[3]); edition = f[4]; appVersion = f[5]; macos = f[6]
        chip = f[7]; duration = Int(f[8]); session = f[9]; installation = f[10]; reached = f[11]
        problems = f[12].split(separator: ",").map(String.init); findings = f[13].split(separator: ",").map(String.init)
        folder = f[14]; excerpt = f[15]
    }

    init(report: [String: Any], received: Date, folder: String) {
        typealias V = ReportValidation
        self.received = ISO8601DateFormatter().string(from: received)
        id = V.text(report, "id").lowercased()
        kind = V.text(report, "kind")
        rating = report["rating"] as? Int
        edition = V.text(report, "app", "edition")
        appVersion = V.text(report, "app", "version")
        macos = V.text(report, "mac", "macos")
        chip = V.text(report, "mac", "chip")
        duration = V.value(report, "session", "duration_s") as? Int
        session = V.text(report, "session", "id")
        installation = String(V.text(report, "installation").prefix(8))
        reached = V.text(report, "survey", "reached")
        let features = V.value(report, "survey", "features") as? [String: Any] ?? [:]
        problems = features.compactMap { ($0.value as? String) == "problem" ? $0.key : nil }.sorted()
        findings = (report["findings"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        self.folder = folder
        let comment = V.text(report, "comment")
        excerpt = String((comment.isEmpty ? V.text(report, "headline") : comment).prefix(300))
    }

    static func clean(_ value: String) -> String {
        value.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
    }
}

public struct ReportStats: Equatable {
    public var reports = 0
    public var rated = 0
    public var averageRating: Double?
    public var playSeconds = 0
    public var installations = 0
    public var byKind: [String: Int] = [:]
    public var topFindings: [(id: String, count: Int)] = []
    public var topProblems: [(id: String, count: Int)] = []

    public static func == (a: ReportStats, b: ReportStats) -> Bool {
        a.reports == b.reports && a.rated == b.rated && a.averageRating == b.averageRating && a.playSeconds == b.playSeconds
            && a.installations == b.installations && a.byKind == b.byKind
            && a.topFindings.map(\.id) == b.topFindings.map(\.id) && a.topProblems.map(\.id) == b.topProblems.map(\.id)
    }

    public init(_ rows: [IndexRow]) {
        reports = rows.count
        let ratings = rows.compactMap(\.rating).filter { $0 > 0 }
        rated = ratings.count
        averageRating = ratings.isEmpty ? nil : Double(ratings.reduce(0, +)) / Double(ratings.count)
        // play time: each run once, though its session summary and the player's rating of it both carry it
        var perRun: [String: Int] = [:]
        for row in rows {
            guard let d = row.duration else { continue }
            perRun[row.session.isEmpty ? "report " + row.id : row.installation + " " + row.session] = d
        }
        playSeconds = perRun.values.reduce(0, +)
        installations = Set(rows.map(\.installation).filter { !$0.isEmpty }).count
        for row in rows { byKind[row.kind, default: 0] += 1 }
        func top(_ lists: [[String]]) -> [(id: String, count: Int)] {
            var counts: [String: Int] = [:]
            for list in lists { for item in Set(list) { counts[item, default: 0] += 1 } }
            return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(8).map { ($0.key, $0.value) }
        }
        topFindings = top(rows.map(\.findings))
        topProblems = top(rows.map(\.problems))
    }
}

public final class ReportStore {
    public let root: URL
    private var ids: Set<String> = []
    private(set) public var bytesUsed: Int64 = 0
    private let fm = FileManager.default

    public var indexURL: URL { root.appendingPathComponent("index.tsv") }
    public var pageURL: URL { root.appendingPathComponent("index.html") }

    public init(root: URL) throws {
        self.root = root
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !fm.fileExists(atPath: indexURL.path) {
            try Data((IndexRow.header + "\n").utf8).write(to: indexURL)
        }
        ids = Set(rows().map { $0.id.lowercased() })
        bytesUsed = Self.size(of: root)
        // a report left half-written by a crash or a power cut
        for leftover in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        where leftover.lastPathComponent.hasPrefix(".incoming-") {
            try? fm.removeItem(at: leftover)
        }
    }

    public func contains(_ id: String) -> Bool { ids.contains(id.lowercased()) }

    public func rows() -> [IndexRow] {
        guard let text = try? String(contentsOf: indexURL, encoding: .utf8) else { return [] }
        return text.components(separatedBy: "\n").compactMap(IndexRow.init(line:))
    }

    /// Keeps a checked report: written aside, then moved into place, then listed.
    @discardableResult
    public func save(_ report: [String: Any], summary: Data?, logs: Data?, received: Date = Date()) throws -> URL {
        let id = ReportValidation.text(report, "id").lowercased()
        let kind = ReportValidation.text(report, "kind")
        guard UUID(uuidString: id) != nil, ReportValidation.kinds.contains(kind) else {
            throw ReportRefusal(status: 422, reason: "unchecked report")
        }
        let day = Self.formatter("yyyy-MM-dd").string(from: received)
        let time = Self.formatter("HH-mm-ss").string(from: received)
        let dayFolder = root.appendingPathComponent(day)
        try fm.createDirectory(at: dayFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var name = "\(time)-\(kind)-\(id.prefix(8))"
        var n = 2
        while fm.fileExists(atPath: dayFolder.appendingPathComponent(name).path) { name = "\(time)-\(kind)-\(id.prefix(8))-\(n)"; n += 1 }
        let final = dayFolder.appendingPathComponent(name)
        let staging = root.appendingPathComponent(".incoming-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            var stored = report
            stored["received"] = ISO8601DateFormatter().string(from: received)
            try JSONSerialization.data(withJSONObject: stored, options: [.prettyPrinted, .sortedKeys])
                .write(to: staging.appendingPathComponent("report.json"))
            if let summary { try summary.write(to: staging.appendingPathComponent("REPORT.md")) }
            if let logs { try logs.write(to: staging.appendingPathComponent("logs.zip")) }
            try fm.moveItem(at: staging, to: final)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
        let row = IndexRow(report: report, received: received, folder: "\(day)/\(name)")
        let handle = try FileHandle(forWritingTo: indexURL)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((row.line + "\n").utf8))
        ids.insert(id)
        bytesUsed += Self.size(of: final)
        return final
    }

    // MARK: The page

    public func writePage(now: Date = Date()) throws {
        try Data(Self.page(rows(), now: now).utf8).write(to: pageURL, options: .atomic)
    }

    static func page(_ rows: [IndexRow], now: Date) -> String {
        let stats = ReportStats(rows)
        let shown = rows.reversed().prefix(2000)
        var html = """
            <!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
            <title>Rapports MetalHorizon</title><style>
            :root{--bg:#fff;--fg:#1d1d1f;--mute:#6e6e73;--line:#e5e5ea;--card:#f5f5f7;--accent:#0a84ff;--bad:#ff3b30;--warn:#ff9f0a}
            @media (prefers-color-scheme: dark){:root{--bg:#111;--fg:#f5f5f7;--mute:#98989d;--line:#2c2c2e;--card:#1c1c1e}}
            body{margin:0;padding:24px 16px;background:var(--bg);color:var(--fg);font:14px -apple-system,system-ui,sans-serif}
            h1{font-size:22px;margin:0 0 4px}.mute{color:var(--mute)}.stats{display:flex;flex-wrap:wrap;gap:12px;margin:16px 0}
            .stat{background:var(--card);border-radius:10px;padding:10px 14px}.stat b{display:block;font-size:20px}
            table{border-collapse:collapse;width:100%}th,td{text-align:left;padding:8px 6px;border-bottom:1px solid var(--line);vertical-align:top}
            th{font-size:12px;color:var(--mute);font-weight:600}.stars{color:var(--warn);white-space:nowrap}
            .kind{font-size:12px;border-radius:6px;padding:2px 6px;background:var(--card);white-space:nowrap}
            .crash,.problem{color:var(--bad)}a{color:var(--accent)}.excerpt{max-width:420px}
            </style></head><body>
            <h1>Rapports MetalHorizon</h1><div class="mute">Mis à jour le \(escape(formatter("d MMMM yyyy 'à' HH:mm", locale: "fr_FR").string(from: now)))</div>
            <div class="stats">
            <div class="stat"><b>\(stats.reports)</b>rapports</div>
            <div class="stat"><b>\(stats.averageRating.map { String(format: "%.1f ★", $0) } ?? "—")</b>note moyenne (\(stats.rated) notes)</div>
            <div class="stat"><b>\(escape(duration(stats.playSeconds)))</b>de jeu rapporté</div>
            <div class="stat"><b>\(stats.installations)</b>Mac différents</div>
            </div>

            """
        if !stats.topProblems.isEmpty || !stats.topFindings.isEmpty {
            html += "<p>"
            if !stats.topProblems.isEmpty {
                html += "<b>Ce qui ne marche pas, selon les joueurs :</b> " + stats.topProblems.map { "\(escape(featureName($0.id))) (\($0.count))" }.joined(separator: ", ") + "<br>"
            }
            if !stats.topFindings.isEmpty {
                html += "<b>Erreurs reconnues :</b> " + stats.topFindings.map { "<code>\(escape($0.id))</code> (\($0.count))" }.joined(separator: ", ")
            }
            html += "</p>\n"
        }
        html += "<table><tr><th>Reçu</th><th>Type</th><th>Note</th><th>Jusqu'où</th><th>Joueur et Mac</th><th>Jeu</th><th>Ce qu'il dit</th><th>Fichiers</th></tr>\n"
        for row in shown {
            let folder = row.folder.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "" }.joined(separator: "/")
            let stars = row.rating.map { $0 > 0 ? String(repeating: "★", count: $0) + String(repeating: "☆", count: 5 - $0) : "—" } ?? "—"
            var files = "<a href=\"\(folder)/report.json\">report.json</a>"
            if row.kind != "session" { files += " · <a href=\"\(folder)/REPORT.md\">REPORT.md</a> · <a href=\"\(folder)/logs.zip\">logs.zip</a>" }
            let problems = row.problems.isEmpty ? "" : "<br><span class=\"problem\">Problèmes : \(escape(row.problems.map(featureName).joined(separator: ", ")))</span>"
            let findings = row.findings.isEmpty ? "" : "<br><span class=\"mute\">\(escape(row.findings.prefix(4).joined(separator: ", ")))</span>"
            html += """
                <tr><td>\(escape(row.received.replacingOccurrences(of: "T", with: " ").replacingOccurrences(of: "Z", with: " UTC")))</td>\
                <td><span class="kind \(escape(row.kind))">\(escape(kindName(row.kind)))</span></td>\
                <td class="stars">\(stars)</td><td>\(escape(reachedName(row.reached)))\(problems)</td>\
                <td>\(escape(row.installation))<br><span class="mute">\(escape(row.chip)) · macOS \(escape(row.macos))</span></td>\
                <td>\(escape(row.edition)) · \(escape(row.appVersion))<br><span class="mute">\(escape(row.duration.map(duration) ?? ""))</span></td>\
                <td class="excerpt">\(escape(row.excerpt))\(findings)</td><td>\(files)</td></tr>

                """
        }
        html += "</table></body></html>\n"
        return html
    }

    public static func escape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for c in text {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.append(c)
            }
        }
        return out
    }

    public static func duration(_ seconds: Int) -> String {
        if seconds >= 3600 { return "\(seconds / 3600) h \(String(format: "%02d", (seconds % 3600) / 60)) min" }
        if seconds >= 60 { return "\(seconds / 60) min" }
        return "\(seconds) s"
    }

    static func kindName(_ kind: String) -> String {
        ["session": "Session", "feedback": "Avis", "problem": "Problème signalé", "crash": "Plantage"][kind] ?? kind
    }

    static func reachedName(_ reached: String) -> String {
        ["drove": "a roulé", "menu": "menu principal", "loading": "bloqué au chargement", "black": "écran noir",
         "never": "le jeu ne s'ouvre pas", "": ""][reached] ?? reached
    }

    static func featureName(_ feature: String) -> String {
        ["sound": "son", "controller": "manette", "online": "en ligne", "store": "boutique et add-ons", "picture": "photo de profil",
         "performance": "fluidité", "graphics": "affichage", "framegen": "génération d'images", "saves": "sauvegardes",
         "signin": "connexion"][feature] ?? feature
    }

    static func formatter(_ format: String, locale: String = "en_US_POSIX") -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: locale)
        f.dateFormat = format
        return f
    }

    static func size(of url: URL) -> Int64 {
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += Int64(values?.fileSize ?? 0) }
        }
        return total
    }
}
