import Foundation
import XCTest
@testable import MetalHorizon

/// Blackwell NEXT's CPU recorder on a real process: this one, with a thread kept busy on purpose.
final class ThreadSamplerTests: XCTestCase {
    func testABusyThreadShowsAsAFullCore() {
        let stop = UnsafeMutablePointer<Bool>.allocate(capacity: 1)
        stop.pointee = false
        defer { stop.deallocate() }
        let busy = Thread {
            pthread_setname_np("mh-busy-test")
            var x = 0.0
            while !stop.pointee { x += sin(x) }
        }
        busy.start()
        Thread.sleep(forTimeInterval: 0.3)
        let pid = getpid()
        let first = ThreadSampler.sample(pid: pid)
        XCTAssertFalse(first.isEmpty)
        Thread.sleep(forTimeInterval: 1.0)
        let second = ThreadSampler.sample(pid: pid)
        stop.pointee = true
        let line = ThreadSampler.line(previous: first, current: second, seconds: 1.0, at: Date()) ?? ""
        XCTAssertTrue(line.contains("mh-busy-test"), line)
        let share = line.components(separatedBy: "mh-busy-test ").last?.prefix { $0.isNumber }
        XCTAssertGreaterThanOrEqual(Int(share ?? "") ?? 0, 70, line)
        XCTAssertTrue(line.contains("at a full core"), line)
    }

    /// A capture starts when the same thread keeps a full core for 2 s, never twice within 30 s, at most 8 times.
    func testFreezeDetectorWantsTwoSecondsOfTheSameThread() {
        var d = FreezeDetector()
        let t0 = Date()
        XCTAssertFalse(d.feed(busiest: (1, 95), at: t0))
        XCTAssertFalse(d.feed(busiest: (2, 95), at: t0 + 1), "another thread: counting starts again")
        XCTAssertTrue(d.feed(busiest: (2, 96), at: t0 + 2))
        XCTAssertFalse(d.feed(busiest: (2, 97), at: t0 + 3))
        XCTAssertFalse(d.feed(busiest: (2, 97), at: t0 + 4), "within 30 s of the last capture")
        XCTAssertFalse(d.feed(busiest: (2, 40), at: t0 + 40))
        XCTAssertFalse(d.feed(busiest: (2, 99), at: t0 + 41))
        XCTAssertTrue(d.feed(busiest: (2, 99), at: t0 + 42))
        XCTAssertFalse(d.feed(busiest: nil, at: t0 + 43))
        var many = FreezeDetector()
        var started = 0
        for second in 0..<2000 where many.feed(busiest: (7, 100), at: t0 + Double(second)) { started += 1 }
        XCTAssertEqual(started, 8, "8 captures a session at most")
    }

    func testNoLineWithoutTwoSamples() {
        XCTAssertNil(ThreadSampler.line(previous: [], current: [ThreadSample(id: 1, name: "a", cpuNanos: 5)], seconds: 5, at: Date()))
        XCTAssertTrue(ThreadSampler.sample(pid: 999_999).isEmpty, "a process that is gone")
    }
}
