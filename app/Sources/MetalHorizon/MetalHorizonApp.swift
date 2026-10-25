import AppKit
import SwiftUI

private let crossoverRoot = "/Applications/CrossOver.app/Contents/SharedSupport/CrossOver"
private let storeProductID = "9nr1r1xwlcnb"   // Forza Horizon 6, Xbox / Microsoft Store edition
private let accent = Color(red: 0.36, green: 0.93, blue: 0.62)

private func keychainEntryExists(account: String) -> Bool {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    task.arguments = ["find-generic-password", "-s", "Xodus Service", "-a", account]
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    do {
        try task.run()
        task.waitUntilExit()
        return task.terminationStatus == 0
    } catch {
        return false
    }
}

private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

@main
struct MetalHorizonApp: App {
    init() {
        // MH_SNAPSHOT=<file.png>: draw the window into an image and quit (checking the layout needs no screen access).
        guard let path = ProcessInfo.processInfo.environment["MH_SNAPSHOT"] else { return }
        let model = LauncherModel()   // created now, so the Keychain check is done when the image is drawn
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            let renderer = ImageRenderer(content: LauncherView(model: model).frame(width: 760, height: 760))
            renderer.scale = 2
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: path))
            }
            exit(0)
        }
    }

    var body: some Scene {
        WindowGroup {
            LauncherView()
                .frame(minWidth: 760, minHeight: 760)
        }
        .windowStyle(.hiddenTitleBar)
    }
}

enum Activity { case idle, signIn, download, game }

/// One row of the setup card: what was chosen and whether it is usable.
struct Check {
    var ok: Bool
    var text: String
}

@MainActor
final class LauncherModel: ObservableObject {
    @Published var gameDirectory = "" {
        didSet { UserDefaults.standard.set(gameDirectory, forKey: "metalhorizon.gameDirectory") }
    }
    @Published var engineDirectory = "" {
        didSet { UserDefaults.standard.set(engineDirectory, forKey: "metalhorizon.engineDirectory") }
    }
    @Published var d3dmetalDirectory = "" {
        didSet { UserDefaults.standard.set(d3dmetalDirectory, forKey: "metalhorizon.d3dmetalDirectory") }
    }
    @Published var metalHUD = true {
        didSet { UserDefaults.standard.set(metalHUD, forKey: "metalhorizon.metalHUD") }
    }
    @Published var activity = Activity.idle
    @Published var status = "Ready"
    @Published var output = ""
    @Published var accountSaved = false

    private var process: Process?
    private var runLogFile: URL?
    private var runLogHandle: FileHandle?
    private var runOutputTimer: Timer?
    private var loginApplication: NSRunningApplication?
    private var loginObserver: NSObjectProtocol?
    private var loginStatusTimer: Timer?
    private var loginStatusFile: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("metalhorizon-xodus-login-\(ProcessInfo.processInfo.processIdentifier).status")
    }
    private var logDirectory: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/MetalHorizon")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() {
        let defaults = UserDefaults.standard
        // Settings of the Blackwell Launcher prototype, picked up once.
        let previous = UserDefaults(suiteName: "com.blackwell.launcher")
        gameDirectory = defaults.string(forKey: "metalhorizon.gameDirectory")
            ?? previous?.string(forKey: "blackwell.installDirectory") ?? ""
        if let engine = defaults.string(forKey: "metalhorizon.engineDirectory") {
            engineDirectory = engine
        } else if let wine = previous?.string(forKey: "blackwell.winePath") {
            engineDirectory = URL(fileURLWithPath: wine).deletingLastPathComponent().deletingLastPathComponent().path
        }
        d3dmetalDirectory = defaults.string(forKey: "metalhorizon.d3dmetalDirectory") ?? ""
        metalHUD = defaults.object(forKey: "metalhorizon.metalHUD") as? Bool ?? true
        loginObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == "org.xodus-gaming.xodus-cli" else { return }
            Task { @MainActor in
                guard let self, self.loginApplication?.processIdentifier == app.processIdentifier else { return }
                self.loginApplication = nil
                self.activity = .idle
                self.readLoginStatus()
                self.loginStatusTimer?.invalidate()
                self.loginStatusTimer = nil
                if self.status != "Xbox account connected"
                    && self.status != "Microsoft sign-in returned a response Xbox could not accept"
                    && self.status != "Xbox token exchange failed; the sign-in window has stopped"
                    && self.status != "Microsoft sign-in was cancelled" {
                    self.status = "Sign-in window closed before Xbox accepted the account"
                }
                self.refreshSavedAccountStatus()
            }
        }
        refreshSavedAccountStatus()
    }

    // MARK: - What is set up

    var gameCheck: Check {
        guard !gameDirectory.isEmpty else { return Check(ok: false, text: "Choose a folder with a short path, such as ~/FH6") }
        let resolved = URL(fileURLWithPath: gameDirectory).resolvingSymlinksInPath().path
        if resolved != gameDirectory { return Check(ok: false, text: "This folder is a link; choose the real folder (\(resolved))") }
        if exists(gameDirectory + "/forzahorizon6.exe") { return Check(ok: true, text: gameDirectory) }
        return Check(ok: false, text: gameDirectory + " · not downloaded yet")
    }

    var engineCheck: Check {
        guard !engineDirectory.isEmpty else { return Check(ok: false, text: "Choose the MetalHorizon Wine engine folder") }
        guard exists(engineDirectory + "/bin/wine") else { return Check(ok: false, text: engineDirectory + " · no bin/wine here") }
        if !exists(engineDirectory + "/renderers/d3dmetal-tsshim-hb/wine/x86_64-windows/d3d12.dll") {
            return Check(ok: true, text: engineDirectory + " · no DirectX 12 shim: the game will report FH205/FH206")
        }
        return Check(ok: true, text: engineDirectory)
    }

    var d3dmetalVersion: String {
        let plist = d3dmetalDirectory + "/D3DMetal.framework/Versions/A/Resources/Info.plist"
        return (NSDictionary(contentsOfFile: plist)?["CFBundleShortVersionString"] as? String) ?? ""
    }

    var d3dmetalCheck: Check {
        guard !d3dmetalDirectory.isEmpty else { return Check(ok: false, text: "Choose Apple's Game Porting Toolkit 4") }
        guard exists(d3dmetalDirectory + "/libd3dshared.dylib") else {
            return Check(ok: false, text: d3dmetalDirectory + " · no D3DMetal here")
        }
        let version = d3dmetalVersion
        guard version.hasPrefix("4.") else { return Check(ok: false, text: "D3DMetal \(version.isEmpty ? "?" : version): version 4 is needed") }
        return Check(ok: true, text: "D3DMetal \(version) · \(d3dmetalDirectory)")
    }

    var crossoverCheck: Check {
        exists(crossoverRoot + "/lib64/apple_gptk/wine")
            ? Check(ok: true, text: "CrossOver.app found")
            : Check(ok: false, text: "Install CrossOver.app: its d3d12 bridge and libraries are still needed")
    }

    var isBusy: Bool { activity != .idle }
    var canDownload: Bool { !isBusy && !gameDirectory.isEmpty }
    var canPlay: Bool {
        !isBusy && gameCheck.ok && engineCheck.ok && d3dmetalCheck.ok && crossoverCheck.ok
    }

    // MARK: - Folders

    private func pickFolder(title: String, message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true   // D3DMetal may sit inside an app bundle
        return panel.runModal() == .OK ? panel.url : nil
    }

    func chooseGameDirectory() {
        if let url = pickFolder(title: "Folder for Forza Horizon 6",
                                message: "Pick a real folder with a short path, such as ~/FH6, on a drive with about 160 GB free. Not in iCloud Drive.") {
            gameDirectory = url.path
        }
    }

    func chooseEngine() {
        guard let url = pickFolder(title: "MetalHorizon Wine engine",
                                   message: "The engine folder, the one that contains bin/wine (see engine/ in the repository).") else { return }
        var path = url.path
        if path.hasSuffix("/bin") { path = url.deletingLastPathComponent().path }
        engineDirectory = path
    }

    func chooseD3DMetal() {
        guard let url = pickFolder(title: "Apple's Game Porting Toolkit 4",
                                   message: "The mounted toolkit (Evaluation environment for Windows games 4.x), or its redist/lib/external folder.") else { return }
        let candidates = [url.path, url.path + "/redist/lib/external", url.path + "/lib/external", url.path + "/external"]
        d3dmetalDirectory = candidates.first { exists($0 + "/libd3dshared.dylib") } ?? url.path
    }

    // MARK: - Microsoft account

    private func refreshSavedAccountStatus() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let saved = keychainEntryExists(account: "user-DA") && keychainEntryExists(account: "user-tokens")
            Task { @MainActor in
                guard let self else { return }
                self.accountSaved = saved
                if saved, !self.isBusy, self.status == "Ready" { self.status = "Xbox account saved in Keychain" }
            }
        }
    }

    func connectMicrosoft() {
        guard !isBusy else { return }
        guard let loginApp = Bundle.main.resourceURL?.appendingPathComponent("Xodus Login.app") else {
            status = "The sign-in helper is missing from this app"
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["login"]
        try? FileManager.default.removeItem(at: loginStatusFile)
        // xodus-cli reports its sign-in progress in this file (the variable name comes from the prototype).
        configuration.environment = ["BLACKWELL_LOGIN_STATUS_FILE": loginStatusFile.path]
        configuration.activates = true
        activity = .signIn
        status = "Opening Microsoft sign-in…"
        loginStatusTimer?.invalidate()
        loginStatusTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.readLoginStatus() }
        }
        NSWorkspace.shared.openApplication(at: loginApp, configuration: configuration) { [weak self] app, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.activity = .idle
                    self.loginStatusTimer?.invalidate()
                    self.loginStatusTimer = nil
                    self.status = "Could not open Microsoft sign-in: \(error.localizedDescription)"
                    return
                }
                self.loginApplication = app
                self.status = "Microsoft sign-in is open"
            }
        }
    }

    private func readLoginStatus() {
        guard let rawStatus = try? String(contentsOf: loginStatusFile, encoding: .utf8) else { return }
        switch rawStatus.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "starting": status = "Preparing Xbox sign-in…"
        case "waiting_for_microsoft": status = "Enter your Microsoft account in the sign-in window"
        case "received_response": status = "Microsoft responded; checking Xbox account…"
        case "exchange_pending": status = "Exchanging Microsoft response for Xbox access…"
        case "exchange_failed": status = "Xbox token exchange failed; the sign-in window has stopped"
        case "approval_required": status = "Microsoft requires an additional approval step"
        case "account_accepted": status = "Xbox accepted the account; saving sign-in…"
        case "complete": status = "Xbox account connected"
        case "exchange_rejected": status = "Microsoft sign-in returned a response Xbox could not accept"
        case "cancelled": status = "Microsoft sign-in was cancelled"
        default: break
        }
    }

    // MARK: - Download and Play

    func download() {
        guard canDownload, let cli = Bundle.main.resourceURL?.appendingPathComponent("xodus-cli") else { return }
        // xodus checks the licence on the signed-in account: only an owned game downloads.
        run(executable: cli, arguments: ["streaming", storeProductID, gameDirectory], environment: ["RUST_BACKTRACE": "1"],
            activity: .download, statusText: "Downloading Forza Horizon 6 from Xbox servers…", logName: "download") { code in
            code == 0 ? "Download finished" : "Download stopped (error \(code)) · see the activity log"
        }
    }

    func play() {
        guard canPlay, let resources = Bundle.main.resourceURL else { return }
        let environment = [
            "MH_ENGINE": engineDirectory,
            "MH_D3DMETAL": d3dmetalDirectory,
            "MH_GAME": gameDirectory,
            "MH_XODUS_CLI": resources.appendingPathComponent("xodus-cli").path,
            "MH_XODUS_SERVICE": resources.appendingPathComponent("xodus-service").path,
            "MH_HUD": metalHUD ? "1" : "0",
            "MH_LOGS": logDirectory.path
        ]
        run(executable: URL(fileURLWithPath: "/bin/bash"),
            arguments: [resources.appendingPathComponent("metalhorizon-play.sh").path], environment: environment,
            activity: .game, statusText: "Playing · quit from the game's menu, the cloud save uploads as it closes",
            logName: "play") { code in
            code == 0 ? "Game closed" : "The game stopped (error \(code)) · see the activity log"
        }
    }

    /// Stops a download or the sign-in; for the game, ends every Wine process of its prefix.
    func stop() {
        if activity == .game {
            let prefix = exists(gameDirectory + "/.blackwell-wine") ? gameDirectory + "/.blackwell-wine" : gameDirectory + "/.metalhorizon-wine"
            let kill = Process()
            kill.executableURL = URL(fileURLWithPath: engineDirectory + "/bin/wineserver")
            kill.arguments = ["-k"]
            kill.environment = ProcessInfo.processInfo.environment.merging([
                "WINEPREFIX": prefix,
                "CX_ROOT": engineDirectory,
                "DYLD_LIBRARY_PATH": engineDirectory + "/lib:" + crossoverRoot + "/lib64"
            ]) { _, new in new }
            try? kill.run()
            status = "Force-quitting the game…"
            return
        }
        process?.terminate()
        loginApplication?.terminate()
        loginApplication = nil
        if activity == .signIn { activity = .idle }
        status = "Stopped"
    }

    private func run(executable: URL, arguments: [String], environment: [String: String], activity newActivity: Activity,
                     statusText: String, logName: String, finished: @escaping (Int32) -> String) {
        guard !isBusy else { return }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let logFile = logDirectory.appendingPathComponent("\(logName)-\(stamp).log")
        guard FileManager.default.createFile(atPath: logFile.path, contents: nil),
              let logHandle = try? FileHandle(forWritingTo: logFile) else {
            status = "Could not create the log in \(logDirectory.path)"
            return
        }
        let task = Process()
        task.executableURL = executable
        task.arguments = arguments
        task.standardOutput = logHandle
        task.standardError = logHandle
        task.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        process = task
        runLogFile = logFile
        runLogHandle = logHandle
        activity = newActivity
        status = statusText
        output = ""
        runOutputTimer?.invalidate()
        runOutputTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshRunOutput() }
        }
        task.terminationHandler = { [weak self] done in
            DispatchQueue.main.async {
                guard let self else { return }
                self.runOutputTimer?.invalidate()
                self.runOutputTimer = nil
                try? self.runLogHandle?.close()
                self.runLogHandle = nil
                self.refreshRunOutput()
                self.activity = .idle
                self.process = nil
                self.status = finished(done.terminationStatus)
            }
        }
        do {
            try task.run()
        } catch {
            runOutputTimer?.invalidate()
            runOutputTimer = nil
            try? runLogHandle?.close()
            runLogHandle = nil
            process = nil
            activity = .idle
            status = "Could not start: \(error.localizedDescription)"
        }
    }

    private func refreshRunOutput() {
        guard let runLogFile, let contents = try? String(contentsOf: runLogFile, encoding: .utf8) else { return }
        let tail = String(contents.suffix(20_000))   // a download writes a lot of progress lines
        if output != tail { output = tail }
    }

    func revealLogs() { NSWorkspace.shared.open(logDirectory) }
}

struct LauncherView: View {
    @StateObject private var model: LauncherModel
    private let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"

    @MainActor init(model: LauncherModel? = nil) {
        _model = StateObject(wrappedValue: model ?? LauncherModel())
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.035, green: 0.055, blue: 0.085), Color(red: 0.08, green: 0.12, blue: 0.18)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 20) {
                header
                accountCard
                setupCard
                actionRow
                outputPanel
                footer
            }
            .padding(30)
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            Image(systemName: "steeringwheel")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(accent)
                .frame(width: 62, height: 62)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
            VStack(alignment: .leading, spacing: 4) {
                Text("METALHORIZON · XBOX EDITION")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .tracking(3)
                    .foregroundStyle(.white.opacity(0.56))
                Text("Forza Horizon 6")
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            Spacer()
            Label(model.status, systemImage: model.isBusy ? "hourglass" : "circle.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(model.isBusy ? .yellow : accent)
                .lineLimit(2)
                .frame(maxWidth: 300, alignment: .trailing)
        }
    }

    private var accountCard: some View {
        HStack(spacing: 16) {
            Image(systemName: model.accountSaved ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
                .font(.system(size: 26))
                .foregroundStyle(model.accountSaved ? accent : .white.opacity(0.6))
            VStack(alignment: .leading, spacing: 5) {
                Text(model.accountSaved ? "Xbox account connected" : "Xbox account")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("Sign in on Microsoft's own page. The Xbox session is kept in the macOS Keychain; MetalHorizon never sees your password.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button(model.accountSaved ? "Sign in again" : "Sign in with Microsoft") { model.connectMicrosoft() }
                .buttonStyle(AccentButtonStyle())
                .disabled(model.isBusy)
        }
        .padding(20)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 18))
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Setup")
                .font(.headline)
                .foregroundStyle(.white)
            pathRow(icon: "externaldrive", title: "Game folder", check: model.gameCheck,
                    actionTitle: "Choose", action: model.chooseGameDirectory)
            Divider().overlay(.white.opacity(0.1))
            pathRow(icon: "gearshape.2", title: "Wine engine", check: model.engineCheck,
                    actionTitle: "Choose", action: model.chooseEngine)
            Divider().overlay(.white.opacity(0.1))
            pathRow(icon: "cpu", title: "D3DMetal 4 (Apple)", check: model.d3dmetalCheck,
                    actionTitle: "Choose", action: model.chooseD3DMetal)
            Divider().overlay(.white.opacity(0.1))
            pathRow(icon: "shippingbox", title: "CrossOver", check: model.crossoverCheck, actionTitle: nil, action: {})
            Toggle("Metal performance HUD", isOn: $model.metalHUD)
                .toggleStyle(.switch)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
            Text("Prototype: the engine is the one built from engine/ in the repository; a downloadable engine comes next. D3DMetal is Apple's and is never shipped with MetalHorizon.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 18))
    }

    private func pathRow(icon: String, title: String, check: Check, actionTitle: String?, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.white)
                    Image(systemName: check.ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(check.ok ? accent : .orange)
                }
                Text(check.text).font(.caption).foregroundStyle(.white.opacity(0.52)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(SubtleButtonStyle())
                    .disabled(model.isBusy)
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 12) {
            Button { model.download() } label: {
                Label("Download from Xbox", systemImage: "arrow.down.circle.fill")
            }
            .buttonStyle(AccentButtonStyle())
            .disabled(!model.canDownload)

            Button { model.play() } label: {
                Label("Play", systemImage: "play.fill")
            }
            .buttonStyle(AccentButtonStyle())
            .disabled(!model.canPlay)

            if model.isBusy {
                Button(model.activity == .game ? "Force quit" : "Stop", systemImage: "stop.fill") { model.stop() }
                    .buttonStyle(SubtleButtonStyle())
                    .help(model.activity == .game ? "Quit from the game's menu when you can: force-quitting skips the cloud save upload." : "")
            }
            Spacer()
        }
    }

    private var outputPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Activity")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.82))
                Spacer()
                Button("Open logs") { model.revealLogs() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.52))
            }
            ScrollView {
                Text(model.output.isEmpty ? "Sign in, choose the game folder and download the game. Then choose the engine and D3DMetal 4, and press Play." : model.output)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.68))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(16)
        .background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 14))
    }

    private var footer: some View {
        HStack {
            Text("MetalHorizon \(version) · prototype · Apple silicon · not affiliated with Microsoft or Apple")
            Spacer()
            Text("No passwords stored")
        }
        .font(.caption2)
        .foregroundStyle(.white.opacity(0.38))
    }
}

struct AccentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .foregroundStyle(isEnabled ? Color(red: 0.035, green: 0.055, blue: 0.085) : .white.opacity(0.48))
            .background(isEnabled ? accent.opacity(configuration.isPressed ? 0.75 : 1) : .white.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
    }
}

struct SubtleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .foregroundStyle(.white.opacity(isEnabled ? 0.9 : 0.38))
            .background(.white.opacity(isEnabled ? (configuration.isPressed ? 0.14 : 0.08) : 0.04), in: RoundedRectangle(cornerRadius: 9))
    }
}
