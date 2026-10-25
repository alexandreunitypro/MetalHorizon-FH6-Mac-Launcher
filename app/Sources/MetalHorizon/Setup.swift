import Foundation

// What the app and its MCP server share: the settings and the checks that say whether Play can work.

let appBundleID = "io.github.alexandreunitypro.metalhorizon"
let crossoverRoot = "/Applications/CrossOver.app/Contents/SharedSupport/CrossOver"
let storeProductID = "9nr1r1xwlcnb"   // Forza Horizon 6, Xbox / Microsoft Store edition

enum SettingKey {
    static let gameDirectory = "metalhorizon.gameDirectory"
    static let engineDirectory = "metalhorizon.engineDirectory"
    static let d3dmetalDirectory = "metalhorizon.d3dmetalDirectory"
    static let metalHUD = "metalhorizon.metalHUD"
}

/// The app's settings. Run from a development build (no bundle identifier), the same domain is used by name.
func settingsStore() -> UserDefaults {
    Bundle.main.bundleIdentifier == appBundleID ? .standard : (UserDefaults(suiteName: appBundleID) ?? .standard)
}

func fileExists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

func expandTilde(_ path: String) -> String { (path as NSString).expandingTildeInPath }

let logDirectory: URL = {
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/MetalHorizon")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}()

/// One line of the setup: whether it is usable, what was found, and what to do if it is not.
struct Check {
    var ok: Bool
    var text: String
    var fix: String? = nil
}

struct Setup {
    var gameDirectory = ""
    var engineDirectory = ""
    var d3dmetalDirectory = ""
    var metalHUD = true

    static func load() -> Setup {
        let defaults = settingsStore()
        // Settings of the Blackwell Launcher prototype, picked up once.
        let previous = UserDefaults(suiteName: "com.blackwell.launcher")
        var setup = Setup()
        setup.gameDirectory = defaults.string(forKey: SettingKey.gameDirectory)
            ?? previous?.string(forKey: "blackwell.installDirectory") ?? ""
        if let engine = defaults.string(forKey: SettingKey.engineDirectory) {
            setup.engineDirectory = engine
        } else if let wine = previous?.string(forKey: "blackwell.winePath") {
            setup.engineDirectory = URL(fileURLWithPath: wine).deletingLastPathComponent().deletingLastPathComponent().path
        }
        setup.d3dmetalDirectory = defaults.string(forKey: SettingKey.d3dmetalDirectory) ?? ""
        setup.metalHUD = defaults.object(forKey: SettingKey.metalHUD) as? Bool ?? true
        return setup
    }

    /// The engine folder from whatever was picked: the folder itself, its bin/ or bin/wine.
    static func normalizeEngine(_ path: String) -> String {
        var p = expandTilde(path)
        if p.hasSuffix("/bin/wine") { p = String(p.dropLast(9)) }
        if p.hasSuffix("/bin") { p = String(p.dropLast(4)) }
        return p
    }

    /// The folder that holds libd3dshared.dylib, from the toolkit's root, its redist/ or the folder itself.
    static func normalizeD3DMetal(_ path: String) -> String {
        let p = expandTilde(path)
        let candidates = [p, p + "/redist/lib/external", p + "/lib/external", p + "/external"]
        return candidates.first { fileExists($0 + "/libd3dshared.dylib") } ?? p
    }

    var gameCheck: Check {
        guard !gameDirectory.isEmpty else {
            return Check(ok: false, text: "Choose a folder with a short path, such as ~/FH6",
                         fix: "Pick a real folder with a short path (~/FH6), not in iCloud Drive, then Download from Xbox.")
        }
        let resolved = URL(fileURLWithPath: gameDirectory).resolvingSymlinksInPath().path
        if resolved != gameDirectory {
            return Check(ok: false, text: "This folder is a link; choose the real folder (\(resolved))",
                         fix: "xodus resolves links, so the game folder itself must have the short name: pick \(resolved) or rename it.")
        }
        if fileExists(gameDirectory + "/forzahorizon6.exe") { return Check(ok: true, text: gameDirectory) }
        return Check(ok: false, text: gameDirectory + " · not downloaded yet",
                     fix: "Sign in with Microsoft, then press Download from Xbox (about 160 GB).")
    }

    var engineCheck: Check {
        guard !engineDirectory.isEmpty else {
            return Check(ok: false, text: "Choose the MetalHorizon Wine engine folder",
                         fix: "Pick the folder that contains bin/wine (built with engine/build.sh). find_engines lists candidates.")
        }
        guard fileExists(engineDirectory + "/bin/wine") else {
            return Check(ok: false, text: engineDirectory + " · no bin/wine here", fix: "Pick the engine folder itself, the one with bin/wine.")
        }
        if !fileExists(engineDirectory + "/lib/wine/x86_64-windows/xgameruntime.dll") {
            return Check(ok: false, text: engineDirectory + " · no xgameruntime.dll: not a MetalHorizon engine",
                         fix: "This Wine lacks the Xbox runtime. Use the engine built from engine/ in the repository.")
        }
        if !fileExists(engineDirectory + "/renderers/d3dmetal-tsshim-hb/wine/x86_64-windows/d3d12.dll") {
            return Check(ok: true, text: engineDirectory + " · no DirectX 12 shim: the game will report FH205/FH206",
                         fix: "Build Highball's shim into the engine with tools/mac_setup_tsshim.sh.")
        }
        return Check(ok: true, text: engineDirectory)
    }

    var d3dmetalVersion: String {
        let plist = d3dmetalDirectory + "/D3DMetal.framework/Versions/A/Resources/Info.plist"
        return (NSDictionary(contentsOfFile: plist)?["CFBundleShortVersionString"] as? String) ?? ""
    }

    var d3dmetalCheck: Check {
        let getIt = "Download Apple's Game Porting Toolkit 4 (developer.apple.com, free Apple ID), mount it and pick it. find_d3dmetal lists copies on this Mac."
        guard !d3dmetalDirectory.isEmpty else { return Check(ok: false, text: "Choose Apple's Game Porting Toolkit 4", fix: getIt) }
        guard fileExists(d3dmetalDirectory + "/libd3dshared.dylib") else {
            return Check(ok: false, text: d3dmetalDirectory + " · no D3DMetal here", fix: getIt)
        }
        let version = d3dmetalVersion
        guard version.hasPrefix("4.") else {
            return Check(ok: false, text: "D3DMetal \(version.isEmpty ? "?" : version): version 4 is needed",
                         fix: "D3DMetal 3 stops at shader model 6.6 and FH6 needs more. " + getIt)
        }
        return Check(ok: true, text: "D3DMetal \(version) · \(d3dmetalDirectory)")
    }

    var crossoverCheck: Check {
        fileExists(crossoverRoot + "/lib64/apple_gptk/wine")
            ? Check(ok: true, text: "CrossOver.app found")
            : Check(ok: false, text: "Install CrossOver.app: its d3d12 bridge and libraries are still needed",
                    fix: "Install CrossOver (codeweavers.com; the trial works). MetalHorizon only uses its d3d12 bridge and libraries for now.")
    }

    var readyToPlay: Bool { gameCheck.ok && engineCheck.ok && d3dmetalCheck.ok && crossoverCheck.ok }

    /// The prefix the working setup already has, else MetalHorizon's own (as in metalhorizon-play.sh).
    var prefix: String {
        fileExists(gameDirectory + "/.blackwell-wine") ? gameDirectory + "/.blackwell-wine" : gameDirectory + "/.metalhorizon-wine"
    }
}
