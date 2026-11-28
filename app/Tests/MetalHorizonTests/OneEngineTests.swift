import XCTest
@testable import MetalHorizon

/// One engine for every edition: Blackwell Engine Native, on any Apple silicon Mac with macOS 27, whatever its memory.
final class OneEngineTests: XCTestCase {
    override class func setUp() { TestEnvironment.ensure() }

    func testEveryEditionPlaysOnTheNativeEngine() {
        for edition in Edition.allCases {
            let setup = Setup(edition: edition, gameDirectory: "/nonexistent")
            XCTAssertEqual(setup.engine, NativeEngine.engine, "\(edition)")
            XCTAssertEqual(setup.optionsEnvironment(gameInput: false)["MH_ROUTE"], "native", "\(edition)")
            XCTAssertEqual(setup.optionsEnvironment(gameInput: false)["MH_NATIVE"], NativeEngine.directory, "\(edition)")
        }
    }

    func testAnyMacWithMacOS27TakesItWhateverItsMemory() {
        for memory in [8, 16, 24, 48] {
            let facts = MachineFacts(appleSilicon: true, macOSMajor: 27, macOSMinor: 0, memoryGB: memory)
            XCTAssertTrue(facts.nativeSupported, "\(memory) GB")
            XCTAssertEqual(RouteDecision.decide(facts: facts).route, .native)
            XCTAssertFalse(RouteDecision.decide(facts: facts).reason.contains("needs"), "\(memory) GB")
        }
        // below macOS 27, or on Intel, the game does not run: no other engine to fall back to
        let old = MachineFacts(appleSilicon: true, macOSMajor: 26, macOSMinor: 4, memoryGB: 48)
        XCTAssertFalse(old.nativeSupported)
        XCTAssertTrue(RouteDecision.decide(facts: old).reason.contains("macOS 27"))
        XCTAssertFalse(MachineFacts(appleSilicon: false, macOSMajor: 27, macOSMinor: 2, memoryGB: 64).nativeSupported)
    }

    func testEachEditionHasItsOwnNativePrefix() {
        var xbox = Setup(edition: .xbox, gameDirectory: "/Games/FH6")
        XCTAssertEqual(xbox.prefix, "/Games/FH6/.metalhorizon-native")
        xbox.edition = .steam
        XCTAssertEqual(xbox.prefix, defaultSteamPrefix)
        XCTAssertTrue(defaultSteamPrefix.hasSuffix("/Steam Native"), "a new prefix: the Rosetta one is kept apart")
        XCTAssertEqual(xbox.legacySteamPrefixPath, legacySteamPrefix)
        xbox.steamPrefix = "/Bottles/Steam"
        XCTAssertEqual(xbox.legacySteamPrefixPath, "/Bottles/Steam", "the bottle picked earlier is where the game is cloned from")
        XCTAssertEqual(xbox.prefix, defaultSteamPrefix)
        var local = Setup(edition: .localExe, gameDirectory: "")
        local.customExePath = "/Volumes/SSD/FH6/forzahorizon6.exe"
        XCTAssertEqual(local.prefix, "/Volumes/SSD/FH6/.metalhorizon-native")
    }

    func testTheSteamEnvironmentNamesBothPrefixes() {
        var setup = Setup(edition: .steam, gameDirectory: "")
        setup.steamPrefix = "/Bottles/Steam"
        let env = setup.steamEnvironment()
        XCTAssertEqual(env["MH_PREFIX"], defaultSteamPrefix)
        XCTAssertEqual(env["MH_LEGACY_PREFIX"], "/Bottles/Steam")
        XCTAssertNil(env["MH_D3DMETAL"])
        XCTAssertNil(env["MH_SHIM"])
    }
}
