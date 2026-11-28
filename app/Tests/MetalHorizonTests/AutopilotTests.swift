import XCTest
@testable import MetalHorizon

/// The Autopilot's rules on the one engine, without running anything.
final class AutopilotTests: XCTestCase {
    override class func setUp() { TestEnvironment.ensure() }

    /// No frame cap by default (2026-11-28; the native route capped at 30 before)
    func testThereIsNoDefaultFrameCap() {
        XCTAssertEqual(ResolvedRoute.native.noFrameCapTitle, "None")
    }

    private func outcome(exit: Int32, after seconds: TimeInterval, log: String = "", stopped: Bool = false) -> RunOutcome {
        RunOutcome(route: .native, exitCode: exit, duration: seconds, findings: Diagnostics.scan(text: log, source: "test"),
                   userStopped: stopped, options: (false, 0))
    }

    func testAnEarlyCrashIsRelaunchedOncePerPlay() {
        var health = RouteHealth()
        let crash = outcome(exit: 1, after: 40, log: "wine: Unhandled page fault on read access to 0000000000000010 at address 00006FFFF0001234")
        var d = Autopilot.afterRun(crash, health: &health, alreadyRelaunched: false)
        XCTAssertEqual(d.relaunch, .native, "the first early stop is relaunched")
        d = Autopilot.afterRun(crash, health: &health, alreadyRelaunched: true)
        XCTAssertNil(d.relaunch, "once the Play click had its relaunch, no second one")
        XCTAssertFalse(d.repairs.contains { $0.kind == .switchedEngine }, "there is no other engine")
        XCTAssertEqual(health.recentFailures(.native), 2)
    }

    func testProblemsTheEngineDidNotCauseAreLeftAlone() {
        var health = RouteHealth()
        let profile = outcome(exit: 1, after: 60, log: "Code d'erreur : E:43-1b-4")
        let d = Autopilot.afterRun(profile, health: &health, alreadyRelaunched: false)
        XCTAssertNil(d.relaunch)
        XCTAssertFalse(profile.engineFailure)
    }

    func testAPlayerStopIsNeverAFailure() {
        var health = RouteHealth()
        let d = Autopilot.afterRun(outcome(exit: 143, after: 20, stopped: true), health: &health, alreadyRelaunched: false)
        XCTAssertTrue(d.repairs.isEmpty)
        XCTAssertNil(d.relaunch)
        XCTAssertEqual(health.recentFailures(.native), 0)
    }

    func testALongRunIsRecordedAsASuccess() {
        var health = RouteHealth()
        _ = Autopilot.afterRun(outcome(exit: 0, after: 900), health: &health, alreadyRelaunched: false)
        XCTAssertNotNil(health.native.lastSuccess)
    }

    func testALicenceTimeoutRestartsTheXboxServiceAndTriesOnce() {
        var health = RouteHealth()
        let run = outcome(exit: 143, after: 200, log: "STOP: the Xbox licence request did not answer in 3 minutes (network, or the Xbox service): stopping it.")
        var d = Autopilot.afterRun(run, health: &health, alreadyRelaunched: false)
        XCTAssertTrue(d.restartXboxService)
        XCTAssertEqual(d.relaunch, .native)
        d = Autopilot.afterRun(run, health: &health, alreadyRelaunched: true)
        XCTAssertNil(d.relaunch)
    }

    func testRepairsAreWrittenDownAndReadBack() {
        let before = RepairLog.all().count
        RepairLog.record(Repair(title: "Test repair", detail: "from AutopilotTests", kind: .fixed))
        XCTAssertEqual(RepairLog.all().count, before + 1)
        XCTAssertEqual(RepairLog.recent().first?.title, "Test repair")
    }

    func testNativeEngineIssuesAreRecognized() {
        XCTAssertTrue(Diagnostics.scan(text: "crash at xtajit64.dll+0x1177ac", source: "t").contains { $0.id == "native-emulator-crash" })
        XCTAssertTrue(Diagnostics.scan(text: "vkd3d: VK_ERROR_DEVICE_LOST", source: "t").contains { $0.id == "native-device-lost" })
        XCTAssertTrue(Diagnostics.scan(text: "STOP: the native engine's signed loader is missing (WineLoader.app)", source: "t").contains { $0.id == "native-loader" })
    }

    /// Issue #14: the game's own crash window ends with exit 0 after two minutes; the log shows the crash.
    func testACrashWithExitZeroIsStillAFailure() {
        var health = RouteHealth()
        let line = "wine: Unimplemented function concrt140.dll.??0_Concurrent_queue_iterator_base_v4@details@Concurrency@@IEAA@AEBV_Concurrent_queue_base_v4@12@@Z called at address 00006FFFFFAE2B98 (thread 0218), starting debugger..."
        let run = outcome(exit: 0, after: 148, log: line)
        XCTAssertTrue(run.crashed)
        XCTAssertTrue(run.failed)
        XCTAssertTrue(run.engineFailure)
        let d = Autopilot.afterRun(run, health: &health, alreadyRelaunched: false)
        XCTAssertEqual(d.relaunch, .native)
    }
}
