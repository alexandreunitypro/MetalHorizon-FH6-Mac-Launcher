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

    func testNoLineWithoutTwoSamples() {
        XCTAssertNil(ThreadSampler.line(previous: [], current: [ThreadSample(id: 1, name: "a", cpuNanos: 5)], seconds: 5, at: Date()))
        XCTAssertTrue(ThreadSampler.sample(pid: 999_999).isEmpty, "a process that is gone")
    }
}
