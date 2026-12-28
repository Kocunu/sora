// Copyright 2026 Citra Emulator Project / Azahar Emulator Project
// Licensed under GPLv2 or any later version
// Refer to the misc/licenses/gplv2.txt file included.

import AppKit
import Combine
import SwiftUI

private final class WindowAccessorNSView: NSView {
    var onResolveWindow: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        onResolveWindow?(window)
        DispatchQueue.main.async { [weak self] in
            guard let self, let currentWindow = self.window else { return }
            self.onResolveWindow?(currentWindow)
        }
    }
}

private struct MainWindowAccessor: NSViewRepresentable {
    @ObservedObject var gameSession: GameSessionStore

    func makeNSView(context: Context) -> WindowAccessorNSView {
        let view = WindowAccessorNSView(frame: .zero)
        view.onResolveWindow = { window in
            gameSession.attachMainWindow(window)
        }
        return view
    }

    func updateNSView(_ nsView: WindowAccessorNSView, context: Context) {
        nsView.onResolveWindow = { window in
            gameSession.attachMainWindow(window)
        }
        if let window = nsView.window {
            gameSession.attachMainWindow(window)
        }
    }
}

private struct MainContentView: View {
    @ObservedObject var libraryStore: LibraryStore
    @ObservedObject var gameSession: GameSessionStore
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject private var l10n = LocalizationStore.shared
    let appDelegate: FujiAppDelegate
    @ObservedObject var states: SoraStates
    @Binding var migration: Bool
    @Binding var tools: Bool
    @Binding var commands: Bool
    @ViewState private var pendingAction: (() -> Void)?
    @ViewState private var autoPaused = false

    var body: some View {
        Group {
            if let activeGame = gameSession.activeGame {
                NavigationStack {
                    GameViewportView(
                        game: activeGame,
                        gameSession: gameSession,
                        settingsStore: settingsStore,
                        states: states
                    )
                }
            } else if let pendingGame = gameSession.pendingGame {
                ZStack {
                    Color.black.ignoresSafeArea()
                    ProgressView().controlSize(.large).tint(.white)
                }
                .navigationTitle(pendingGame.title)
            } else {
                LibraryView(
                    libraryStore: libraryStore,
                    gameSession: gameSession,
                    settingsStore: settingsStore
                )
            }
        }
        .overlay(alignment: .top) {
            if !states.notice.isEmpty && !states.showing {
                Text(states.notice).padding(10).background(.regularMaterial, in: Capsule()).padding()
                    .allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $commands, onDismiss: {
            let action = pendingAction
            pendingAction = nil
            gameSession.restoreViewportFocus()
            action?()
        }) {
            SoraCommands(library: libraryStore, session: gameSession, settings: settingsStore,
                         states: states, tools: $tools, pending: $pendingAction)
        }
        .sheet(isPresented: $tools, onDismiss: { gameSession.restoreViewportFocus() }) {
            SoraToolsView(session: gameSession)
        }
        .sheet(isPresented: $migration, onDismiss: { libraryStore.refresh() }) { SoraMigrationView(settings: settingsStore) }
        .sheet(isPresented: $states.showing, onDismiss: { gameSession.restoreViewportFocus() }) {
            SoraStateManager(store: states, session: gameSession)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            if UserDefaults.standard.bool(forKey: "sora.pauseBackground"), gameSession.isPlaying,
               !gameSession.isPaused, !states.working, !tools, gameSession.activeAppletSheet == nil {
                autoPaused = true
                gameSession.togglePause()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if autoPaused && gameSession.isPaused { gameSession.togglePause() }
            autoPaused = false
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("SoraToggleSpeed"))) { _ in gameSession.toggleFastForward() }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("SoraSwap"))) { _ in
            settingsStore.swapScreen.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("SoraStateResult"))) {
            states.finish($0, session: gameSession)
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("SoraQuickSave"))) { _ in
            if !tools && !states.showing { states.quick(load: false, session: gameSession) }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("SoraQuickLoad"))) { _ in
            if !tools && !states.showing { states.quick(load: true, session: gameSession) }
        }
        .task(id: gameSession.activeGame?.path) {
            var elapsed = 0.0
            let clock = ContinuousClock()
            var last = clock.now
            while gameSession.isPlaying && !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                let now = clock.now
                let delta = last.duration(to: now)
                last = now
                let prefs = UserDefaults.standard
                guard prefs.bool(forKey: "sora.autoState") else { elapsed = 0; continue }
                guard delta < .seconds(3), gameSession.supportsStates, !gameSession.isPaused,
                      !states.showing, !states.working, !tools, !commands, NSApp.isActive,
                      gameSession.activeAppletSheet == nil, NSApp.modalWindow == nil else { continue }
                elapsed += Double(delta.components.seconds) + Double(delta.components.attoseconds) / 1e18
                let minutes = prefs.integer(forKey: "sora.autoMinutes")
                if elapsed >= Double([5, 10, 15, 30].contains(minutes) ? minutes : 10) * 60 {
                    elapsed = 0
                    states.request(13, load: false, session: gameSession, automatic: true)
                }
            }
        }
        .background(MainWindowAccessor(gameSession: gameSession))
        .onAppear {
            if SoraLaunch.singleGame && appDelegate.gameSession != nil { return }
            appDelegate.gameSession = gameSession
            guard SoraLaunch.singleGame else { return }
            DispatchQueue.main.async {
                let game = FujiCoreController.shared().metadata(forROMPath: CommandLine.arguments[2])
                gameSession.launchGame(game)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        .onChange(of: gameSession.isPlaying) { _, isPlaying in
            if !isPlaying {
                DispatchQueue.main.async {
                    if SoraLaunch.singleGame && !gameSession.isPlaying && gameSession.pendingGame == nil {
                        NSApp.terminate(nil)
                    }
                }
                autoPaused = false
                tools = false
                states.reset()
                settingsStore.reloadSystemProfile()
            }
        }
        .alert(
            l10n.strings.alertEmulationErrorTitle,
            isPresented: Binding(
                get: { gameSession.lastErrorMessage != nil },
                set: { if !$0 { gameSession.lastErrorMessage = nil } }
            )
        ) {
            Button(l10n.strings.ok, role: .cancel) {
                gameSession.lastErrorMessage = nil
            }
        } message: {
            Text(gameSession.lastErrorMessage ?? "")
        }
    }
}

struct AzaharFujiApp: App {
    @NSApplicationDelegateAdaptor(FujiAppDelegate.self) private var appDelegate
    @StateObject private var localization = LocalizationStore.shared
    @StateObject private var settingsStore = SettingsStore()
    @StateObject private var libraryStore = LibraryStore()
    @StateObject private var gameSession = GameSessionStore()
    @AppStorage("sora.appearance") private var appearance = 0
    @ViewState private var migration = false
    @ViewState private var tools = false
    @ViewState private var commands = false
    @StateObject private var states = SoraStates()
    @AppStorage("sora.saveKey") private var saveKey = "s"
    @AppStorage("sora.loadKey") private var loadKey = "l"
    private var stateDisabled: Bool {
        (gameSession.activeGame?.titleID ?? 0) == 0 || gameSession.isPaused || states.working ||
            gameSession.activeAppletSheet != nil || states.showing || tools || commands
    }

    private var switchDisabled: Bool {
        gameSession.isSwitching || states.working || states.showing || tools || commands ||
            gameSession.activeAppletSheet != nil
    }

    var body: some Scene {
        Window("SORA", id: "sora") {
            MainContentView(
                libraryStore: libraryStore,
                gameSession: gameSession,
                settingsStore: settingsStore,
                appDelegate: appDelegate, states: states, migration: $migration, tools: $tools, commands: $commands
            )
            .preferredColorScheme(SoraDesign.style(appearance))
            .frame(minWidth: 740, minHeight: 500)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(localization.sora("palette")) { commands = true }
                    .keyboardShortcut("k").disabled(migration || tools || states.showing || states.working || gameSession.activeAppletSheet != nil)
                Button(states.de ? "Azahar-Daten importieren …" : "Import Azahar Data…") { migration = true }
                    .disabled(migration || gameSession.isPlaying || gameSession.isSwitching || libraryStore.isScanning)
                Button(localization.strings.menuOpenROM) {
                    libraryStore.promptOpenROM { game in
                        gameSession.switchGame(to: game)
                    }
                }
                .disabled(migration || switchDisabled)
                .keyboardShortcut("o", modifiers: [.command])

                Button(localization.resolvedLanguage == .german ? "CIA installieren…" : "Install CIA…") {
                    libraryStore.promptInstallCIA()
                }
                .keyboardShortcut("i", modifiers: [.command])
                .disabled(migration || libraryStore.isScanning || gameSession.isPlaying || gameSession.isSwitching)

                Button(localization.strings.menuAddROMFolder) {
                    libraryStore.promptAddFolder()
                }
                .disabled(migration)
                .keyboardShortcut("o", modifiers: [.command, .shift])

                Divider()

                Button(localization.strings.menuRefreshLibrary) {
                    libraryStore.refresh()
                }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(migration || libraryStore.isScanning || gameSession.isPlaying || gameSession.isSwitching)
            }

            CommandMenu(localization.strings.menuEmulation) {
                Button(states.de ? "Cheats und amiibo …" : "Cheats & amiibo…") { tools = true }
                    .disabled(stateDisabled)
                if gameSession.isPlaying && !gameSession.supportsStates {
                    Text(localization.sora("saveUnsupported"))
                }
                Button(states.de ? "Schnellspeichern" : "Quick Save") {
                    states.quick(load: false, session: gameSession)
                }.keyboardShortcut(KeyEquivalent(saveKey.first ?? "s")).disabled(stateDisabled || !gameSession.supportsStates)
                Button(states.de ? "Schnellladen" : "Quick Load") {
                    states.quick(load: true, session: gameSession)
                }.keyboardShortcut(KeyEquivalent(loadKey.first ?? "l")).disabled(stateDisabled || !gameSession.supportsStates)
                Button(states.de ? "Speicherzustände …" : "Save States…") { states.showing = true }
                    .keyboardShortcut("s", modifiers: [.command, .shift]).disabled(stateDisabled || !gameSession.supportsStates)
                Divider()
                Button(gameSession.isPaused ? localization.strings.menuResume : localization.strings.menuPause) {
                    gameSession.togglePause()
                }
                .keyboardShortcut("p", modifiers: [.command])
                .disabled(!gameSession.isPlaying || tools || states.showing || states.working)

                Button(localization.sora("restart")) { gameSession.restartGame() }
                    .disabled(!gameSession.isPlaying || tools || states.working || states.showing)
                Menu(states.de ? "Spiel wechseln" : "Switch Game") {
                    ForEach(libraryStore.games.filter {
                        $0.titleID != 0 && $0.path != gameSession.activeGame?.path
                    }, id: \.path) { game in
                        Button(game.title) { gameSession.switchGame(to: game) }
                    }
                }
                .disabled(!gameSession.isPlaying || switchDisabled)
                Button(localization.sora("swap")) { settingsStore.swapScreen.toggle() }
                    .keyboardShortcut("x", modifiers: [.command, .shift]).disabled(!gameSession.isPlaying)
                Button(localization.strings.menuStopEmulation) {
                    gameSession.stopGame()
                }
                .keyboardShortcut(".", modifiers: [.command])
                .disabled(!gameSession.isPlaying)

                Button(localization.strings.menuTakeScreenshot) {
                    gameSession.captureScreenshot()
                }
                .disabled(!gameSession.isPlaying || gameSession.isPaused || gameSession.isCapturingScreenshot)

                Divider()

                Toggle(localization.strings.menuPreferGamepad, isOn: $settingsStore.preferGamepadInput)
                    .keyboardShortcut("g", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView(
                settingsStore: settingsStore,
                libraryStore: libraryStore,
                gameSession: gameSession
            )
        }
        .windowResizability(.contentSize)
    }
}

@MainActor
final class FujiAppDelegate: NSObject, NSApplicationDelegate {
    weak var gameSession: GameSessionStore?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { SoraLaunch.singleGame }

    func applicationDidFinishLaunching(_ notification: Notification) {
        FujiCoreController.shared().initializeCore()
    }


    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if FujiCoreController.shared().isInstallingContent() { return .terminateCancel }
        gameSession?.prepareForTermination()
        FujiCoreController.shared().stopGameSync()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        FujiCoreController.shared().shutdownApp()
    }
}
