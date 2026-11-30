import Foundation

/// A complete Steam copy found outside MetalHorizon's managed Wine prefix. The scanner is only run as a recovery
/// action, never during a normal launch or at app startup.
struct SteamInstallCandidate: Hashable, Identifiable, Sendable {
    let gameDirectory: String
    let libraryDirectory: String
    let installDirectory: String
    let build: String?
    let manifestPath: String

    var id: String { gameDirectory }

    static func == (lhs: SteamInstallCandidate, rhs: SteamInstallCandidate) -> Bool {
        lhs.gameDirectory == rhs.gameDirectory
    }

    func hash(into hasher: inout Hasher) { hasher.combine(gameDirectory) }
}

enum SteamGameRecovery {
    private static let manifestName = "appmanifest_\(steamAppID).acf"
    private static let busyFlags = 2 | 1024 | 1_048_576
    private static let skippedDirectoryNames: Set<String> = [
        ".Spotlight-V100", ".fseventsd", ".Trashes", ".TemporaryItems", ".DocumentRevisions-V100",
        "Backups.backupdb", "node_modules", "DerivedData", "Caches", ".git", ".Trash", "System Volume Information"
    ]

    /// First reads Steam's own library list, then checks the user's files and every mounted volume for other Steam
    /// libraries. Called only in the recovery state or after the matching launch failure.
    static func findInstalledCopies(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                    volumes: URL = URL(fileURLWithPath: "/Volumes")) -> [SteamInstallCandidate] {
        let fm = FileManager.default
        let roots = mountedRoots(home: home, volumes: volumes, fm: fm)
        var libraries = Set<String>()
        for root in knownSteamRoots(home: home, volumes: volumes, fm: fm) {
            libraries.insert(root.standardizedFileURL.path)
            let vdf = root.appendingPathComponent("steamapps/libraryfolders.vdf")
            guard let text = try? String(contentsOf: vdf, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") {
                let pair = SteamFiles.quotedValues(String(line))
                guard pair.count >= 2, pair[0] == "path", pair[1].hasPrefix("/") else { continue }
                libraries.insert(URL(fileURLWithPath: pair[1].replacingOccurrences(of: "\\\\", with: "\\"))
                    .standardizedFileURL.path)
            }
        }

        var found = candidates(inLibraries: libraries, fm: fm)
        // The host Steam app may use an unusual location, or a library may not be listed in its default VDF. Walk
        // the user's files and mounted volumes to find additional manifests, but never walk macOS's system volume.
        // The caller runs this off the main thread and the enumerator can be cancelled.
        for root in roots {
            guard !Task.isCancelled,
                  let enumerator = fm.enumerator(at: root,
                                                 includingPropertiesForKeys: [.isDirectoryKey],
                                                 options: [.skipsPackageDescendants]) else { continue }
            while !Task.isCancelled, let url = enumerator.nextObject() as? URL {
                if url.lastPathComponent == manifestName {
                    found.formUnion(candidates(inLibraries: [url.deletingLastPathComponent().deletingLastPathComponent().path], fm: fm))
                } else if Self.skippedDirectoryNames.contains(url.lastPathComponent) {
                    enumerator.skipDescendants()
                }
            }
        }
        return found.sorted { $0.gameDirectory.localizedStandardCompare($1.gameDirectory) == .orderedAscending }
    }

    /// Registers the already-downloaded files with the managed Steam client. Only a small manifest is copied; the
    /// game stays on the player's SSD and is reached through a symlink. A stale, incomplete managed record is saved
    /// aside before it is replaced; active downloads and complete managed installs are never touched.
    static func adopt(_ candidate: SteamInstallCandidate, steamDirectory: URL,
                      fileManager fm: FileManager = .default) throws {
        guard let manifest = validManifest(at: URL(fileURLWithPath: candidate.manifestPath), fm: fm),
              let currentInstallDirectory = manifest.values["installdir"],
              currentInstallDirectory == candidate.installDirectory,
              isCompleteGame(at: candidate.gameDirectory, fm: fm) else {
            throw RecoveryError.copyChanged
        }
        let apps = steamDirectory.appendingPathComponent("steamapps", isDirectory: true)
        let common = apps.appendingPathComponent("common", isDirectory: true)
        let destination = common.appendingPathComponent(candidate.installDirectory, isDirectory: true)
        let manifestDestination = apps.appendingPathComponent(manifestName)
        try fm.createDirectory(at: common, withIntermediateDirectories: true)
        var oldItems: [(URL, URL)] = []
        let backup = steamDirectory.appendingPathComponent("metalhorizon-recovery-backups/\(UUID().uuidString)", isDirectory: true)
        if fm.fileExists(atPath: manifestDestination.path) {
            guard let oldManifest = validManifest(at: manifestDestination, fm: fm) else { throw RecoveryError.managedInstallExists }
            let oldFlags = oldManifest.values["StateFlags"].flatMap(Int.init) ?? 0
            guard oldFlags & busyFlags == 0 else { throw RecoveryError.downloadInProgress }
            let oldInstall = oldManifest.values["installdir"] ?? ""
            guard !oldInstall.contains("/"), oldInstall != ".", oldInstall != ".." else { throw RecoveryError.managedInstallExists }
            let oldGame = common.appendingPathComponent(oldInstall, isDirectory: true)
            guard !isCompleteGame(at: oldGame.path, fm: fm) else { throw RecoveryError.managedInstallExists }
            try fm.createDirectory(at: backup, withIntermediateDirectories: true)
            let hasOldGame = fm.fileExists(atPath: oldGame.path)
                || (try? fm.destinationOfSymbolicLink(atPath: oldGame.path)) != nil
            if hasOldGame {
                let savedGame = backup.appendingPathComponent("incomplete-game", isDirectory: true)
                try fm.moveItem(at: oldGame, to: savedGame)
                oldItems.append((savedGame, oldGame))
            }
            let savedManifest = backup.appendingPathComponent(manifestName)
            try fm.moveItem(at: manifestDestination, to: savedManifest)
            oldItems.append((savedManifest, manifestDestination))
        }
        var createdLink = false
        if fm.fileExists(atPath: destination.path) {
            let resolvedDestination = destination.resolvingSymlinksInPath().standardizedFileURL.path
            let resolvedSource = URL(fileURLWithPath: candidate.gameDirectory).resolvingSymlinksInPath().standardizedFileURL.path
            guard resolvedDestination == resolvedSource else {
                restore(oldItems, fileManager: fm)
                throw RecoveryError.destinationExists
            }
        } else {
            do {
                try fm.createSymbolicLink(at: destination,
                                          withDestinationURL: URL(fileURLWithPath: candidate.gameDirectory))
                createdLink = true
            } catch {
                restore(oldItems, fileManager: fm)
                throw error
            }
        }
        let staging = apps.appendingPathComponent(".\(manifestName).metalhorizon-import")
        do {
            try manifest.text.write(to: staging, atomically: true, encoding: .utf8)
            try fm.moveItem(at: staging, to: manifestDestination)
        } catch {
            try? fm.removeItem(at: staging)
            if createdLink { try? fm.removeItem(at: destination) }
            restore(oldItems, fileManager: fm)
            throw error
        }
    }

    static func findXboxCopies(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                               volumes: URL = URL(fileURLWithPath: "/Volumes"),
                               fileManager fm: FileManager = .default) -> [String] {
        var found = Set<String>()
        if let quick = Setup.detectXboxGame(home: home.path, volumes: volumes.path) { found.insert(quick) }
        for root in mountedRoots(home: home, volumes: volumes, fm: fm) {
            guard !Task.isCancelled,
                  let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                 options: [.skipsPackageDescendants]) else { continue }
            while !Task.isCancelled, let url = enumerator.nextObject() as? URL {
                if url.lastPathComponent.caseInsensitiveCompare("forzahorizon6.exe") == .orderedSame {
                    let folder = url.deletingLastPathComponent().path
                    let check = Setup(edition: .xbox, gameDirectory: folder).xboxGameCheck
                    if check.ok { found.insert(folder) }
                } else if skippedDirectoryNames.contains(url.lastPathComponent) {
                    enumerator.skipDescendants()
                }
            }
        }
        return found.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private struct Manifest {
        let text: String
        let values: [String: String]
    }

    private enum RecoveryError: LocalizedError {
        case copyChanged, managedInstallExists, destinationExists, downloadInProgress
        var errorDescription: String? {
            switch self {
            case .copyChanged: return "The Steam copy changed or is no longer complete. Search again."
            case .managedInstallExists: return "MetalHorizon already has a complete Steam install or an unreadable install record; it was left untouched."
            case .destinationExists: return "The managed Steam folder already contains different files; nothing was replaced."
            case .downloadInProgress: return "Steam is still downloading or updating the managed copy; let it finish before reconnecting another copy."
            }
        }
    }

    private static func restore(_ items: [(URL, URL)], fileManager fm: FileManager) {
        for (saved, original) in items.reversed() where fm.fileExists(atPath: saved.path) {
            try? fm.moveItem(at: saved, to: original)
        }
    }

    private static func mountedRoots(home: URL, volumes: URL, fm: FileManager) -> [URL] {
        var roots = [home.standardizedFileURL]
        // /Volumes contains the mounted volumes directly. Avoid the resource-value directory test here: external and
        // network filesystems sometimes do not answer that metadata query even though their files are readable.
        roots += (try? fm.contentsOfDirectory(at: volumes, includingPropertiesForKeys: nil,
                                              options: [.skipsHiddenFiles])) ?? []
        var seen = Set<String>()
        return roots.filter { seen.insert($0.path).inserted }
    }

    private static func knownSteamRoots(home: URL, volumes: URL, fm: FileManager) -> [URL] {
        var roots = [home.appendingPathComponent("Library/Application Support/Steam"),
                     home.appendingPathComponent("Steam"), home.appendingPathComponent(".steam/steam")]
        let disks = (try? fm.contentsOfDirectory(at: volumes, includingPropertiesForKeys: nil,
                                                 options: [.skipsHiddenFiles])) ?? []
        for disk in disks {
            roots += [disk.appendingPathComponent("SteamLibrary"), disk.appendingPathComponent("Steam"),
                      disk.appendingPathComponent("Games/SteamLibrary")]
            let children = (try? fm.contentsOfDirectory(at: disk, includingPropertiesForKeys: nil,
                                                        options: [.skipsHiddenFiles])) ?? []
            roots += children.filter { $0.lastPathComponent.localizedCaseInsensitiveContains("steam") }
                .flatMap { [$0, $0.appendingPathComponent("SteamLibrary"), $0.appendingPathComponent("steamapps").deletingLastPathComponent()] }
        }
        return Array(Set(roots.map { $0.standardizedFileURL.path })).map { URL(fileURLWithPath: $0) }
    }

    private static func candidates(inLibraries libraries: Set<String>, fm: FileManager) -> Set<SteamInstallCandidate> {
        var result = Set<SteamInstallCandidate>()
        for library in libraries {
            let apps = URL(fileURLWithPath: library).appendingPathComponent("steamapps", isDirectory: true)
        let managedPrefix = URL(fileURLWithPath: defaultSteamPrefix).standardizedFileURL.path
        guard !URL(fileURLWithPath: library).standardizedFileURL.path.hasPrefix(managedPrefix + "/") else { continue }
            let manifest = apps.appendingPathComponent(manifestName)
            guard let parsed = validManifest(at: manifest, fm: fm),
                  let dir = parsed.values["installdir"], !dir.isEmpty,
                  !dir.contains("/"), dir != ".", dir != "..",
                  let flags = parsed.values["StateFlags"].flatMap(Int.init), flags & 4 != 0, flags & busyFlags == 0 else { continue }
            let game = apps.appendingPathComponent("common", isDirectory: true).appendingPathComponent(dir, isDirectory: true)
            guard isCompleteGame(at: game.path, fm: fm) else { continue }
            result.insert(SteamInstallCandidate(gameDirectory: game.resolvingSymlinksInPath().standardizedFileURL.path,
                                                libraryDirectory: URL(fileURLWithPath: library).standardizedFileURL.path,
                                                installDirectory: dir, build: parsed.values["buildid"],
                                                manifestPath: manifest.path))
        }
        return result
    }

    private static func validManifest(at url: URL, fm: FileManager) -> Manifest? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let values = SteamFiles.parseACF(text)
        guard values["appid"] == nil || values["appid"] == steamAppID else { return nil }
        return Manifest(text: text, values: values)
    }

    private static func isCompleteGame(at path: String, fm: FileManager) -> Bool {
        fm.isReadableFile(atPath: path + "/forzahorizon6.exe")
            && fm.isReadableFile(atPath: path + "/steam_api64.dll")
    }
}
