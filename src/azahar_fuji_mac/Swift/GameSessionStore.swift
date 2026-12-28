// Copyright 2026 Citra Emulator Project / Azahar Emulator Project
// Licensed under GPLv2 or any later version
// Refer to the misc/licenses/gplv2.txt file included.

import AppKit
import Combine
import QuartzCore
import SwiftUI

extension FujiKeyboardRequest: @unchecked Sendable {}
extension FujiKeyboardErrorRequest: @unchecked Sendable {}
extension FujiMiiEntry: @unchecked Sendable {}
extension FujiMiiSelectorRequest: @unchecked Sendable {}

enum ActiveAppletSheet: Identifiable {
    case keyboard(FujiKeyboardRequest)
    case keyboardError(FujiKeyboardErrorRequest)
    case miiSelector(FujiMiiSelectorRequest)

    var id: String {
        switch self {
        case .keyboard(let request):
            return "keyboard-\(request.requestId)"
        case .keyboardError(let request):
            return "keyboardError-\(request.requestId)"
        case .miiSelector(let request):
            return "miiSelector-\(request.requestId)"
        }
    }
}

enum ScreenshotToastState {
    case paused
    case folderCreationFailed
    case saved(filename: String, url: URL)
    case captureFailed(NSError?)

    @MainActor
    func message(using l10n: LocalizationStore) -> String {
        switch self {
        case .paused:
            return l10n.strings.screenshotPausedToast
        case .folderCreationFailed:
            return l10n.strings.screenshotFolderErrorToast
        case .saved(let filename, _):
            return "\(l10n.strings.screenshotSavedPrefix): \(filename)"
        case .captureFailed(let error):
            return l10n.screenshotErrorMessage(
                for: error ?? NSError(domain: FujiScreenshotErrorDomain, code: 0)
            )
        }
    }

    var fileURL: URL? {
        if case .saved(_, let url) = self {
            return url
        }
        return nil
    }
}

final class MainWindowDelegateProxy: NSObject, NSWindowDelegate {
    nonisolated(unsafe) weak var originalDelegate: (any NSWindowDelegate)?
    weak var sessionStore: GameSessionStore?

    override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) {
            return true
        }
        return originalDelegate?.responds(to: aSelector) ?? false
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if super.responds(to: aSelector) {
            return self
        }
        return originalDelegate
    }

    @MainActor
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Let the original delegate veto first, so a refused close does not end the game.
        guard originalDelegate?.windowShouldClose?(sender) ?? true else { return false }
        if let sessionStore, sessionStore.isPlaying || sessionStore.isSwitching {
            sessionStore.stopGame()
        }
        return true
    }

    @MainActor
    func windowWillClose(_ notification: Notification) {
        if let sessionStore, sessionStore.isPlaying || sessionStore.isSwitching {
            sessionStore.stopGame()
        }
        originalDelegate?.windowWillClose?(notification)
    }
}

/// Central session coordinator for integrated single-window gameplay, live performance HUD,
/// screenshot capture, and crash-free synchronous teardown on stop/close/quit.
@MainActor
final class GameSessionStore: ObservableObject {
    @Published var activeGame: FujiGameMetadata?
    @Published var isPaused: Bool = false
    @Published var fpsText: String = "0 FPS"
    @Published var supportsStates = false
    @Published var rendererName = "Metal"
    @Published var speedText: String = "100 %"
    @Published var hudVisible: Bool = true
    @Published var lastErrorMessage: String?
    @Published var screenshotToast: ScreenshotToastState?
    @Published private(set) var lastScreenshotURL: URL?
    @Published private(set) var isCapturingScreenshot: Bool = false

    @Published var activeKeyboardRequest: FujiKeyboardRequest?
    @Published var activeKeyboardError: FujiKeyboardErrorRequest?
    @Published var activeMiiSelectorRequest: FujiMiiSelectorRequest?
    @Published var activeAppletSheet: ActiveAppletSheet?

    /// Game waiting for the previous viewport to unmount before it can start.
    @Published private(set) var pendingGame: FujiGameMetadata?

    private var launchTask: Task<Void, Never>?
    /// Changes on every launch and stop, so late callbacks can detect that their session ended.
    private var sessionToken: UInt64 = 0
    private weak var retiringHostView: FujiMetalNSView?
    private var isTerminating = false
    private var isConfirming = false
    private var startedGamePath: String?
    private var statsTimer: Timer?
    private var hudFadeTimer: Timer?
    private var toastTimer: Timer?
    private var stopObserver: NSObjectProtocol?
    private var isHudHovered: Bool = false
    private var pendingSheetWorkItem: DispatchWorkItem?

    private weak var mainWindow: NSWindow?
    func toggleFastForward() { metalHostView?.toggleFastForward() }

    private weak var metalHostView: FujiMetalNSView?
    private var windowDelegateProxy: MainWindowDelegateProxy?

    init() {
        let core = FujiCoreController.shared()
        core.softwareKeyboardRequestHandler = { [weak self] request in
            Task { @MainActor [weak self] in
                self?.presentKeyboardRequest(request)
            }
        }
        core.softwareKeyboardErrorHandler = { [weak self] request in
            Task { @MainActor [weak self] in
                self?.presentKeyboardErrorRequest(request)
            }
        }
        core.miiSelectorRequestHandler = { [weak self] request in
            Task { @MainActor [weak self] in
                self?.presentMiiSelectorRequest(request)
            }
        }
    }

    var isPlaying: Bool {
        activeGame != nil
    }

    var isSwitching: Bool {
        pendingGame != nil
    }

    func windowSubtitle(apiLabel: String, pausedLabel: String) -> String {
        guard isPlaying else { return "" }
        if isPaused {
            return "\(pausedLabel) · \(apiLabel)"
        }
        return "\(fpsText) · \(speedText) · \(apiLabel)"
    }

    func attachMainWindow(_ window: NSWindow) {
        if mainWindow !== window {
            mainWindow = window
        }

        if let currentProxy = windowDelegateProxy, window.delegate === currentProxy {
            return
        }

        let proxy = windowDelegateProxy ?? MainWindowDelegateProxy()
        proxy.sessionStore = self
        if let existing = window.delegate, !(existing is MainWindowDelegateProxy) {
            proxy.originalDelegate = existing
        }
        windowDelegateProxy = proxy
        window.delegate = proxy
    }

    func registerMetalHostView(_ hostView: FujiMetalNSView) {
        if metalHostView !== hostView {
            metalHostView = hostView
        }
    }

    func restoreViewportFocus() {
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.isPlaying,
                  let hostView = self.metalHostView,
                  let window = hostView.window,
                  window.attachedSheet == nil else {
                return
            }
            window.makeFirstResponder(hostView)
        }
    }

    func validateKeyboardInputCode(_ text: String, requestId: UInt64) -> FujiKeyboardValidationError {
        FujiCoreController.shared().validateSoftwareKeyboardInputCode(text, requestId: requestId)
    }

    func submitKeyboard(requestId: UInt64, text: String, button: UInt8) {
        clearAppletRequests(endAttachedSheet: false)
        FujiCoreController.shared().submitSoftwareKeyboardRequestId(requestId, text: text, button: button)
    }

    func dismissKeyboardError(requestId: UInt64) {
        clearAppletRequests(endAttachedSheet: false)
        FujiCoreController.shared().dismissSoftwareKeyboardErrorRequestId(requestId)
    }

    func submitMiiSelector(requestId: UInt64, cancelled: Bool, selectedIndex: Int) {
        clearAppletRequests(endAttachedSheet: false)
        FujiCoreController.shared().submitMiiSelectorRequestId(
            requestId,
            cancelled: cancelled,
            selectedIndex: selectedIndex
        )
    }

    func launchGame(_ game: FujiGameMetadata) {
        guard !SoraLaunch.singleGame || game.path == CommandLine.arguments[2] else {
            lastErrorMessage = "Single-game session"
            return
        }
        guard !isTerminating else { return }
        lastErrorMessage = nil
        let wasRunning = isPlaying || isSwitching || FujiCoreController.shared().isRunning()
        if wasRunning {
            stopGame()
        }
        guard wasRunning || retiringHostView?.window != nil else {
            activate(game)
            return
        }

        // SwiftUI coalesces nil -> game within one update and would keep the old Metal view, which
        // never reports ready again. Its late unmount could also detach the new game's surface.
        // Wait until it has left the window; this also drains callbacks queued by the old session.
        pendingGame = game
        launchTask = Task { [weak self] in
            let deadline = ContinuousClock.now + .seconds(5)
            while true {
                try? await Task.sleep(for: .milliseconds(10))
                guard let self, !Task.isCancelled else { return }
                if self.retiringHostView?.window == nil { break }
                if ContinuousClock.now >= deadline {
                    self.pendingGame = nil
                    self.launchTask = nil
                    self.lastErrorMessage = LocalizationStore.shared.resolvedLanguage == .german
                        ? "Das vorige Spielfenster ist noch aktiv. Bitte erneut öffnen."
                        : "The previous game view is still active. Please open the game again."
                    return
                }
            }
            self?.finishPendingLaunch()
        }
    }

    private func finishPendingLaunch() {
        launchTask = nil
        guard !isTerminating, let game = pendingGame else { return }
        // Metadata requested during emulation can lack a title ID; read it again now.
        let resolved = game.titleID == 0
            ? FujiCoreController.shared().metadata(forROMPath: game.path) : game
        activate(resolved)
        pendingGame = nil
    }

    private func activate(_ game: FujiGameMetadata) {
        sessionToken &+= 1
        retiringHostView = nil
        startedGamePath = nil
        isPaused = false
        fpsText = "0 FPS"
        speedText = "100 %"
        hudVisible = true
        isHudHovered = false
        screenshotToast = nil
        lastScreenshotURL = nil
        isCapturingScreenshot = false
        activeGame = game
    }

    func startEngineIfNeeded(
        for game: FujiGameMetadata,
        metalLayer: CAMetalLayer,
        pixelWidth: UInt32,
        pixelHeight: UInt32,
        backingScale: Float,
        hostView: FujiMetalNSView
    ) {
        guard !isTerminating, activeGame?.path == game.path else { return }
        guard startedGamePath != game.path else { return }
        guard pixelWidth >= 2, pixelHeight >= 2 else { return }

        registerMetalHostView(hostView)
        startedGamePath = game.path
        metalLayer.contentsScale = CGFloat(backingScale)
        metalLayer.drawableSize = CGSize(width: CGFloat(pixelWidth), height: CGFloat(pixelHeight))

        do {
            try FujiCoreController.shared().startGame(
                atPath: game.path,
                metalLayer: metalLayer,
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight,
                backingScale: backingScale
            )
        } catch {
            lastErrorMessage = error.localizedDescription
            stopGame()
            return
        }

        let token = sessionToken
        DispatchQueue.main.async { [weak self, weak hostView] in
            guard self?.sessionToken == token, let hostView, let window = hostView.window, window.attachedSheet == nil else {
                return
            }
            window.makeFirstResponder(hostView)
            if UserDefaults.standard.bool(forKey: "sora.fullscreen") && !window.styleMask.contains(.fullScreen) {
                window.toggleFullScreen(nil)
            }
        }

        if SoraLaunch.singleGame { FileHandle.standardOutput.write(Data("SORA_STARTED\n".utf8)) }
        supportsStates = FujiCoreController.shared().supportsStates()
        switch FujiCoreController.shared().activeRenderer() {
        case 1: rendererName = "Vulkan"
        case 2: rendererName = "Software"
        default: rendererName = "Metal"
        }
        observeCoreStopNotification()
        startPerfStatsTimer()
        scheduleHudFadeOut()
    }

    func togglePause() {
        guard isPlaying else { return }
        isPaused.toggle()
        metalHostView?.releaseSpace()
        FujiCoreController.shared().setPaused(isPaused)

        if isPaused {
            hudFadeTimer?.invalidate()
            hudFadeTimer = nil
            withAnimation(.easeOut(duration: 0.2)) {
                hudVisible = true
            }
        } else {
            notifyMouseActivity()
        }
    }

    func restartGame() {
        guard let game = activeGame else { return }
        let language = LocalizationStore.shared
        let token = sessionToken
        // The game can end while the alert is open; only restart the session it was about.
        if confirm(language.sora("confirm"), action: language.sora("restart")), token == sessionToken {
            launchGame(game)
        }
    }

    /// Launches `game`, asking first when that would end a running game.
    func switchGame(to game: FujiGameMetadata) {
        if isPlaying {
            let german = LocalizationStore.shared.resolvedLanguage == .german
            let message = german
                ? "Zu „\(game.title)“ wechseln? Nicht gespeicherter Fortschritt geht verloren."
                : "Switch to “\(game.title)”? Unsaved progress will be lost."
            guard confirm(message, action: german ? "Wechseln" : "Switch") else { return }
        }
        launchGame(game)
    }

    private func confirm(_ message: String, action: String) -> Bool {
        guard !isConfirming, !isTerminating else { return false }
        isConfirming = true
        defer { isConfirming = false }
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: LocalizationStore.shared.strings.cancel)
        alert.addButton(withTitle: action)
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// Stops emulation for app exit and refuses any later launch.
    func prepareForTermination() {
        isTerminating = true
        stopGame()
    }

    func stopGame() {
        sessionToken &+= 1
        launchTask?.cancel()
        launchTask = nil
        pendingGame = nil
        if let metalHostView { retiringHostView = metalHostView }
        metalHostView?.resetSpeed()
        statsTimer?.invalidate()
        statsTimer = nil
        hudFadeTimer?.invalidate()
        hudFadeTimer = nil
        toastTimer?.invalidate()
        toastTimer = nil

        if let observer = stopObserver {
            NotificationCenter.default.removeObserver(observer)
            stopObserver = nil
        }

        clearAppletRequests(endAttachedSheet: true)

        // Detach CAMetalLayer and join `emu_thread` synchronously before unmounting the viewport.
        FujiCoreController.shared().stopGameSync()

        startedGamePath = nil
        metalHostView = nil
        supportsStates = false
        activeGame = nil
        isPaused = false
        fpsText = "0 FPS"
        speedText = "100 %"
        hudVisible = true
        isHudHovered = false
        screenshotToast = nil
        lastScreenshotURL = nil
        isCapturingScreenshot = false
    }

    func notifyMouseActivity() {
        guard isPlaying else { return }
        if !hudVisible {
            withAnimation(.easeOut(duration: 0.18)) {
                hudVisible = true
            }
        }
        scheduleHudFadeOut()
    }

    func setHudHovered(_ hovered: Bool) {
        isHudHovered = hovered
        if hovered {
            hudFadeTimer?.invalidate()
            hudFadeTimer = nil
            if !hudVisible {
                withAnimation(.easeOut(duration: 0.18)) {
                    hudVisible = true
                }
            }
        } else {
            scheduleHudFadeOut()
        }
    }

    func captureScreenshot() {
        guard isPlaying, !isCapturingScreenshot else { return }
        if isPaused {
            showToast(.paused)
            return
        }

        guard let destinationURL = makeScreenshotDestinationURL() else {
            showToast(.folderCreationFailed)
            return
        }

        isCapturingScreenshot = true
        let token = sessionToken
        FujiCoreController.shared().captureScreenshot(to: destinationURL) { [weak self] success, error in
            Task { @MainActor [weak self] in
                guard let self, self.sessionToken == token else { return }
                self.isCapturingScreenshot = false
                if success {
                    self.showToast(.saved(filename: destinationURL.lastPathComponent, url: destinationURL))
                } else {
                    self.showToast(.captureFailed(error as NSError?))
                }
            }
        }
    }

    private func scheduleHudFadeOut() {
        hudFadeTimer?.invalidate()
        hudFadeTimer = nil
        guard isPlaying, !isPaused, !isHudHovered else { return }

        hudFadeTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isPlaying, !self.isPaused, !self.isHudHovered else {
                    return
                }
                withAnimation(.easeInOut(duration: 0.25)) {
                    self.hudVisible = false
                }
            }
        }
    }

    private func showToast(_ state: ScreenshotToastState) {
        toastTimer?.invalidate()
        lastScreenshotURL = state.fileURL
        withAnimation(.easeOut(duration: 0.2)) {
            screenshotToast = state
        }
        toastTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    self.screenshotToast = nil
                }
            }
        }
    }

    private func makeScreenshotDestinationURL() -> URL? {
        let fm = FileManager.default
        let baseFolder = SoraLaunch.root.appending(path: "Screenshots")
        do {
            try fm.createDirectory(at: baseFolder, withIntermediateDirectories: true)
        } catch {
            return nil
        }

        let rawTitle = activeGame?.title ?? "SORA"
        let invalidChars = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleanTitle = rawTitle
            .components(separatedBy: invalidChars)
            .joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let titlePrefix = cleanTitle.isEmpty ? "SORA" : cleanTitle

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let stamp = formatter.string(from: Date())

        var candidate = baseFolder.appendingPathComponent("\(titlePrefix) \(stamp).png")
        var suffix = 1
        while fm.fileExists(atPath: candidate.path) {
            candidate = baseFolder.appendingPathComponent("\(titlePrefix) \(stamp)-\(suffix).png")
            suffix += 1
        }
        return candidate
    }

    private func observeCoreStopNotification() {
        if let observer = stopObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        let token = sessionToken
        stopObserver = NotificationCenter.default.addObserver(
            forName: .FujiEmulationDidStop,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let errorText = notification.userInfo?["error"] as? String
            Task { @MainActor [weak self] in
                guard let self, self.sessionToken == token else { return }
                if let errorText, !errorText.isEmpty {
                    self.lastErrorMessage = errorText
                }
                self.stopGame()
            }
        }
    }

    private func startPerfStatsTimer() {
        statsTimer?.invalidate()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshStats()
            }
        }
    }

    private func refreshStats() {
        let core = FujiCoreController.shared()
        guard isPlaying, core.isRunning() else { return }
        core.pollPerfStats()
        let fps = core.currentFPS()
        let displayedFPS = core.currentDisplayedFPS()
        let fiActive = core.isFrameInterpolationActive()
        let speed = core.currentEmulationSpeed()
        if fps > 0.1 || speed > 0.1 {
            let detailed = UserDefaults.standard.bool(forKey: "sora.showTiming")
            if detailed && rendererName != "Software" {
                let german = LocalizationStore.shared.resolvedLanguage == .german
                fpsText = String(format: german ? "Spiel %.0f · Ausgabe %.0f FPS" : "Game %.0f · Output %.0f FPS", fps, displayedFPS)
            } else if fiActive && displayedFPS > fps + 5.0 {
                fpsText = String(format: "%.0f → %.0f FPS", fps, displayedFPS)
            } else {
                fpsText = String(format: "%.0f FPS", fps)
            }
            if detailed {
                fpsText += String(format: " · %.1f ms", core.currentFrameMilliseconds())
            }
            let target = core.requestedSpeed()
            let requested = target == 0 ? "∞" : String(format: "%.0f %%", target)
            speedText = String(format: "%.0f %%", speed) + " / " + requested
        }
    }

    private func presentKeyboardRequest(_ request: FujiKeyboardRequest) {
        scheduleAppletSheet(.keyboard(request))
    }

    private func presentKeyboardErrorRequest(_ request: FujiKeyboardErrorRequest) {
        scheduleAppletSheet(.keyboardError(request))
    }

    private func presentMiiSelectorRequest(_ request: FujiMiiSelectorRequest) {
        scheduleAppletSheet(.miiSelector(request))
    }

    private func scheduleAppletSheet(_ sheet: ActiveAppletSheet, retriesRemaining: Int = 20) {
        pendingSheetWorkItem?.cancel()
        pendingSheetWorkItem = nil
        guard isPlaying else { return }

        // Avoid presenting a new sheet while a previous AppKit sheet is still animating closed.
        if activeAppletSheet == nil,
           let window = mainWindow ?? metalHostView?.window,
           window.attachedSheet != nil,
           retriesRemaining > 0 {
            let workItem = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    self?.scheduleAppletSheet(sheet, retriesRemaining: retriesRemaining - 1)
                }
            }
            pendingSheetWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: workItem)
            return
        }

        switch sheet {
        case .keyboard(let request):
            activeKeyboardRequest = request
            activeKeyboardError = nil
            activeMiiSelectorRequest = nil
        case .keyboardError(let request):
            activeKeyboardRequest = nil
            activeKeyboardError = request
            activeMiiSelectorRequest = nil
        case .miiSelector(let request):
            activeKeyboardRequest = nil
            activeKeyboardError = nil
            activeMiiSelectorRequest = request
        }
        activeAppletSheet = sheet
    }

    private func clearAppletRequests(endAttachedSheet: Bool) {
        pendingSheetWorkItem?.cancel()
        pendingSheetWorkItem = nil
        activeKeyboardRequest = nil
        activeKeyboardError = nil
        activeMiiSelectorRequest = nil
        activeAppletSheet = nil

        if endAttachedSheet,
           let window = mainWindow ?? metalHostView?.window,
           let sheet = window.attachedSheet {
            window.endSheet(sheet)
        }
    }
}
