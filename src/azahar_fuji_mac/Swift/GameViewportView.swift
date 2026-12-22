// Copyright 2026 Citra Emulator Project / Azahar Emulator Project
// Licensed under GPLv2 or any later version
// Refer to the misc/licenses/gplv2.txt file included.

import AppKit
import GameController
import Combine
import SwiftUI

private struct ScreenLayoutQuickMenu: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject private var l10n = LocalizationStore.shared

    var body: some View {
        Menu {
            ForEach(SettingsStore.layoutChoices) { choice in
                Button {
                    settingsStore.layoutOption = choice.id
                } label: {
                    if settingsStore.layoutOption == choice.id {
                        Label(choice.title(using: l10n), systemImage: "checkmark")
                    } else {
                        Text(choice.title(using: l10n))
                    }
                }
            }

            Divider()

            Toggle(l10n.strings.settingsSwapScreens, isOn: $settingsStore.swapScreen)
        } label: {
            Label(l10n.strings.settingsScreenLayout, systemImage: "rectangle.split.1x2")
        }
    }
}

private enum HUDMetric: Int, CaseIterable {
    case fps = 1, output = 2, speed = 4, timing = 8, scale = 16, renderer = 32
    func label(_ de: Bool) -> String {
        switch self {
        case .fps: de ? "Spiel-FPS" : "Game FPS"
        case .output: de ? "Ausgabe-FPS" : "Presented FPS"
        case .speed: de ? "Geschwindigkeit" : "Speed"
        case .timing: de ? "Bilddauer" : "Frame time"
        case .scale: de ? "Gewählte Auflösung" : "Selected resolution"
        case .renderer: de ? "Renderer" : "Renderer"
        }
    }
}

struct SoraHUDSettings: View {
    @ObservedObject private var language = LocalizationStore.shared
    @AppStorage("sora.hud.enabled") private var enabled = false
    @AppStorage("sora.hud.metrics") private var metrics = 7
    @AppStorage("sora.hud.corner") private var corner = 0
    @AppStorage("sora.hud.size") private var size = 12.0
    @AppStorage("sora.hud.alpha") private var alpha = 0.78
    private var de: Bool { language.resolvedLanguage == .german }

    var body: some View {
        Section(de ? "Leistungsanzeige" : "Performance overlay") {
            Toggle(de ? "Im Spiel anzeigen" : "Show during gameplay", isOn: $enabled)
            if enabled {
                Picker("Position", selection: $corner) {
                    Text(de ? "Oben links" : "Top left").tag(0)
                    Text(de ? "Oben rechts" : "Top right").tag(1)
                    Text(de ? "Unten links" : "Bottom left").tag(2)
                    Text(de ? "Unten rechts" : "Bottom right").tag(3)
                }
                Slider(value: $size, in: 10...20, step: 1) { Text(de ? "Schriftgröße" : "Text size") }
                Slider(value: $alpha, in: 0.25...1) { Text(de ? "Deckkraft" : "Opacity") }
                DisclosureGroup(de ? "Messwerte" : "Metrics") {
                    ForEach(HUDMetric.allCases, id: \.rawValue) { item in
                        Toggle(item.label(de), isOn: Binding(get: { metrics & item.rawValue != 0 }, set: {
                            metrics = $0 ? metrics | item.rawValue : metrics & ~item.rawValue
                        })).disabled(metrics == item.rawValue)
                    }
                }
                Button(de ? "Anzeige zurücksetzen" : "Reset overlay") {
                    metrics = 7; corner = 0; size = 12; alpha = 0.78
                }
            }
        }
    }
}

private struct PerformanceReadout: View {
    @ObservedObject var session: GameSessionStore
    let scale: Int
    let de: Bool
    @AppStorage("sora.hud.metrics") private var metrics = 7
    @AppStorage("sora.hud.corner") private var corner = 0
    @AppStorage("sora.hud.size") private var size = 12.0
    @AppStorage("sora.hud.alpha") private var alpha = 0.78

    private func value(_ metric: HUDMetric) -> String {
        let core = FujiCoreController.shared()
        switch metric {
        case .fps: return String(format: "%.0f FPS", core.currentFPS())
        case .output:
            if session.rendererName == "Software" { return "—" }
            return String(format: de ? "Ausgabe %.0f" : "Out %.0f", core.currentDisplayedFPS())
        case .speed: return String(format: "%.0f %%", core.currentEmulationSpeed())
        case .timing: return String(format: "%.1f ms", core.currentFrameMilliseconds())
        case .scale: return scale > 0 ? "\(scale)×" : "Auto"
        case .renderer: return session.rendererName
        }
    }

    var body: some View {
        let active = HUDMetric.allCases.filter { metrics & $0.rawValue != 0 }
        VStack(alignment: .leading, spacing: 4) {
            ForEach(active.indices, id: \.self) { i in
                if i % 3 == 0 {
                    Text(active.dropFirst(i).prefix(3).map(value).joined(separator: "  ·  "))
                }
            }
        }
        .font(.system(size: size, weight: .medium).monospacedDigit())
        .foregroundStyle(.white)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.black.opacity(alpha), in: RoundedRectangle(cornerRadius: 9))
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: [Alignment.topLeading, .topTrailing, .bottomLeading, .bottomTrailing][min(3,max(corner,0))])
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(active.map { $0.label(de) + " " + value($0) }.joined(separator: ", "))
    }
}

struct SoraPausePanel: View {
    let game: FujiGameMetadata
    @ObservedObject var session: GameSessionStore
    @ObservedObject var settings: SettingsStore
    @ObservedObject var states: SoraStates
    let elapsed: Double
    let scale: Int
    let de: Bool
    let stop: () -> Void
    @Environment(\.openSettings) private var openSettings
    @ViewState private var selected = 0
    @ViewState private var lastButtons: Int? = nil
    @ViewState private var layouts = false
    @FocusState private var focused: Bool
    private func tr(_ d: String,_ e: String) -> String { de ? d : e }

    private var icon: CGImage? {
        guard let data = game.iconRGBA, data.count == 48 * 48 * 4,
              let source = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: 48, height: 48, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 192,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: source, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private struct Option {
        var label: String
        var icon: String
        var enabled = true
        var run: () -> Void
    }
    private func resume() {
        if session.isPaused { session.togglePause() }
        session.restoreViewportFocus()
    }
    private var options: [Option] {
        let available = session.supportsStates && game.titleID != 0 && !states.working
        if layouts {
            let swap = settings.swapScreen
            return SettingsStore.layoutChoices.map { choice in
                let symbol = [0:"rectangle.split.1x2",1:"rectangle",2:"rectangle.inset.bottomright",
                              3:"rectangle.split.2x1",5:"rectangle.split.2x2"][choice.id] ?? "display"
                return Option(label: choice.title(using: .shared), icon: settings.layoutOption == choice.id ? "checkmark" : symbol) {
                    settings.layoutOption = choice.id
                }
            } + [Option(label: tr("Bildschirme tauschen","Swap screens"), icon: swap ? "checkmark" : "arrow.up.arrow.down") {
                settings.swapScreen.toggle()
            }, Option(label: tr("Zurück","Back"), icon: "chevron.backward") {
                layouts = false; selected = 0
            }]
        }
        return [
            Option(label: tr("Fortsetzen","Resume"), icon: "play.fill") { resume() },
            Option(label: tr("Screenshot","Screenshot"), icon: "camera", enabled: !session.isCapturingScreenshot) {
                resume(); session.captureScreenshot()
            },
            Option(label: tr("Schnellspeichern","Quick save"), icon: "square.and.arrow.down", enabled: available) {
                resume(); states.quick(load: false, session: session)
            },
            Option(label: tr("Schnellladen","Quick load"), icon: "arrow.counterclockwise", enabled: available && FileManager.default.fileExists(atPath: SoraStates.url(game.titleID, SoraStates.quickSlot(game.titleID)).path)) {
                resume(); states.quick(load: true, session: session)
            },
            Option(label: tr("Schnellvorlauf","Fast-forward"), icon: "forward.fill") {
                NotificationCenter.default.post(name: Notification.Name("SoraToggleSpeed"), object: nil)
                resume()
            },
            Option(label: tr("Bildschirme","Screens"), icon: "rectangle.split.1x2") {
                layouts = true; selected = 0
            },
            Option(label: tr("Grafik","Graphics"), icon: "display") {
                settings.selectedCategory = .graphics; openSettings()
            },
            Option(label: tr("Steuerung","Controls"), icon: "gamecontroller") {
                settings.selectedCategory = .controls; openSettings()
            },
            Option(label: tr("Neu starten","Restart"), icon: "arrow.clockwise", enabled: !states.working) { session.restartGame() },
            Option(label: tr("Spiel beenden","Exit game"), icon: "stop.fill", enabled: !states.working, run: stop)
        ]
    }
    private func move(_ step: Int) {
        let items = options
        var next = selected + step
        while items.indices.contains(next) {
            if items[next].enabled { selected = next; break }
            next += step
        }
    }
    private func perform() {
        let items = options
        if items.indices.contains(selected), items[selected].enabled { items[selected].run() }
    }
    private func back() {
        if layouts { selected = 0; layouts = false } else { resume() }
    }
    private func poll() {
        guard NSApp.isActive, focused, NSApp.keyWindow?.attachedSheet == nil,
              let pad = GCController.current?.extendedGamepad else {
            if lastButtons != nil { lastButtons = nil }; return
        }
        let buttons = [pad.dpad.up,pad.dpad.down,pad.dpad.left,pad.dpad.right,pad.buttonA,pad.buttonB]
        var current = 0
        for (i,key) in buttons.enumerated() where key.isPressed { current |= 1 << i }
        defer { if lastButtons != current { lastButtons = current } }
        guard let old = lastButtons else { return }
        switch current & ~old {
        case 1: move(-2)
        case 2: move(2)
        case 4: move(-1)
        case 8: move(1)
        case 16: perform()
        case 32: back()
        default: break
        }
    }
    var body: some View {
        let items = options
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 14) {
                    HStack(spacing: 12) {
                        CoverArt(game: game, size: 52) {
                            if let icon {
                                Image(decorative: icon, scale: 1).resizable()
                                    .frame(width: 48, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                            } else {
                                Image(systemName: "pause.circle.fill").font(.largeTitle).foregroundStyle(.secondary)
                            }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(game.title).lineLimit(2).font(.headline)
                            Text([Duration.seconds(elapsed).formatted(.time(pattern: .hourMinuteSecond)),
                                  session.rendererName, scale > 0 ? "\(scale)×" : "Auto", session.speedText]
                                .joined(separator: " · "))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    Divider()
                    LazyVGrid(columns: [GridItem(.flexible()),GridItem(.flexible())], spacing: 6) {
                        ForEach(items.indices,id: \.self) { i in
                            let item = items[i]
                            Button(action: item.run) {
                                Label(item.label,systemImage:item.icon)
                                    .lineLimit(1).minimumScaleFactor(0.82)
                                    .frame(maxWidth:.infinity,alignment:.leading)
                                    .padding(.horizontal,10).frame(height:36)
                                    .foregroundStyle(selected == i ? Color.white : .primary)
                                    .background(selected == i ? Color.accentColor : Color.primary.opacity(0.055),
                                                in:RoundedRectangle(cornerRadius:8))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            .disabled(!item.enabled)
                            .opacity(item.enabled ? 1 : 0.45)
                            .onHover { if $0 && item.enabled { selected = i } }
                            .accessibilityAddTraits(selected == i ? .isSelected : [])
                            .id(i)
                        }
                    }
                    Text(tr("Speicheraktionen und Screenshots setzen das Spiel fort.",
                            "Save actions and screenshots resume the game."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false, vertical:true)
                }
                .padding(20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: selected) { reader.scrollTo(selected) }
        }
        .frame(maxWidth:466,maxHeight:382)
        .background(.regularMaterial,in:RoundedRectangle(cornerRadius:20))
        .shadow(color:.black.opacity(0.25),radius:24,y:12)
        .padding(14)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(.upArrow) { move(-2); return .handled }
        .onKeyPress(.downArrow) { move(2); return .handled }
        .onKeyPress(.leftArrow) { move(-1); return .handled }
        .onKeyPress(.rightArrow) { move(1); return .handled }
        .onKeyPress(.return) { perform(); return .handled }
        .onKeyPress(.escape) { back(); return .handled }
        .onReceive(Timer.publish(every: 0.04, on: .main, in: .default).autoconnect()) { _ in poll() }
    }
}

struct GameViewportView: View {
    let game: FujiGameMetadata
    @ObservedObject var gameSession: GameSessionStore
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject private var l10n = LocalizationStore.shared

    @Environment(\.openSettings) private var openSettings

    @ObservedObject var states: SoraStates
    @AppStorage("sora.hud.enabled") private var performance = false
    @ViewState private var confirmStop = false
    @ViewState private var initialPlay: Double? = nil
    @ViewState private var scale = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var de: Bool { l10n.resolvedLanguage == .german }
    private var shouldShowHud: Bool {
        gameSession.hudVisible && !gameSession.isPaused
    }

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            MetalGameRepresentable(game: game, gameSession: gameSession)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let toastState = gameSession.screenshotToast {
                VStack {
                    screenshotToast(message: toastState.message(using: l10n))
                        .padding(.top, 16)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            VStack {
                Spacer()
                floatingLiquidGlassHUD
                    .padding(.bottom, 18)
            }
            .opacity(shouldShowHud ? 1.0 : 0.0)
            .offset(y: shouldShowHud ? 0 : 8)
            .allowsHitTesting(shouldShowHud)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: shouldShowHud)
            .accessibilityHidden(!shouldShowHud)

            if gameSession.isPaused && gameSession.activeAppletSheet == nil {
                Color.black.opacity(0.42).ignoresSafeArea()
                SoraPausePanel(game:game,session:gameSession,settings:settingsStore,states:states,
                               elapsed:max(0,game.playSeconds - (initialPlay ?? game.playSeconds)),
                               scale:scale,de:de,stop:{ confirmStop = true })
            } else if performance {
                PerformanceReadout(session:gameSession,scale:scale,de:de)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if initialPlay == nil { initialPlay = game.playSeconds }
            let overrides = FujiCoreController.shared().perGameOverrides(forTitleID: game.titleID)
            scale = overrides.resolutionFactor?.intValue ?? settingsStore.resolutionFactor
        }
        .onChange(of: gameSession.isPaused) {
            if !gameSession.isPaused { gameSession.restoreViewportFocus() }
        }
        .alert(de ? "Spiel beenden?" : "Exit game?", isPresented:$confirmStop) {
            Button(l10n.strings.cancel,role:.cancel) {}
            Button(l10n.strings.viewportStop,role:.destructive) {
                if gameSession.activeGame?.path == game.path && !states.working { gameSession.stopGame() }
            }
        } message: {
            Text(de ? "Nicht gespeicherter Fortschritt geht verloren." : "Unsaved progress will be lost.")
        }
        .navigationTitle(game.title)
        .navigationSubtitle(
            gameSession.windowSubtitle(
                apiLabel: gameSession.rendererName,
                pausedLabel: l10n.strings.viewportPausedStatus
            )
        )
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    confirmStop = true
                } label: {
                    Label(l10n.strings.viewportStop, systemImage: "stop.fill")
                }
                .help(l10n.strings.viewportStopReturnHelp)

                Button {
                    gameSession.togglePause()
                } label: {
                    Label(
                        gameSession.isPaused ? l10n.strings.menuResume : l10n.strings.menuPause,
                        systemImage: gameSession.isPaused ? "play.fill" : "pause.fill"
                    )
                }
                .help(gameSession.isPaused ? l10n.strings.viewportResumeHotkeyHelp : l10n.strings.viewportPauseHotkeyHelp)
            }

            ToolbarItemGroup(placement: .primaryAction) {
                ScreenLayoutQuickMenu(settingsStore: settingsStore)
                    .help(l10n.strings.viewportSwitchLayoutHelp)

                Button {
                    gameSession.captureScreenshot()
                } label: {
                    Label(l10n.strings.viewportScreenshot, systemImage: "camera")
                }
                .disabled(gameSession.isCapturingScreenshot || gameSession.isPaused)
                .help(l10n.strings.viewportSaveScreenshotHelp)

                Button {
                    openSettings()
                } label: {
                    Label(l10n.strings.settings, systemImage: "gearshape")
                }
                .help(l10n.strings.toolbarSettingsHelp)
            }
        }
        .sheet(
            item: $gameSession.activeAppletSheet,
            onDismiss: {
                gameSession.restoreViewportFocus()
            }
        ) { sheet in
            switch sheet {
            case .keyboard(let request):
                SoftwareKeyboardSheet(
                    request: request,
                    validateInputCode: { text in
                        gameSession.validateKeyboardInputCode(text, requestId: request.requestId)
                    },
                    onSubmit: { text, button in
                        gameSession.submitKeyboard(
                            requestId: request.requestId,
                            text: text,
                            button: button
                        )
                    }
                )
            case .keyboardError(let request):
                SoftwareKeyboardErrorSheet(request: request) {
                    gameSession.dismissKeyboardError(requestId: request.requestId)
                }
            case .miiSelector(let request):
                MiiSelectorSheet(request: request) { cancelled, selectedIndex in
                    gameSession.submitMiiSelector(
                        requestId: request.requestId,
                        cancelled: cancelled,
                        selectedIndex: selectedIndex
                    )
                }
            }
        }
    }

    private func screenshotToast(message: String) -> some View {
        Button {
            if let url = gameSession.lastScreenshotURL {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: gameSession.lastScreenshotURL != nil ? "camera.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(gameSession.lastScreenshotURL != nil ? Color.accentColor : Color.orange)
                Text(message)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                if gameSession.lastScreenshotURL != nil {
                    Text(l10n.strings.revealInFinder)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .modifier(LiquidGlassCapsuleModifier())
            .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
    }

    private var floatingLiquidGlassHUD: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Circle()
                    .fill(gameSession.isPaused ? Color.orange : Color.green)
                    .frame(width: 7, height: 7)

                Text(
                    gameSession.isPaused
                        ? "\(l10n.strings.viewportPausedStatus) · \(gameSession.rendererName)"
                        : "\(gameSession.fpsText) · \(gameSession.speedText) · \(gameSession.rendererName)"
                )
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.primary)
            }

            Divider()
                .frame(height: 14)

            Button {
                gameSession.togglePause()
            } label: {
                Image(systemName: gameSession.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help(gameSession.isPaused ? l10n.strings.viewportResumeHotkeyHelp : l10n.strings.viewportPauseHotkeyHelp)

            ScreenLayoutQuickMenu(settingsStore: settingsStore)
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .frame(width: 24)
                .help(l10n.strings.viewportSwitchLayoutHelp)

            Button {
                confirmStop = true
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
            .help(l10n.strings.viewportStopHelp)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .modifier(LiquidGlassCapsuleModifier())
        .shadow(color: .black.opacity(0.32), radius: 12, y: 4)
        .onHover { hovering in
            gameSession.setHudHovered(hovering)
        }
    }
}
