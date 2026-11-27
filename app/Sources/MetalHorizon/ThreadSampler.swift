import Darwin
import Foundation

// Blackwell NEXT: where the game's CPU goes while it plays. "Débit limité" (streaming throttled) appears when driving
// fast through a city: the game cannot load textures fast enough. On the native route its x86-64 code runs under FEX;
// this shows which of its threads (by the name Wine gives them) use whole cores when it happens. Every 5 s the game's
// threads are read with proc_pidinfo (their own counters, no signal, nothing injected) and the busiest are written to
// the session's cpu.log, with the time, so the moment of the message can be found in it.

struct ThreadSample: Equatable {
    let id: UInt64
    let name: String
    let cpuNanos: UInt64
}

enum ThreadSampler {
    /// The process's threads now: id, name and CPU time used so far. Empty if the process is gone.
    static func sample(pid: pid_t) -> [ThreadSample] {
        var ids = [UInt64](repeating: 0, count: 4096)
        let bytes = proc_pidinfo(pid, PROC_PIDLISTTHREADS, 0, &ids, Int32(ids.count * MemoryLayout<UInt64>.size))
        guard bytes > 0 else { return [] }
        let count = Int(bytes) / MemoryLayout<UInt64>.size
        var samples: [ThreadSample] = []
        samples.reserveCapacity(count)
        for id in ids.prefix(count) {
            var info = proc_threadinfo()
            let got = proc_pidinfo(pid, PROC_PIDTHREADINFO, id, &info, Int32(MemoryLayout<proc_threadinfo>.size))
            guard got == MemoryLayout<proc_threadinfo>.size else { continue }
            let name = withUnsafeBytes(of: info.pth_name) { raw -> String in
                let chars = raw.bindMemory(to: CChar.self)
                return String(cString: Array(chars.prefix { $0 != 0 }) + [0])
            }
            samples.append(ThreadSample(id: id, name: name.isEmpty ? "thread" : name,
                                        cpuNanos: info.pth_user_time + info.pth_system_time))
        }
        return samples
    }

    /// The share of a core each thread used between two samples, busiest first.
    static func shares(previous: [ThreadSample], current: [ThreadSample], seconds: Double) -> [(id: UInt64, name: String, share: Double)] {
        guard seconds > 0 else { return [] }
        let before = Dictionary(previous.map { ($0.id, $0.cpuNanos) }, uniquingKeysWith: { a, _ in a })
        var busy: [(id: UInt64, name: String, share: Double)] = []
        for thread in current {
            guard let earlier = before[thread.id], thread.cpuNanos >= earlier else { continue }
            busy.append((thread.id, thread.name, Double(thread.cpuNanos - earlier) / (seconds * 1e9) * 100))
        }
        return busy.sorted { $0.share > $1.share }
    }

    /// One line: the share of a core each thread used between two samples, busiest first.
    static func line(previous: [ThreadSample], current: [ThreadSample], seconds: Double, at date: Date, top: Int = 8) -> String? {
        guard seconds > 0, !previous.isEmpty, !current.isEmpty else { return nil }
        let busy = shares(previous: previous, current: current, seconds: seconds)
        let total = busy.reduce(0) { $0 + $1.share }
        let saturated = busy.filter { $0.share >= 85 }.count
        let time = ISO8601DateFormatter.string(from: date, timeZone: .current, formatOptions: [.withTime, .withColonSeparatorInTime])
        let threads = busy.prefix(top).filter { $0.share >= 1 }.map { "\($0.name) \(Int($0.share.rounded()))%" }.joined(separator: ", ")
        return "\(time) total \(Int(total.rounded()))% (\(current.count) threads, \(saturated) at a full core): \(threads)"
    }

    /// The game's process: the Wine process whose command line names the game's executable.
    static func gamePID(executable: String = "forzahorizon6.exe") -> pid_t? {
        let pgrep = Process()
        pgrep.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        pgrep.arguments = ["-if", executable]
        let pipe = Pipe()
        pgrep.standardOutput = pipe
        pgrep.standardError = FileHandle.nullDevice
        guard (try? pgrep.run()) != nil else { return nil }
        pgrep.waitUntilExit()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        // the game itself, not xodus (its command line names the game too), and the one with the most threads
        return text.split(separator: "\n").compactMap { pid_t($0) }
            .filter { !executablePath(of: $0).lowercased().contains("xodus") }
            .max { sample(pid: $0).count < sample(pid: $1).count }
    }

    static func executablePath(of pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
    }
}

/// Blackwell NEXT: the game's freezes ("Débit limité", the game pausing while textures load) come with one of its
/// threads keeping a whole core while the others and the GPU wait. When the same thread stays at a full core for 2 s,
/// its stacks are captured: macOS's sample (3 s, nothing injected, the game keeps running) into
/// <session>/freeze-<time>.txt, and the process's memory map once (vmmap.txt), so tools/freeze-report names the code
/// the thread runs: the game's, FEX translating it, Wine, vkd3d-proton or Metal. At most every 30 s, 8 a session.
struct FreezeDetector {
    var threshold = 90.0
    var seconds = 2
    var gap: TimeInterval = 30
    var limit = 8
    private var hotThread: UInt64?
    private var hotSeconds = 0
    private var lastCapture: Date?
    private(set) var captures = 0

    /// One second of the game's threads: true when a capture should start now.
    mutating func feed(busiest: (id: UInt64, share: Double)?, at date: Date) -> Bool {
        guard let busiest, busiest.share >= threshold else { hotThread = nil; hotSeconds = 0; return false }
        if busiest.id == hotThread { hotSeconds += 1 } else { hotThread = busiest.id; hotSeconds = 1 }
        guard hotSeconds >= seconds, captures < limit else { return false }
        if let lastCapture, date.timeIntervalSince(lastCapture) < gap { return false }
        lastCapture = date
        captures += 1
        hotSeconds = 0
        return true
    }
}

/// Samples the game every second: <session>/cpu.log every 5 s, and the freeze captures above.
@MainActor
final class GameCPURecorder {
    static let shared = GameCPURecorder()
    private var timer: Timer?
    private var file: FileHandle?
    private var directory: URL?
    private var pid: pid_t?
    private var lastSecond: [ThreadSample] = []
    private var lastSecondDate = Date()
    private var lastLine: [ThreadSample] = []
    private var lastLineDate = Date()
    private var ticks = 0
    private var detector = FreezeDetector()
    private var mapped = false

    func start(sessionDirectory: URL, route: String) {
        stop()
        directory = sessionDirectory
        detector = FreezeDetector()
        mapped = false
        let url = sessionDirectory.appendingPathComponent("cpu.log")
        FileManager.default.createFile(atPath: url.path, contents: Data("== where the game's CPU goes, every 5 s (route \(route), \(ProcessInfo.processInfo.activeProcessorCount) cores; 100% is one core)\n".utf8))
        file = try? FileHandle(forWritingTo: url)
        file?.seekToEndOfFile()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        try? file?.close()
        file = nil
        pid = nil
        lastSecond = []
        lastLine = []
    }

    private func tick() {
        ticks += 1
        // the game's process can start after the run does (xodus first): looked for again until it has its threads
        if pid == nil || (ticks % 5 == 0 && ThreadSampler.sample(pid: pid!).count < 40) {
            pid = ThreadSampler.gamePID()
            lastSecond = []
            lastLine = []
        }
        guard let pid else { return }
        let now = Date()
        let current = ThreadSampler.sample(pid: pid)
        if !lastSecond.isEmpty {
            let busiest = ThreadSampler.shares(previous: lastSecond, current: current, seconds: now.timeIntervalSince(lastSecondDate)).first
            if detector.feed(busiest: busiest.map { ($0.id, $0.share) }, at: now) {
                capture(pid: pid, at: now, share: busiest?.share ?? 0)
            }
        }
        lastSecond = current
        lastSecondDate = now
        if lastLine.isEmpty { lastLine = current; lastLineDate = now; return }
        guard now.timeIntervalSince(lastLineDate) >= 4.9 else { return }
        if let line = ThreadSampler.line(previous: lastLine, current: current, seconds: now.timeIntervalSince(lastLineDate), at: now) {
            file?.write(Data((line + "\n").utf8))
        }
        lastLine = current
        lastLineDate = now
    }

    private func capture(pid: pid_t, at date: Date, share: Double) {
        guard let directory else { return }
        // freeze-HHMMSS.txt (ISO8601's .withTime alone gave an empty string, and every capture the same name)
        let stamp = DateFormatter()
        stamp.dateFormat = "HHmmss"
        let name = "freeze-\(stamp.string(from: date)).txt"
        file?.write(Data("\(ISO8601DateFormatter.string(from: date, timeZone: .current, formatOptions: [.withTime, .withColonSeparatorInTime])) FREEZE: a thread at \(Int(share.rounded()))% of a core for 2 s; its stacks in \(name)\n".utf8))
        let sample = Process()
        sample.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        sample.arguments = [String(pid), "3", "-mayDie", "-file", directory.appendingPathComponent(name).path]
        sample.standardOutput = FileHandle.nullDevice
        sample.standardError = FileHandle.nullDevice
        try? sample.run()
        guard !mapped else { return }
        mapped = true
        let mapURL = directory.appendingPathComponent("vmmap.txt")
        FileManager.default.createFile(atPath: mapURL.path, contents: nil)
        guard let out = try? FileHandle(forWritingTo: mapURL) else { return }
        let vmmap = Process()
        vmmap.executableURL = URL(fileURLWithPath: "/usr/bin/vmmap")
        vmmap.arguments = ["-wide", String(pid)]
        vmmap.standardOutput = out
        vmmap.standardError = FileHandle.nullDevice
        vmmap.terminationHandler = { _ in try? out.close() }
        try? vmmap.run()
    }
}
