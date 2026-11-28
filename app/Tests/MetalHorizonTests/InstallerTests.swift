import XCTest
@testable import MetalHorizon

// The installer end to end, in a throwaway folder: the two release tarballs (taken from MH_COMPONENTS_DIR, default
// ~/BlackwellEngine-build; with MH_TEST_DOWNLOAD=1, downloaded from the public release), Apple's licence declined then
// accepted, the shim assembled, and the Play script's dry run.
//   cd app && swift test          MH_TEST_DOWNLOAD=1 swift test
// Only this test accepts Apple's licence (for its own throwaway copy); the app always asks the user.
final class InstallerTests: XCTestCase {
    static var root: URL { TestEnvironment.root }

    override class func setUp() { TestEnvironment.ensure() }

    private func components() throws -> [String: Component] {
        let json = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("components.json")
        let list = try JSONDecoder().decode([String: [Component]].self, from: Data(contentsOf: json))["components"] ?? []
        return Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
    }

    func testInstallEverythingThenPlayDryRun() async throws {
        XCTAssertEqual(supportDirectory.path, Self.root.path)
        let all = try components()
        let engine = try XCTUnwrap(all["engine"]), d3dmetal = try XCTUnwrap(all["d3dmetal"])

        // Blackwell Engine: no licence to accept
        var asked = 0
        try await Installer.install(engine, confirm: { _ in asked += 1; return false }, progress: { _, _ in })
        XCTAssertEqual(asked, 0)
        XCTAssertTrue(engine.isInstalled)
        XCTAssertTrue(fileExists(installedEngineDirectory + "/bin/wine"))
        XCTAssertTrue(fileExists(installedEngineDirectory + "/lib/libgnutls.30.dylib"))

        // D3DMetal: declining installs nothing
        do {
            try await Installer.install(d3dmetal, confirm: { _ in false }, progress: { _, _ in })
            XCTFail("declined licence must stop the install")
        } catch InstallError.declined {}
        XCTAssertFalse(d3dmetal.isInstalled)
        XCTAssertFalse(fileExists(installedD3DMetalDirectory))

        // accepting: the licence shown is Apple's file from the tarball
        var shown = ""
        try await Installer.install(d3dmetal, confirm: { url in
            shown = (try? NSAttributedString(url: url, options: [:], documentAttributes: nil).string) ?? ""
            return true
        }, progress: { _, _ in })
        XCTAssertTrue(shown.contains("Apple"))
        XCTAssertTrue(d3dmetal.isInstalled)
        let unixHalf = installedD3DMetalDirectory + "/wine/x86_64-unix/d3d12.so"
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: unixHalf), "Apple's .so files must stay links")

        // the shim
        try Installer.prepareShim(engine: installedEngineDirectory, d3dmetal: installedD3DMetalDirectory)
        let apple = [UInt8](try Data(contentsOf: URL(fileURLWithPath: installedD3DMetalDirectory + "/wine/x86_64-windows/d3d12.dll")))
        let copy = [UInt8](try Data(contentsOf: URL(fileURLWithPath: shimDirectory + "/x86_64-windows/apd12.dll")))
        let at = try XCTUnwrap(PEFile.exportNameOffset(copy))
        XCTAssertEqual(String(decoding: copy[at..<at + 9], as: UTF8.self), "apd12.dll")
        XCTAssertEqual(String(decoding: apple[at..<at + 9], as: UTF8.self), "d3d12.dll", "Apple's own file is untouched")
        XCTAssertEqual(zip(apple, copy).filter { $0 != $1 }.count, 2, "only the export name differs (d3 -> ap)")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: shimDirectory + "/x86_64-unix/apd12.so"), unixHalf)
    }

    /// The native engine as users get it: Highball's release zip (its signed WineLoader.app, signature checked) and the
    /// Blackwell Engine Native bundle, then the loader link. Uses the archives already on this Mac; skipped elsewhere.
    func testInstallTheNativeEngineAndLinkItsLoader() async throws {
        let all = try components()
        let loader = try XCTUnwrap(all["wineloader"]), native = try XCTUnwrap(all["engine-native"])
        let home = FileManager.default.homeDirectoryForCurrentUser
        let sources = [home.appendingPathComponent("BlackwellEngine-build/arm64-inputs/Highball-0.10.26.zip"),
                       // the bundle the pins name, whichever version that is
                       home.appendingPathComponent("BlackwellEngine-build/native-out")
                           .appendingPathComponent(URL(string: native.url)!.lastPathComponent)]
        guard sources.allSatisfy({ fileExists($0.path) }) else { throw XCTSkip("the native archives are not on this Mac") }
        for source in sources {
            let cached = downloadCache.appendingPathComponent(source.lastPathComponent)
            if !fileExists(cached.path) { try FileManager.default.copyItem(at: source, to: cached) }
        }
        try await Installer.install(loader, confirm: { _ in false }, progress: { _, _ in })
        XCTAssertTrue(loader.isInstalled)
        XCTAssertTrue(NativeEngine.loaderSignatureValid(), "Highball's signed loader keeps its signature once installed")
        XCTAssertFalse(fileExists(wineLoaderAppDirectory + "/.metalhorizon-component.json"), "nothing is written inside the signed bundle")

        try await Installer.install(native, confirm: { _ in false }, progress: { _, _ in })
        XCTAssertTrue(native.isInstalled)
        XCTAssertTrue(NativeEngine.filesPresent)
        XCTAssertTrue(NativeEngine.linked, "the installer links the engine's wine to the signed loader")
        XCTAssertTrue(NativeEngine.check(facts: MachineFacts(appleSilicon: true, macOSMajor: 27, macOSMinor: 2, memoryGB: 48)).ok)

        // a loader that moved is relinked
        try FileManager.default.removeItem(atPath: NativeEngine.unixLoaderLink)
        try FileManager.default.createSymbolicLink(atPath: NativeEngine.unixLoaderLink, withDestinationPath: "/nowhere/wine")
        XCTAssertFalse(NativeEngine.linked)
        let repairs = Autopilot.beforePlay(setup: Setup(edition: .xbox, gameDirectory: "/nonexistent"))
        XCTAssertTrue(NativeEngine.linked)
        XCTAssertTrue(repairs.contains { $0.title.contains("loader link repaired") })
    }
}
