import Foundation

// MetalHorizon's Autopilot: what the app checks and repairs by itself, before each Play and after each run, so the
// player never has to read a log. Two rules hold everywhere:
//   1. Never touch the player's data: saves, the game's files and the sign-in are only ever read. A repair rebuilds
//      something MetalHorizon made (a link, a component, a running service), or changes one of its own settings.
//   2. Every action is written down (repairs.json, shown in the window and in Export Diagnostics), with what was
//      seen and what was done, and a setting the Autopilot changed is one the player can change back.

/// One thing the Autopilot did.
struct Repair: Codable, Identifiable, Equatable {
    var id = UUID()
    var date = Date()
    var title: String          // what was done, in a few words
    var detail: String         // what was seen and why this fixes it
    var kind: Kind

    enum Kind: String, Codable {
        case fixed          // something was repaired
        case reconfigured   // a setting was changed
        case relaunched     // the game was started again
        case switchedEngine // the run moved to the other engine
        case note           // seen, nothing to change
    }
}

enum RepairLog {
    static var file: URL { logDirectory.appendingPathComponent("repairs.json") }

    static func all() -> [Repair] {
        guard let data = try? Data(contentsOf: file),
              let list = try? JSONDecoder.iso.decode([Repair].self, from: data) else { return [] }
        return list
    }

    /// The repairs of the last day, newest first.
    static func recent(within interval: TimeInterval = 86_400, now: Date = Date()) -> [Repair] {
        all().filter { now.timeIntervalSince($0.date) < interval }.sorted { $0.date > $1.date }
    }

    static func record(_ repair: Repair) {
        var list = all()
        list.append(repair)
        if let data = try? JSONEncoder.iso.encode(Array(list.suffix(200))) { try? data.write(to: file, options: .atomic) }
        // the same line in repairs.log, which Export Diagnostics has always carried
        let line = "\(ISO8601DateFormatter().string(from: repair.date)) [\(repair.kind.rawValue)] \(repair.title): \(repair.detail)\n"
        let text = logDirectory.appendingPathComponent("repairs.log")
        if let handle = try? FileHandle(forWritingTo: text) {
            handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close()
        } else {
            try? line.write(to: text, atomically: true, encoding: .utf8)
        }
    }
}

/// How a run ended, as the Autopilot sees it.
struct RunOutcome {
    var route: ResolvedRoute
    var exitCode: Int32
    var duration: TimeInterval
    var findings: [Finding]
    var userStopped: Bool          // Force Quit or Stop: never a failure to act on
    var options: (metalFX: Bool, maxFPS: Int)

    /// A run that lasted, or ended cleanly after the game had time to start.
    /// The log shows the game itself crashed. Its exit code says nothing: Wine's debugger and the game's own crash
    /// window (FHE01) end with exit 0 (issue #14: five crashes in a row, none seen as a failure).
    var crashed: Bool {
        has("wine-unimplemented", "page-fault", "macos-abort", "native-emulator-crash", "native-device-lost", "native-vulkan-driver", "killed-9")
    }
    var succeeded: Bool { !userStopped && !crashed && (duration >= 300 || (exitCode == 0 && duration >= 90)) }
    var failed: Bool { !userStopped && !succeeded && (crashed || exitCode != 0 || duration < 90) }

    func has(_ ids: String...) -> Bool { findings.contains { ids.contains($0.id) } }

    /// A failure the engine causes (a crash before the game got going, the graphics device lost, the emulator),
    /// rather than the account, the network or the game's files, which another engine would not change.
    var engineFailure: Bool {
        guard failed else { return false }
        if has("xodus-package-missing", "xbox-not-downloaded", "forza-invalid-profile", "steam-auth", "stop-message",
               "xodus-service-down", "xodus-license") { return false }
        return has("wine-unimplemented", "page-fault", "macos-abort", "native-emulator-crash", "native-device-lost", "native-vulkan-driver",
                   "gpu-unsupported", "fhe21-amd", "concrt-crash") || (exitCode != 0 && duration < 120)
    }
}

/// What the Autopilot decided after a run.
struct AfterRunDecision {
    var repairs: [Repair] = []
    var relaunch: ResolvedRoute?        // start the game again at once
    var restartXboxService = false
}

enum Autopilot {
    /// The rules, applied to a run that just ended. `health` is updated in place (and saved by the caller).
    /// `alreadyRelaunched`: the Play click already got its one automatic relaunch. There is one engine: a run that
    /// failed is started again once on it; there is no other engine to move the game to.
    static func afterRun(_ run: RunOutcome, health: inout RouteHealth, alreadyRelaunched: Bool, now: Date = Date()) -> AfterRunDecision {
        var decision = AfterRunDecision()
        if run.userStopped { return decision }
        if run.succeeded {
            health.recordSuccess(run.route, at: now)
            return decision
        }
        guard run.failed else { return decision }
        health.recordFailure(run.route, at: now)

        // The licence never answered: a fresh Xbox service and one more try.
        if run.has("xodus-licence-timeout") {
            decision.restartXboxService = true
            decision.repairs.append(Repair(title: "Xbox service restarted",
                                           detail: "The licence request got no answer for 3 minutes; the next try starts a fresh xodus-service.",
                                           kind: .fixed))
            if !alreadyRelaunched {
                decision.relaunch = run.route
                decision.repairs.append(Repair(title: "Game started again", detail: "One more try after the licence request timed out.", kind: .relaunched))
            }
            return decision
        }

        // One automatic relaunch per Play when the engine stopped the game before it got going: most early stops are
        // timing, and the player should not have to click again.
        guard run.engineFailure else { return decision }
        if !alreadyRelaunched && (run.duration < 180 || (run.crashed && run.duration < 600)) {
            decision.relaunch = run.route
            decision.repairs.append(Repair(title: "Game started again",
                                           detail: "It stopped \(Int(run.duration)) s after Play (exit \(run.exitCode)); one automatic relaunch.",
                                           kind: .relaunched))
        }
        return decision
    }

    /// Before Play: what can be repaired without asking, repaired. Returns what was done; throws nothing (a repair
    /// that fails is written down and Play goes on, the run's own checks stop it if they must).
    static func beforePlay(setup: Setup, runtime: URL = URL(fileURLWithPath: "/private/tmp/xodus-runtime-test")) -> [Repair] {
        var done: [Repair] = []
        if NativeEngine.filesPresent && NativeEngine.loaderPresent && !NativeEngine.linked {
            do {
                try NativeEngine.linkLoader()
                done.append(Repair(title: "Native engine's loader link repaired",
                                   detail: "The engine's wine pointed somewhere else (the app or the loader moved); it points at the signed loader again.",
                                   kind: .fixed))
            } catch {
                done.append(Repair(title: "Could not repair the native engine's loader link", detail: "\(error)", kind: .note))
            }
        }
        // xodus-service alive without its socket: it cannot answer the game, which then fails to sign in. A stale one
        // goes; the Play script starts a fresh one.
        if setup.edition == .xbox {
            let socket = runtime.appendingPathComponent("xodus.sock").path
            if NativeEngine.run("/usr/bin/pgrep", ["-f", "xodus-service"]).status == 0 && !fileExists(socket) {
                NativeEngine.run("/usr/bin/pkill", ["-f", "xodus-service"])
                done.append(Repair(title: "Xbox service restarted",
                                   detail: "xodus-service was running without its socket, so the game could not reach the Xbox account; a fresh one starts with Play.",
                                   kind: .fixed))
            }
        }
        // Leftovers of a run that crashed: a wineserver still holding the prefix makes the next start hang. Not for
        // Steam: its client shares the prefix and keeps its sign-in only when stopped its own way (the Steam script).
        if setup.edition != .steam, fileExists(setup.engine + "/bin/wineserver"), fileExists(setup.prefix),
           NativeEngine.run("/usr/bin/pgrep", ["-f", "forzahorizon6.exe"]).status != 0 {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: setup.engine + "/bin/wineserver")
            task.arguments = ["-k"]
            task.environment = ["WINEPREFIX": setup.prefix]
            if (try? task.run()) != nil { task.waitUntilExit() }
        }
        return done
    }
}
