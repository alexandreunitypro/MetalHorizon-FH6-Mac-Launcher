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

    /// One line: the share of a core each thread used between two samples, busiest first.
    static func line(previous: [ThreadSample], current: [ThreadSample], seconds: Double, at date: Date, top: Int = 8) -> String? {
        guard seconds > 0, !previous.isEmpty, !current.isEmpty else { return nil }
        let before = Dictionary(previous.map { ($0.id, $0.cpuNanos) }, uniquingKeysWith: { a, _ in a })
        var busy: [(String, Double)] = []
        var total = 0.0
        for thread in current {
            guard let earlier = before[thread.id], thread.cpuNanos >= earlier else { continue }
            let share = Double(thread.cpuNanos - earlier) / (seconds * 1e9) * 100
            total += share
            busy.append((thread.name, share))
        }
        busy.sort { $0.1 > $1.1 }
        let saturated = busy.filter { $0.1 >= 85 }.count
        let time = ISO8601DateFormatter.string(from: date, timeZone: .current, formatOptions: [.withTime, .withColonSeparatorInTime])
        let threads = busy.prefix(top).filter { $0.1 >= 1 }.map { "\($0.0) \(Int($0.1.rounded()))%" }.joined(separator: ", ")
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

/// Samples the game every 5 s into <session>/cpu.log while it runs.
@MainActor
final class GameCPURecorder {
    static let shared = GameCPURecorder()
    private var timer: Timer?
    private var file: FileHandle?
    private var pid: pid_t?
    private var previous: [ThreadSample] = []
    private var previousDate = Date()

    func start(sessionDirectory: URL, route: String) {
        stop()
        let url = sessionDirectory.appendingPathComponent("cpu.log")
        FileManager.default.createFile(atPath: url.path, contents: Data("== where the game's CPU goes, every 5 s (route \(route), \(ProcessInfo.processInfo.activeProcessorCount) cores; 100% is one core)\n".utf8))
        file = try? FileHandle(forWritingTo: url)
        file?.seekToEndOfFile()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        try? file?.close()
        file = nil
        pid = nil
        previous = []
    }

    private func tick() {
        // the game's process can start after the run does (xodus first): looked for again until it has its threads
        if pid == nil || ThreadSampler.sample(pid: pid!).count < 40 {
            pid = ThreadSampler.gamePID()
            previous = []
        }
        guard let pid else { return }
        let now = Date()
        let current = ThreadSampler.sample(pid: pid)
        if let line = ThreadSampler.line(previous: previous, current: current, seconds: now.timeIntervalSince(previousDate), at: now) {
            file?.write(Data((line + "\n").utf8))
        }
        previous = current
        previousDate = now
    }
}
