import XCTest
@testable import MetalHorizon

/// The Steam edition gets what the Xbox edition gets, as close as its own engine allows: the same game options, the
/// Autopilot's repairs after a run and the Doctor's checks on its own runs. Only the engine switch stays Xbox and Local's.
final class SteamParityTests: XCTestCase {
    override class func setUp() { TestEnvironment.ensure() }

    private let m5 = MachineFacts(appleSilicon: true, macOSMajor: 27, macOSMinor: 2, memoryGB: 48)

    private func outcome(_ log: String, exit: Int32 = 1, after seconds: TimeInterval = 40, metalFX: Bool = false) -> RunOutcome {
        RunOutcome(route: .d3dmetal, exitCode: exit, duration: seconds, findings: Diagnostics.scan(text: log, source: "test"),
                   userStopped: false, options: (metalFX, 0))
    }

    /// With the same engine (the Rosetta line in its record) and the same choices, the Steam run gets every option the
    /// Xbox run gets: HUD, MetalFX, frame cap, GameInput, sync, relaunches, the Blackwell Pacer and the Trap Boost.
    func testSteamGetsEveryGameOptionTheXboxEditionGets() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(#"{"name": "Blackwell Engine", "version": "1.4.1", "rosettaLine": "pacer"}"#.utf8)
            .write(to: folder.appendingPathComponent("metalhorizon.json"))
        func setup(_ edition: Edition) -> Setup {
            var s = Setup(edition: edition, gameDirectory: "/nonexistent", engineDirectory: folder.path)
            s.metalHUD = false; s.metalFX = true; s.maxFPS = 45; s.plainSync = true; s.autoRetry = true
            return s
        }
        let xbox = setup(.xbox).optionsEnvironment(gameInput: true)
        let steam = setup(.steam).steamEnvironment(gameInput: true)
        XCTAssertEqual(xbox["BW_PACER"], "auto")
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

    func testOnlySteamStaysOutOfTheEngineSwitch() {
        XCTAssertFalse(Autopilot.Policy(edition: .steam).canSwitchEngine)
        XCTAssertFalse(Autopilot.Policy(edition: .steam).recordsHealth)
        XCTAssertTrue(Autopilot.Policy(edition: .xbox).canSwitchEngine)
        XCTAssertTrue(Autopilot.Policy(edition: .localExe).recordsHealth)
    }

    /// A Steam run that the engine stopped early gets the Xbox edition's repairs (MetalFX off, one relaunch), and two in
    /// a day keep it on D3DMetal: the Steam edition has no native engine to move to.
    func testASteamEngineStopGetsTheRepairsAndStaysOnD3DMetal() {
        let policy = Autopilot.Policy(edition: .steam)
        var health = RouteHealth()
        let now = Date()
        let crash = outcome("wine: Unhandled page fault on read access to 0000000000000010 at address 00006FFFF0001234", metalFX: true)
        var d = Autopilot.afterRun(crash, health: &health, nativeAvailable: policy.canSwitchEngine, facts: m5,
                                   preference: .automatic, alreadyRelaunched: false, now: now)
        XCTAssertTrue(d.disableMetalFX)
        XCTAssertEqual(d.relaunch, .d3dmetal)
        d = Autopilot.afterRun(crash, health: &health, nativeAvailable: policy.canSwitchEngine, facts: m5,
                               preference: .automatic, alreadyRelaunched: false, now: now.addingTimeInterval(60))
        XCTAssertFalse(d.repairs.contains { $0.kind == .switchedEngine }, "no native engine on Steam")
        XCTAssertFalse(health.isBenched(.d3dmetal, now: now.addingTimeInterval(61)))
        XCTAssertEqual(d.relaunch, .d3dmetal)
    }

    func testAnMsyncFailureOnSteamTurnsPlainSyncOn() {
        var health = RouteHealth()
        let d = Autopilot.afterRun(outcome("0130:err:sync:msync_init Failed bootstrap_look_up"), health: &health,
                                   nativeAvailable: false, facts: m5, preference: .automatic, alreadyRelaunched: false)
        XCTAssertTrue(d.syncOff)
    }
}
