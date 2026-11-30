import XCTest
@testable import MetalHorizon

final class SteamRecoveryTests: XCTestCase {
    private let fm = FileManager.default

    private func fixture() throws -> (root: URL, home: URL, volumes: URL, library: URL, game: URL) {
        let root = fm.temporaryDirectory.appendingPathComponent("steam-recovery-\(UUID().uuidString)", isDirectory: true)
        let home = root.appendingPathComponent("Home", isDirectory: true)
        let volumes = root.appendingPathComponent("Volumes", isDirectory: true)
        let library = volumes.appendingPathComponent("Funky SSD/Forza Library", isDirectory: true)
        let game = library.appendingPathComponent("steamapps/common/FH6 Install", isDirectory: true)
        try fm.createDirectory(at: home.appendingPathComponent("Library/Application Support/Steam/steamapps"), withIntermediateDirectories: true)
        try fm.createDirectory(at: game, withIntermediateDirectories: true)
        try fm.createDirectory(at: volumes, withIntermediateDirectories: true)
        try Data("MZ".utf8).write(to: game.appendingPathComponent("forzahorizon6.exe"))
        try Data("Steam API".utf8).write(to: game.appendingPathComponent("steam_api64.dll"))
        let rootSteam = home.appendingPathComponent("Library/Application Support/Steam")
        let vdf = "\"libraryfolders\"\n{\n\t\"1\"\n\t{\n\t\t\"path\"\t\t\"\(library.path)\"\n\t}\n}\n"
        try vdf.write(to: rootSteam.appendingPathComponent("steamapps/libraryfolders.vdf"), atomically: true, encoding: .utf8)
        let manifest = "\"AppState\"\n{\n\t\"appid\"\t\t\"\(steamAppID)\"\n\t\"StateFlags\"\t\t\"4\"\n\t\"installdir\"\t\t\"FH6 Install\"\n\t\"buildid\"\t\t\"12345\"\n}\n"
        try manifest.write(to: library.appendingPathComponent("steamapps/appmanifest_\(steamAppID).acf"), atomically: true, encoding: .utf8)
        return (root, home, volumes, library, game)
    }

    func testFindsCompleteCopyListedInSteamLibraryFoldersIncludingSpaces() throws {
        let f = try fixture()
        defer { try? fm.removeItem(at: f.root) }
        let found = SteamGameRecovery.findInstalledCopies(home: f.home, volumes: f.volumes)
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found.first?.gameDirectory.hasSuffix("/Volumes/Funky SSD/Forza Library/steamapps/common/FH6 Install") == true,
                      found.first?.gameDirectory ?? "no game found")
        XCTAssertEqual(found.first?.build, "12345")
    }

    func testDoesNotTreatAnUpdatingOrIncompleteCopyAsInstalled() throws {
        let f = try fixture()
        defer { try? fm.removeItem(at: f.root) }
        let manifest = f.library.appendingPathComponent("steamapps/appmanifest_\(steamAppID).acf")
        let text = try String(contentsOf: manifest, encoding: .utf8)
        try text.replacingOccurrences(of: "\"4\"", with: "\"1026\"")
            .write(to: manifest, atomically: true, encoding: .utf8)
        XCTAssertTrue(SteamGameRecovery.findInstalledCopies(home: f.home, volumes: f.volumes).isEmpty)
    }

    func testFindsUnlistedSteamLibrariesAndOffersEveryCompleteCopy() throws {
        let f = try fixture()
        defer { try? fm.removeItem(at: f.root) }
        try fm.removeItem(at: f.home.appendingPathComponent("Library/Application Support/Steam/steamapps/libraryfolders.vdf"))
        let secondLibrary = f.volumes.appendingPathComponent("Funky SSD/Archive/Custom Library", isDirectory: true)
        let secondGame = secondLibrary.appendingPathComponent("steamapps/common/Forza 6", isDirectory: true)
        try fm.createDirectory(at: secondGame, withIntermediateDirectories: true)
        try Data("MZ".utf8).write(to: secondGame.appendingPathComponent("forzahorizon6.exe"))
        try Data("Steam API".utf8).write(to: secondGame.appendingPathComponent("steam_api64.dll"))
        let manifest = "\"AppState\"\n{\n\t\"appid\"\t\t\"\(steamAppID)\"\n\t\"StateFlags\"\t\t\"4\"\n\t\"installdir\"\t\t\"Forza 6\"\n}\n"
        try manifest.write(to: secondLibrary.appendingPathComponent("steamapps/appmanifest_\(steamAppID).acf"),
                           atomically: true, encoding: .utf8)
        let found = SteamGameRecovery.findInstalledCopies(home: f.home, volumes: f.volumes)
        XCTAssertEqual(found.count, 2)
    }

    func testAdoptsWithoutCopyingTheGameOffTheExternalDrive() throws {
        let f = try fixture()
        defer { try? fm.removeItem(at: f.root) }
        let candidate = try XCTUnwrap(SteamGameRecovery.findInstalledCopies(home: f.home, volumes: f.volumes).first)
        let steam = f.root.appendingPathComponent("ManagedPrefix/drive_c/Program Files (x86)/Steam", isDirectory: true)
        try SteamGameRecovery.adopt(candidate, steamDirectory: steam)
        let installedLink = steam.appendingPathComponent("steamapps/common/FH6 Install")
        XCTAssertTrue(try fm.destinationOfSymbolicLink(atPath: installedLink.path)
            .hasSuffix("/Volumes/Funky SSD/Forza Library/steamapps/common/FH6 Install"))
        XCTAssertTrue(fm.fileExists(atPath: steam.appendingPathComponent("steamapps/appmanifest_\(steamAppID).acf").path))
        XCTAssertTrue(fm.fileExists(atPath: installedLink.appendingPathComponent("forzahorizon6.exe").path))
    }

    func testRepairsAStaleManagedManifestAndKeepsItsPartialFilesAside() throws {
        let f = try fixture()
        defer { try? fm.removeItem(at: f.root) }
        let candidate = try XCTUnwrap(SteamGameRecovery.findInstalledCopies(home: f.home, volumes: f.volumes).first)
        let steam = f.root.appendingPathComponent("ManagedPrefix/drive_c/Program Files (x86)/Steam", isDirectory: true)
        let common = steam.appendingPathComponent("steamapps/common", isDirectory: true)
        let partial = common.appendingPathComponent("FH6 Install", isDirectory: true)
        try fm.createDirectory(at: partial, withIntermediateDirectories: true)
        try Data("unfinished download".utf8).write(to: partial.appendingPathComponent("partial.bin"))
        let oldManifest = "\"AppState\"\n{\n\t\"appid\"\t\t\"\(steamAppID)\"\n\t\"StateFlags\"\t\t\"4\"\n\t\"installdir\"\t\t\"FH6 Install\"\n}\n"
        let manifestURL = steam.appendingPathComponent("steamapps/appmanifest_\(steamAppID).acf")
        try fm.createDirectory(at: manifestURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try oldManifest.write(to: manifestURL, atomically: true, encoding: .utf8)

        try SteamGameRecovery.adopt(candidate, steamDirectory: steam)
        XCTAssertTrue(fm.fileExists(atPath: partial.appendingPathComponent("forzahorizon6.exe").path))
        let backups = steam.appendingPathComponent("metalhorizon-recovery-backups", isDirectory: true)
        let backup = try XCTUnwrap(fm.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil).first)
        XCTAssertTrue(fm.fileExists(atPath: backup.appendingPathComponent("incomplete-game/partial.bin").path))
    }

    func testNeverReplacesAManagedSteamDownloadInProgress() throws {
        let f = try fixture()
        defer { try? fm.removeItem(at: f.root) }
        let candidate = try XCTUnwrap(SteamGameRecovery.findInstalledCopies(home: f.home, volumes: f.volumes).first)
        let steam = f.root.appendingPathComponent("ManagedPrefix/drive_c/Program Files (x86)/Steam", isDirectory: true)
        let apps = steam.appendingPathComponent("steamapps", isDirectory: true)
        try fm.createDirectory(at: apps, withIntermediateDirectories: true)
        let busyManifest = "\"AppState\"\n{\n\t\"appid\"\t\t\"\(steamAppID)\"\n\t\"StateFlags\"\t\t\"1026\"\n\t\"installdir\"\t\t\"FH6 Install\"\n}\n"
        let manifestURL = apps.appendingPathComponent("appmanifest_\(steamAppID).acf")
        try busyManifest.write(to: manifestURL, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try SteamGameRecovery.adopt(candidate, steamDirectory: steam))
        XCTAssertEqual(try String(contentsOf: manifestURL, encoding: .utf8), busyManifest)
        XCTAssertFalse(fm.fileExists(atPath: apps.appendingPathComponent("common/FH6 Install").path))
    }

    func testFindsXboxCopyOnExternalVolumeOnlyWhenItsPackageIsPresent() throws {
        let f = try fixture()
        defer { try? fm.removeItem(at: f.root) }
        let xbox = f.volumes.appendingPathComponent("Funky SSD/Other Games/FH6 Xbox", isDirectory: true)
        try fm.createDirectory(at: xbox, withIntermediateDirectories: true)
        try Data("MZ".utf8).write(to: xbox.appendingPathComponent("forzahorizon6.exe"))
        try Data("package".utf8).write(to: xbox.appendingPathComponent(".xodus-streaming.msixvc"))
        XCTAssertTrue(Setup(edition: .xbox, gameDirectory: xbox.path).xboxGameCheck.ok,
                      Setup(edition: .xbox, gameDirectory: xbox.path).xboxGameCheck.text)
        let incomplete = f.volumes.appendingPathComponent("Funky SSD/Other Games/Incomplete Xbox", isDirectory: true)
        try fm.createDirectory(at: incomplete, withIntermediateDirectories: true)
        try Data("MZ".utf8).write(to: incomplete.appendingPathComponent("forzahorizon6.exe"))
        let found = SteamGameRecovery.findXboxCopies(home: f.home, volumes: f.volumes)
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found[0].hasSuffix("/Funky SSD/Other Games/FH6 Xbox"), found[0])
    }
}
