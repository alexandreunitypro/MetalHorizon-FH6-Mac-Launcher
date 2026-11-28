import SwiftUI

// MetalHorizon › Settings (Cmd-,): what the main window keeps out of the way. Nothing here is needed to play.

struct SettingsView: View {
    @ObservedObject var model: LauncherModel

    var body: some View {
        TabView {
            GeneralSettings(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }
            GraphicsSettings(model: model)
                .tabItem { Label("Graphics", systemImage: "display") }
            ControllerSettings(model: model)
                .tabItem { Label("Controllers", systemImage: "gamecontroller") }
            FeedbackSettings(model: model)
                .tabItem { Label("Feedback", systemImage: "star.bubble") }
            AdvancedSettings(model: model)
                .tabItem { Label("Advanced", systemImage: "wrench.and.screwdriver") }
        }
        .frame(width: 560)
        .tint(Theme.accent)
    }
}

/// One line of a check: the light, what was found, and a button when there is something to do.
private struct CheckRow: View {
    let title: String
    let check: Check
    var button: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if let button, let action { Button(tr(button), action: action) }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: check.ok ? (check.fix == nil ? "checkmark.circle.fill" : "exclamationmark.circle.fill") : "xmark.circle.fill")
                    .foregroundStyle(check.ok ? (check.fix == nil ? Color.green : Color.orange) : Color.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr(title))
                    Text(check.text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(check.fix ?? check.text)
                }
            }
        }
    }
}

private struct GeneralSettings: View {
    @ObservedObject var model: LauncherModel

    var body: some View {
        Form {
            Section {
                Picker("Edition", selection: $model.edition) {
                    ForEach(Edition.allCases) { Text(tr($0.title)).tag($0) }
                }
                .disabled(model.isBusy)
                LanguagePicker()
            }
            Section("Game") {
                switch model.edition {
                case .xbox:
                    Picker("You have the game", selection: $model.ownership) {
                        ForEach(XboxOwnership.allCases) { Text(tr($0.title)).tag($0) }
                    }
                    if model.ownership == .gamePass {
                        Text("Game Pass gives a licence at every start: the Mac needs the internet when you press Play, and the plan must include PC games (PC Game Pass or Ultimate).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    CheckRow(title: "Game folder", check: model.setup.gameCheck, button: "Choose…", action: model.chooseGameDirectory)
                case .steam:
                    CheckRow(title: "Steam", check: model.setup.steamClientCheck)
                    CheckRow(title: "Forza Horizon 6", check: model.setup.steamGameCheck)
                    LabeledContent("Steam's space on this Mac") {
                        HStack {
                            if !model.steamPrefix.isEmpty { Button("Use MetalHorizon's", action: model.useDefaultSteamPrefix) }
                            Button("Choose…", action: model.chooseSteamPrefix)
                        }
                    }
                    Text(tr("%@. An existing Highball, CrossOver or Whisky bottle with Steam works too.", Setup.tildePath(model.setup.steamPrefixPath)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .localExe:
                    CheckRow(title: "Forza Horizon 6", check: model.setup.customExeCheck, button: "Choose…", action: model.chooseCustomExe)
                    Text("Point MetalHorizon at the forzahorizon6.exe of a copy you already have. It runs with the same engine as the Xbox edition (native or D3DMetal), with no Microsoft account, no download and no licence service — your copy brings its own. The Wine prefix is created in the game's folder.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section("Components") {
                CheckRow(title: "Blackwell Engine", check: model.setup.engineCheck,
                         button: model.setup.engineCheck.ok ? nil : "Install",
                         action: { Task { await model.installComponents() } })
                CheckRow(title: "Apple D3DMetal", check: model.setup.d3dmetalCheck,
                         button: model.setup.d3dmetalCheck.ok ? nil : "Install…",
                         action: { Task { await model.installComponents() } })
                Text("Both install and update by themselves.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if model.edition == .xbox {
                Section("Xbox account") {
                    LabeledContent(model.accountSaved ? tr("Signed in, kept in the macOS Keychain") : tr("Not signed in")) {
                        Button(model.accountSaved ? tr("Sign In Again…") : tr("Sign In…"), action: model.connectMicrosoft)
                            .disabled(model.isBusy)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(minHeight: 420)
    }
}

private struct GraphicsSettings: View {
    @ObservedObject var model: LauncherModel

    var body: some View {
        Form {
            Section {
                Picker("Engine", selection: $model.engineRoute) {
                    ForEach(EngineRoute.allCases) { Text($0.title).tag($0) }
                }
                .disabled(model.isBusy || model.edition == .steam)
                Text(tr(model.edition == .steam
                     ? "The Steam edition runs on D3DMetal in this version."
                     : "Native Apple silicon: a steady 30 frames a second without the hitch every second (Highball's native route). D3DMetal: up to 50 frames a second with a short hitch about once a second. Automatic picks the native engine on a Mac with macOS 27 and 24 GB or more, and moves to D3DMetal by itself if the native engine stops the game twice in a day."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                LabeledContent("Next Play") {
                    Text(model.routeDecision.route.title).foregroundStyle(.secondary)
                }
                .help(model.routeDecision.reason)
                if RouteHealth.load().isBenched(.native) {
                    LabeledContent(RouteHealth.load().native.benchReason ?? tr("The Autopilot keeps the native engine aside.")) {
                        Button("Use It Again") { model.clearNativeBench() }
                    }
                }
            }
            Section {
                Toggle("Metal Performance HUD", isOn: $model.metalHUD)
                Toggle("MetalFX upscaling", isOn: $model.metalFX)
                Text("Turns DLSS on in the game's own settings, drawn by Apple's MetalFX.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Frame cap", selection: $model.maxFPS) {
                    Text(model.routeDecision.route.noFrameCapTitle).tag(0)
                    ForEach([30, 40, 45, 60], id: \.self) { Text("\($0) fps").tag($0) }
                }
            }
            FrameGenerationSection()
        }
        .formStyle(.grouped)
        .frame(minHeight: 260)
    }
}

private struct ControllerSettings: View {
    @ObservedObject var model: LauncherModel
    @StateObject private var monitor = ControllerMonitor()

    var body: some View {
        Form {
            Section {
                Picker("In the game", selection: $model.controllerMode) {
                    ForEach(ControllerMode.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("Connected") {
                if monitor.controllers.isEmpty {
                    Text("None. Xbox, PlayStation, Switch Pro, 8BitDo and most USB or Bluetooth pads work: plug one in, or pair it in System Settings › Bluetooth.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(monitor.controllers) { pad in
                    LabeledContent {
                        Text(pad.route).foregroundStyle(.secondary)
                    } label: {
                        Label(pad.name, systemImage: pad.kind == "Racing wheel" ? "steeringwheel" : "gamecontroller")
                    }
                }
            }
            Section {
                LabeledContent("Wine's controller panel") {
                    Button("Test…") { model.runTool("joycpl") }
                        .disabled(model.isBusy && model.edition == .xbox)
                }
            }
        }
        .formStyle(.grouped)
        .frame(minHeight: 340)
    }
}

private struct AdvancedSettings: View {
    @ObservedObject var model: LauncherModel
    @AppStorage(UpdateKey.automatic, store: settingsStore()) private var automaticUpdates = true
    @AppStorage(UpdateKey.preReleases, store: settingsStore()) private var preReleases = false

    var body: some View {
        Form {
            Section {
                Toggle("Beta engine (alpha)", isOn: Binding(get: { model.engineChannel == .beta },
                                                           set: { model.chooseEngineChannel($0 ? .beta : .stable) }))
                Text("Blackwell Engine Beta, beside the public one: the Blackwell Pacer against the freezes every ten seconds or so under Rosetta (it tunes itself to this Mac), and five of Highball's engine fixes. It plays on D3DMetal. Unfinished: turn it off and MetalHorizon removes it and plays the public engine again.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Engine channel") }
            Section {
                Toggle("Update automatically", isOn: $automaticUpdates)
                Toggle("Pre-release versions", isOn: $preReleases)
            } header: { Text("Updates") }
            Section {
                Toggle("Relaunch the game by itself after a failed start", isOn: $model.autoRetry)
                Toggle("Plain synchronization (instead of msync)", isOn: $model.plainSync)
                Picker("Crash reports", selection: $model.crashReportMode) {
                    ForEach(CrashReportMode.allCases) { Text($0.title).tag($0) }
                }
            }
            Section {
                LabeledContent("Wine prefix") { Button("Show in Finder", action: model.revealPrefix) }
                LabeledContent("Wine configuration") { Button("Open…") { model.runTool("winecfg") } }
                LabeledContent("Logs") { Button("Show in Finder", action: model.revealLogs) }
                LabeledContent("Diagnostics for an issue") { Button("Export…", action: model.exportDiagnostics) }
            }
        }
        .formStyle(.grouped)
        .frame(minHeight: 320)
    }
}
