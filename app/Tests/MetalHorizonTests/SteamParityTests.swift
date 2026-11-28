import XCTest
@testable import MetalHorizon

/// The Steam edition gets what the Xbox edition gets: the same engine, the same game options, the Autopilot's repairs
/// after a run and the Doctor's checks on its own runs.
final class SteamParityTests: XCTestCase {
    override class func setUp() { TestEnvironment.ensure() }

    private func outcome(_ log: String, exit: Int32 = 1, after seconds: TimeInterval = 40) -> RunOutcome {
        RunOutcome(route: .native, exitCode: exit, duration: seconds, findings: Diagnostics.scan(text: log, source: "test"),
                   userStopped: false, options: (false, 0))
    }

    /// With the same choices, the Steam run gets every option the Xbox run gets: the engine, HUD, frame cap, GameInput,
    /// relaunches.
    func testSteamGetsEveryGameOptionTheXboxEditionGets() {
        func setup(_ edition: Edition) -> Setup {
            var s = Setup(edition: edition, gameDirectory: "/nonexistent")
            s.metalHUD = false; s.maxFPS = 45; s.autoRetry = true
            return s
        }
        let xbox = setup(.xbox).optionsEnvironment(gameInput: true)
        let steam = setup(.steam).steamEnvironment(gameInput: true)
        XCTAssertEqual(xbox["MH_ROUTE"], "native")
        for (key, value) in xbox {
            XCTAssertEqual(steam[key], value, "\(key) differs on Steam")
        }
    }

    func testEveryEditionsGameIsAGameRun() {
        XCTAssertEqual(Edition.allCases.map(GameRun.kind(for:)), ["play", "steam-play", "local-play"])
        for edition in Edition.allCases { XCTAssertTrue(GameRun.isGame(GameRun.kind(for: edition))) }
        XCTAssertFalse(GameRun.isGame("install"))
        XCTAssertFalse(GameRun.isGame("steam-open"))
        // each edition sees its own games, and the installs it shares
        XCTAssertTrue(GameRun.belongs("steam-play", to: .steam))
        XCTAssertTrue(GameRun.belongs("steam-install", to: .steam))
        XCTAssertFalse(GameRun.belongs("play", to: .steam))
        XCTAssertTrue(GameRun.belongs("play", to: .xbox))
        XCTAssertFalse(GameRun.belongs("local-play", to: .xbox))
        XCTAssertFalse(GameRun.belongs("steam-play", to: .xbox))
        XCTAssertTrue(GameRun.belongs("local-play", to: .localExe))
        XCTAssertFalse(GameRun.belongs("play", to: .localExe))
        XCTAssertTrue(GameRun.belongs("install", to: .xbox))
        XCTAssertTrue(GameRun.belongs("install", to: .localExe))
    }

    /// A run the engine stopped early is started again once, on the one engine; there is no other engine to move to.
    func testAnEarlyEngineStopIsRelaunchedOnceOnTheSameEngine() {
        var health = RouteHealth()
        let crash = outcome("wine: Unhandled page fault on read access to 0000000000000010 at address 00006FFFF0001234")
        var d = Autopilot.afterRun(crash, health: &health, alreadyRelaunched: false)
        XCTAssertEqual(d.relaunch, .native)
        XCTAssertFalse(d.repairs.contains { $0.kind == .switchedEngine })
        d = Autopilot.afterRun(crash, health: &health, alreadyRelaunched: true)
        XCTAssertNil(d.relaunch, "one relaunch per Play")
        XCTAssertEqual(health.recentFailures(.native), 2)
    }
}
