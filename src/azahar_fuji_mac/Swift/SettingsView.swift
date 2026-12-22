// Copyright 2026 Citra Emulator Project / Azahar Emulator Project
// Licensed under GPLv2 or any later version
// Refer to the misc/licenses/gplv2.txt file included.

import AppKit
import Metal
import SwiftUI

enum SoraInternalScale {
    static let factors = Array(1...8) + [10, 12]
}

struct SoraScaleNotice: View {
    let factor: Int
    @ObservedObject private var language = LocalizationStore.shared
    private static let device = MTLCreateSystemDefaultDevice()

    var body: some View {
        if factor >= 7 && factor <= 12 {
            // One RGBA8 and Depth32Float_Stencil8 pair for each screen. Games
            // may also allocate offscreen targets, texture packs and MSAA images.
            let bytes = UInt64((400 + 320) * 240 * 12 * factor * factor)
            let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
            let de = language.resolvedLanguage == .german
            VStack(alignment: .leading, spacing: 4) {
                Text(de ? "Farbe und Tiefe für beide Bildschirme benötigen bei dieser Skalierung etwa \(size). Bei Rucklern die Auflösung reduzieren." :
                     "One set of color and depth buffers for both screens uses about \(size) at this scale. Reduce the scale if frames stutter.")
                if let device = Self.device, device.recommendedMaxWorkingSetSize > 0,
                   UInt64(device.currentAllocatedSize) + bytes > device.recommendedMaxWorkingSetSize {
                    Label(de ? "GPU-Speicher knapp. Niedrigere Skalierung empfohlen." :
                               "Low GPU memory. A lower scale is recommended.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SettingsView: View {
    @AppStorage("sora.integerScaling") private var integer = false
    @AppStorage("sora.rotate") private var rotate = false
    @AppStorage("sora.gap") private var gap = 0
    @AppStorage("sora.ratio") private var ratio = 4
    @AppStorage("sora.interpreter") private var interpreter = false
    @AppStorage("sora.cpu") private var clock = 100
    @AppStorage("sora.micMode") private var micMode = 0
    @AppStorage("sora.micDevice") private var micDevice = "Auto"
    @AppStorage("sora.audioFrames") private var audioFrames = 512
    @ViewState private var microphoneDevices: [String] = []
    @AppStorage("sora.fullscreen") private var fullscreen = false
    @AppStorage("sora.showTiming") private var showTiming = false
    @AppStorage("sora.pauseBackground") private var pauseBackground = false
    @AppStorage("sora.forwardMultiplier") private var forwardMultiplier = 0.0
    @AppStorage("sora.muteForward") private var muteForward = false
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var libraryStore: LibraryStore
    @ObservedObject var gameSession: GameSessionStore
    @ObservedObject private var l10n = LocalizationStore.shared


    @AppStorage("sora.appearance") private var appearance = 0
    @AppStorage("sora.autoState") private var auto = false
    @AppStorage("sora.autoMinutes") private var minutes = 10
    @ViewState private var query = ""
    @ViewState private var audioDetails = false
    @ViewState private var cpuDetails = false
    @ViewState private var confirmReset = false
    @ViewState private var managed: FujiGameMetadata?
    private var de: Bool { l10n.resolvedLanguage == .german }
    private func tr(_ d:String,_ e:String) -> String { de ? d : e }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(settingsStore.selectedCategory.title(using:l10n)).font(SoraDesign.heading)
                    Spacer()
                    Text(tr("Global", "Global")).font(.caption).foregroundStyle(.secondary)
                }.padding(.horizontal, SoraDesign.inset).padding(.vertical, 12)
                Divider()
                ScrollViewReader { reader in
                    detailPane.id(settingsStore.selectedCategory)
                        .task(id: settingsStore.navigationID) {
                            let key = settingsStore.destination
                            guard !key.isEmpty else { return }
                            if ["profiles","textures","cache","effects","sync","metal"].contains(key) { settingsStore.expandGraphics = true }
                            if ["mic","device"].contains(key) { audioDetails = true }
                            if key == "cpu" { cpuDetails = true }
                            do { try await Task.sleep(for:.milliseconds(120)) } catch { return }
                            reader.scrollTo(key, anchor:.top)
                            settingsStore.destination = ""
                        }
                }
            }
        }
        .frame(minWidth: 790, idealWidth: 874, maxWidth: 1150, minHeight: 575, idealHeight: 680, maxHeight: 1050)
        .preferredColorScheme(SoraDesign.style(appearance))
        .onAppear {
            settingsStore.refreshGamepadStatus()
            if !gameSession.isPlaying {
                settingsStore.reloadSystemProfile()
            }
        }
        .onChange(of: gameSession.isPlaying) { _, isPlaying in
            if !isPlaying {
                settingsStore.reloadSystemProfile()
            }
        }
        .onDisappear {
            if !gameSession.isPlaying {
                settingsStore.commitConsoleUsername()
            }
        }
    }

    private var sidebar: some View {
        VStack(spacing:SoraDesign.gap) {
            SoraSearchBox(text:$query,hint:tr("Einstellung suchen","Search settings"))
            ScrollView {
                VStack(spacing:3) {
                    if query.isEmpty {
                        ForEach(SettingsCategory.allCases, id: \.self) { c in
                            row(SoraSettingTarget(category:c,title:c.title(using:l10n),key:""))
                        }
                    } else {
                        let found = SoraSettingTarget.search(query,german:de)
                        if found.isEmpty { Text(tr("Keine Treffer","No results")).foregroundStyle(.secondary) }
                        ForEach(found) { row($0) }
                    }
                }
            }
        }.padding(12).frame(width:215).background(.bar)
    }

    private func row(_ target:SoraSettingTarget) -> some View {
        let selected = settingsStore.selectedCategory == target.category && target.key.isEmpty
        return Button {
            target.open(in:settingsStore)
            query = ""
        } label: {
            HStack(spacing:8) {
                Image(systemName:target.symbol).frame(width:21).foregroundStyle(selected ? Color.accentColor : .secondary)
                Text(target.title).multilineTextAlignment(.leading).fontWeight(selected ? .medium : .regular)
                Spacer(minLength:0)
            }.padding(8).background(selected ? Color.accentColor.opacity(0.16) : .clear,
                                     in:RoundedRectangle(cornerRadius:SoraDesign.radius)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var detailPane: some View {
        switch settingsStore.selectedCategory {
        case .general:
            generalForm
        case .graphics:
            graphicsForm
        case .advanced:
            SoraGraphicsView(graphicsAPI: settingsStore.graphicsAPI)
        case .audio:
            audioForm
        case .controls:
            ControllerSettingsView(settingsStore: settingsStore)
        case .system:
            systemForm

        case .screens: screensForm
        case .gameplay: gameplayForm
        case .library: libraryForm
        case .appearance:
            Form {
                Picker(tr("Darstellung","Appearance"),selection:$appearance) {
                    Text("System").tag(0)
                    Text(tr("Hell","Light")).tag(1)
                    Text(tr("Dunkel","Dark")).tag(2)
                }.pickerStyle(.segmented)
            }.formStyle(.grouped)
        case .saves:
            Form {
                Section {
                    Toggle(tr("Automatische Speicherpunkte","Automatic save states"),isOn:$auto)
                    Picker(tr("Intervall","Interval"),selection:$minutes) {
                        ForEach([5,10,15,30],id: \.self) { Text("\($0) min").tag($0) }
                    }.disabled(!auto)
                } footer: {
                    Text(tr("Speicherpunkte sichern den Emulatorzustand. Speichere deinen Fortschritt regelmäßig auch im Spiel.",
                            "Save states capture the emulator. Save your progress in the game regularly too."))
                }
            }.formStyle(.grouped)
        case .content:
            Form {
                Button(tr("CIA-Pakete installieren …","Install CIA packages…")) { libraryStore.promptInstallCIA() }
                    .disabled(gameSession.isPlaying || libraryStore.isScanning)
                Section(tr("Updates, DLC, Mods und HD-Texturen","Updates, DLC, mods and HD textures")) {
                    ForEach(libraryStore.games, id: \.libraryKey) { game in
                        Button(game.title) { managed = game }
                    }
                }.disabled(gameSession.isPlaying)
            }.formStyle(.grouped).sheet(isPresented:Binding(get:{ managed != nil },set:{ if !$0 { managed = nil } })) {
                if let game = managed {
                GameInspectorSheet(game:game,icon:libraryStore.iconImage(for:game),initialTab:.overview,
                    settingsStore:settingsStore,gameSession:gameSession,games:libraryStore.games,
                    onOverridesChanged:{ libraryStore.refreshPerGameOverrideFlags() })
                }
            }
        }
    }

    private var libraryForm: some View {
        Form {
            Section(l10n.strings.settingsROMFoldersSection) {
                if libraryStore.romDirectories.isEmpty {
                    Text(l10n.strings.settingsNoROMFolders)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(libraryStore.romDirectories, id: \.self) { dir in
                        HStack(spacing: 10) {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(URL(fileURLWithPath: dir).lastPathComponent)
                                    .font(.body)
                                    .lineLimit(1)
                                Text(dir)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 8)
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: dir)])
                            } label: {
                                Image(systemName: "arrow.up.right.square")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help(l10n.strings.revealInFinder)

                            Button {
                                libraryStore.removeDirectory(dir)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.borderless)
                            .disabled(libraryStore.isScanning || gameSession.isPlaying)
                            .help(l10n.strings.settingsRemoveFolderHelp)
                        }
                    }
                }

                HStack {
                    Button {
                        libraryStore.promptAddFolder()
                    } label: {
                        Label(l10n.strings.menuAddROMFolder, systemImage: "folder.badge.plus")
                    }
                    .disabled(libraryStore.isScanning || gameSession.isPlaying)

                    Spacer()

                    Button {
                        libraryStore.refresh()
                    } label: {
                        Label(l10n.strings.settingsRescan, systemImage: "arrow.clockwise")
                    }
                    .disabled(libraryStore.isScanning || gameSession.isPlaying)
                }

                Toggle(l10n.strings.settingsShowInstalledSDMC, isOn: $libraryStore.includeInstalled)
                    .disabled(libraryStore.isScanning || gameSession.isPlaying)
                Picker(l10n.strings.settingsDefaultView, selection: $libraryStore.viewMode) {
                    Text(l10n.strings.settingsViewList).tag(LibraryViewMode.list)
                    Text(l10n.strings.settingsViewGrid).tag(LibraryViewMode.grid)
                }
            }
        }
        .formStyle(.grouped)
    }
    private var generalForm: some View {
        Form {
            Section(l10n.strings.settingsBehaviorAndUserData) {
                Picker(l10n.strings.settingsAppLanguage, selection: $l10n.preference) {
                    ForEach(AppLanguagePreference.allCases) { pref in
                        Text(l10n.languagePickerLabel(for: pref)).tag(pref)
                    }
                }


                let userDir = FujiCoreController.shared().defaultUserDirectoryPath()
                    ?? "~/Library/Application Support/SORA/"
                LabeledContent(l10n.strings.settingsUserFolder) {
                    HStack(spacing: 8) {
                        Text(userDir)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)

                        Button(l10n.strings.settingsOpenInFinder) {
                            let expanded = (userDir as NSString).expandingTildeInPath
                            NSWorkspace.shared.open(URL(fileURLWithPath: expanded))
                        }
                    }
                }
            }

            Section(l10n.strings.settingsResetSection) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l10n.strings.settingsRestoreDefaultsTitle)
                        Text(l10n.strings.settingsRestoreDefaultsSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Button(l10n.strings.reset) { confirmReset = true }
                    .confirmationDialog(tr("Globale Einstellungen zurücksetzen?","Reset global settings?"), isPresented:$confirmReset) {
                        Button(l10n.strings.reset, role:.destructive) {
                        integer = false
                        rotate = false
                        gap = 0
                        ratio = 4
                        clock = 100
                        interpreter = false
                        forwardMultiplier = 0
                        muteForward = false
                        pauseBackground = false
                        showTiming = false
                        fullscreen = false
                        micMode = 0
                        micDevice = "Auto"
                        audioFrames = 512
                        UserDefaults.standard.removeObject(forKey:"sora.recordTextures")
                        UserDefaults.standard.removeObject(forKey:"sora.post.0")
                        UserDefaults.standard.removeObject(forKey:"SoraTextureFilter")
                        UserDefaults.standard.removeObject(forKey:"SoraNearestDisplay")
                        FujiCoreController.shared().refreshSoraPost(0)
                        settingsStore.resetToDefaults()

                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var graphicsForm: some View {
        let isMetal = settingsStore.graphicsAPI == 0
        let isVulkan = settingsStore.graphicsAPI == 1
        let isSoftware = settingsStore.graphicsAPI == 2

        return Form {
            Section {
                Picker(l10n.strings.settingsGraphicsAPI, selection: $settingsStore.graphicsAPI) {
                    Text(l10n.strings.settingsMetalRecommended).tag(0)
                    Text(l10n.strings.settingsVulkanMoltenVK).tag(1)
                    Text("Software").tag(2)
                }
                .disabled(gameSession.isPlaying)
            } header: {
                Text(l10n.strings.settingsRendererHeader)
            } footer: {
                if gameSession.isPlaying {
                    Text(l10n.strings.settingsGraphicsAPILockedFooter)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section(l10n.strings.settingsResolutionHeader) {
                Picker(l10n.strings.settingsResolutionScale, selection: $settingsStore.resolutionFactor) {
                    Text(l10n.strings.settingsResolutionAutoWindow).tag(0)
                    ForEach(SoraInternalScale.factors, id: \.self) { scale in
                        Text(l10n.resolutionNativeLabel(scale: scale, width: 400 * scale, height: 240 * scale))
                            .tag(scale)
                    }
                }
                .disabled(isSoftware)
                if !isSoftware {
                    SoraScaleNotice(factor: settingsStore.resolutionFactor)
                }

            }.id("resolution")
            if isMetal {
                SoraEnhancements(settings:settingsStore,title:0,overrides:nil,save:{ _ in })
            } else {
                Toggle(tr("Erweiterte Einstellungen","Advanced settings"),isOn:$settingsStore.expandGraphics)
            }
            if settingsStore.expandGraphics {
            Section {
                Toggle(isOn: $settingsStore.enableMetalFXUpscaling) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l10n.strings.settingsMetalFXTitle)
                        Text(
                            isMetal
                                ? l10n.strings.settingsMetalFXSubtitle
                                : l10n.strings.settingsMetalFXOnlyMetal
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .disabled(!isMetal)

                Toggle(isOn: $settingsStore.enableMetalFXFrameInterpolation) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l10n.strings.settingsMetalFXFITitle)
                        Text(
                            isMetal
                                ? l10n.strings.settingsMetalFXFISubtitle
                                : l10n.strings.settingsMetalFXOnlyMetal
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .disabled(!isMetal)

                Picker(l10n.strings.settingsAnisotropicFiltering, selection: $settingsStore.anisotropicFiltering) {
                    Text("Auto (1×)").tag(0)
                    Text("2×").tag(1)
                    Text("4×").tag(2)
                    Text("8×").tag(3)
                    Text("16×").tag(4)
                }
                .disabled(!isMetal)
            }.id("metal")
            Section(l10n.strings.settingsShaderSyncHeader) {
                if isVulkan {
                    Toggle(isOn: $settingsStore.vulkanAsyncShaderCompilation) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.strings.settingsAsyncVulkanTitle)
                            Text(l10n.strings.settingsAsyncVulkanSubtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Toggle(isOn: $settingsStore.metalAsyncShaderCompilation) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.strings.settingsAsyncMetalTitle)
                            Text(l10n.strings.settingsAsyncMetalSubtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(isSoftware)
                }

                Toggle(l10n.strings.settingsUseDiskShaderCache, isOn: $settingsStore.useDiskShaderCache)
                    .disabled(isSoftware)

                Toggle("VSync", isOn: $settingsStore.useVSync)
            }.id("sync")
            }
        }
        .formStyle(.grouped)
    }

    private var screensForm: some View {
        Form {
            Section(l10n.strings.settingsScreenLayoutHeader) {

                HStack {
                    ForEach(SettingsStore.layoutChoices) { choice in
                        Button { settingsStore.layoutOption = choice.id } label: {
                            SoraLayoutSketch(layout:choice.id,swapped:settingsStore.swapScreen)
                                .background(settingsStore.layoutOption == choice.id ? Color.accentColor.opacity(0.14) : .clear,
                                            in:RoundedRectangle(cornerRadius:SoraDesign.radius))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help(choice.title(using:l10n)).accessibilityLabel(choice.title(using:l10n))
                    }
                }
                Picker(l10n.strings.settingsScreenLayout, selection: $settingsStore.layoutOption) {
                    ForEach(SettingsStore.layoutChoices) { choice in
                        Text(choice.title(using: l10n)).tag(choice.id)
                    }
                }

                Toggle(l10n.resolvedLanguage == .german ? "Spiele im Vollbild starten" : "Launch games in full screen", isOn: $fullscreen)
                Toggle(l10n.strings.settingsSwapScreens, isOn: $settingsStore.swapScreen)
                Toggle(l10n.sora("integer"), isOn: $integer)
                Toggle(l10n.sora("rotate"), isOn: $rotate)
                Stepper(l10n.sora("layoutGap") + " · " + String(gap) + " px", value: $gap, in: 0...100, step: 2)
                Stepper(l10n.sora("layoutRatio") + " · " + String(ratio) + "×", value: $ratio, in: 1...16)
            }
            .onChange(of: [gap, ratio, integer ? 1 : 0, rotate ? 1 : 0]) {
                FujiCoreController.shared().refreshScreenGeometry()
            }
        }
        .formStyle(.grouped)
    }
    private var audioForm: some View {
        Form {
            Section {
                LabeledContent(l10n.strings.settingsAudioVolume) {
                    HStack(spacing: 10) {
                        Image(systemName: "speaker.fill")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                        Slider(value: $settingsStore.volume, in: 0.0...1.0, step: 0.01)
                            .frame(maxWidth: 210)
                        Image(systemName: "speaker.wave.3.fill")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                        Text("\(Int((settingsStore.volume * 100).rounded())) %")
                            .font(.body.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 46, alignment: .trailing)
                    }
                }

                Picker(l10n.strings.settingsAudioSoundModeLabel, selection: $settingsStore.consoleSoundOutputMode) {
                    Text(l10n.soundOutputModeName(for: 0)).tag(0)
                    Text(l10n.soundOutputModeName(for: 1)).tag(1)
                    Text(l10n.soundOutputModeName(for: 2)).tag(2)
                }
                .disabled(gameSession.isPlaying)

                Toggle(isOn: $settingsStore.enableAudioStretching) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l10n.strings.settingsAudioStretchTitle)
                        Text(l10n.strings.settingsAudioStretchSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(l10n.strings.settingsAudioOutputHeader)
            } footer: {
                if gameSession.isPlaying {
                    Text(l10n.strings.settingsAudioSoundModeLockedFooter)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }


            Toggle(tr("Erweiterte Einstellungen","Advanced settings"),isOn:$audioDetails)
            if audioDetails {
            Section(l10n.strings.settingsAudioBackendHeader) {
                Picker(l10n.strings.settingsAudioBackendLabel, selection: $settingsStore.audioOutputBackend) {
                    Text(l10n.strings.settingsAudioBackendAutoCoreAudio).tag(0)
                    Text(l10n.strings.settingsAudioBackendCubeb).tag(1)
                }

                Picker(l10n.strings.settingsAudioOutputLabel, selection: $settingsStore.audioOutputDevice) {
                    Text(l10n.strings.auto).tag("Auto")
                    ForEach(settingsStore.availableAudioOutputDevices, id: \.self) { deviceName in
                        Text(deviceName).tag(deviceName)
                    }
                    if settingsStore.audioOutputDevice != "Auto" &&
                        !settingsStore.availableAudioOutputDevices.contains(settingsStore.audioOutputDevice) {
                        Text(settingsStore.audioOutputDevice).tag(settingsStore.audioOutputDevice)
                    }
                }

                if settingsStore.audioOutputBackend == 1 {
                    Picker(l10n.resolvedLanguage == .german ? "Cubeb-Mindestpuffer" : "Cubeb minimum buffer", selection: $audioFrames) {
                        ForEach([256, 512, 1024, 2048], id: \.self) { Text("\($0) Frames").tag($0) }
                    }.disabled(gameSession.isPlaying)
                    Text(l10n.resolvedLanguage == .german
                         ? "Kleinere Puffer verringern die Verzögerung, können aber Aussetzer verursachen. Das Gerät kann einen größeren Puffer verlangen."
                         : "Smaller buffers reduce latency and can cause dropouts. The device may require a larger buffer.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                LabeledContent(l10n.strings.settingsAudioActiveDeviceLabel) {
                    Text("\(settingsStore.activeAudioDeviceSummary) · \(settingsStore.activeAudioBackendDisplayName)")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .onAppear {
                settingsStore.refreshAudioDevices()
            }

            .id("device")
            microphoneSection.id("mic")
            }
        }
        .formStyle(.grouped)
    }

    private var microphoneSection: some View {
        let de = l10n.resolvedLanguage == .german
        return Section {
            Picker(de ? "Mikrofon" : "Microphone", selection: $micMode) {
                Text(de ? "Eingabegerät" : "Input device").tag(0)
                Text(de ? "Aus" : "Off").tag(1)
                Text(de ? "Rauschen simulieren" : "Simulate static").tag(2)
            }
            if micMode == 0 {
                Picker(de ? "Gerät" : "Device", selection: $micDevice) {
                    Text(l10n.strings.auto).tag("Auto")
                    ForEach(microphoneDevices, id: \.self) { Text($0).tag($0) }
                    if micDevice != "Auto" && !microphoneDevices.contains(micDevice) {
                        Text(micDevice + (de ? " (getrennt)" : " (disconnected)")).tag(micDevice)
                    }
                }
                Button(de ? "Eingabegeräte aktualisieren" : "Refresh input devices") {
                    microphoneDevices = FujiCoreController.shared().availableAudioInputDevices()
                }
                .onAppear { microphoneDevices = FujiCoreController.shared().availableAudioInputDevices() }
            }
        } header: {
            Text(de ? "Audioeingang" : "Audio input")
        } footer: {
            Text(de ? "Gilt ab dem nächsten Spielstart. Für echte Eingabe ist die macOS-Mikrofonfreigabe erforderlich."
                    : "Applies at next launch. Device input requires microphone access in macOS.")
        }.disabled(gameSession.isPlaying)
    }

    private var playCoinsBinding: Binding<Int> {
        Binding(
            get: { settingsStore.consolePlayCoins },
            set: { newValue in
                settingsStore.consolePlayCoins = min(max(newValue, 0), 300)
            }
        )
    }

    private var fixedClockDateBinding: Binding<Date> {
        Binding(
            get: {
                let minDate = SettingsStore.minFixedInitDate
                let rawDate = Date(timeIntervalSince1970: TimeInterval(settingsStore.initTime))
                return max(minDate, rawDate)
            },
            set: { newDate in
                let minTimestamp = SettingsStore.minFixedInitDate.timeIntervalSince1970
                let clamped = max(minTimestamp, newDate.timeIntervalSince1970)
                settingsStore.initTime = UInt64(clamped.rounded())
            }
        )
    }

    private var offsetDaysBinding: Binding<Int> {
        Binding(
            get: { settingsStore.offsetDays },
            set: { newDays in
                settingsStore.setClockOffset(
                    days: newDays,
                    hours: settingsStore.offsetHours,
                    minutes: settingsStore.offsetMinutes
                )
            }
        )
    }

    private var offsetHoursBinding: Binding<Int> {
        Binding(
            get: { settingsStore.offsetHours },
            set: { newHours in
                settingsStore.setClockOffset(
                    days: settingsStore.offsetDays,
                    hours: newHours,
                    minutes: settingsStore.offsetMinutes
                )
            }
        )
    }

    private var offsetMinutesBinding: Binding<Int> {
        Binding(
            get: { settingsStore.offsetMinutes },
            set: { newMinutes in
                settingsStore.setClockOffset(
                    days: settingsStore.offsetDays,
                    hours: settingsStore.offsetHours,
                    minutes: newMinutes
                )
            }
        )
    }

    private var systemForm: some View {
        Form {
            if gameSession.isPlaying {
                Section {
                    Label(l10n.strings.settingsSystemLockedBanner, systemImage: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section {
                Toggle(l10n.strings.settingsNew3DSMode, isOn: $settingsStore.isNew3DS)
                    .disabled(gameSession.isPlaying)

                Picker(l10n.strings.settingsEmulatedRegion, selection: $settingsStore.regionValue) {
                    ForEach([-1, 0, 1, 2, 3, 4, 5, 6], id: \.self) { code in
                        Text(l10n.regionDisplayName(for: code)).tag(code)
                    }
                }
                .disabled(gameSession.isPlaying)
            } header: {
                Text(l10n.strings.settingsConsoleRegionHeader)
            } footer: {
                Text(l10n.strings.settingsConsoleRegionFooter)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent(l10n.strings.settingsUsernameLabel) {
                    HStack(spacing: 8) {
                        TextField(
                            "",
                            text: $settingsStore.consoleUsername,
                            onEditingChanged: { isEditing in
                                if !isEditing {
                                    settingsStore.commitConsoleUsername()
                                }
                            }
                        )
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)
                        .onSubmit {
                            settingsStore.commitConsoleUsername()
                        }

                        Text("\(settingsStore.consoleUsername.utf16.count) / 10")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                .disabled(gameSession.isPlaying)

                LabeledContent(l10n.strings.settingsBirthdayLabel) {
                    HStack(spacing: 8) {
                        Picker(l10n.strings.settingsBirthMonthLabel, selection: $settingsStore.consoleBirthMonth) {
                            ForEach(1...12, id: \.self) { month in
                                Text(l10n.monthName(for: month)).tag(month)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 132)

                        Picker(l10n.strings.settingsBirthDayLabel, selection: $settingsStore.consoleBirthDay) {
                            ForEach(1...SettingsStore.daysInMonth(settingsStore.consoleBirthMonth), id: \.self) { day in
                                Text("\(day)").tag(day)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 68)
                    }
                }
                .disabled(gameSession.isPlaying)

                VStack(alignment: .leading, spacing: 4) {
                    Picker(l10n.strings.settingsSystemLanguageLabel, selection: $settingsStore.consoleSystemLanguage) {
                        ForEach(0..<12, id: \.self) { languageIndex in
                            Text(l10n.consoleLanguageName(for: languageIndex)).tag(languageIndex)
                        }
                    }

                    if settingsStore.regionValue == -1 {
                        Text(l10n.strings.settingsLanguageAutoRegionHint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(gameSession.isPlaying)

                VStack(alignment: .leading, spacing: 4) {
                    Picker(l10n.strings.settingsCountryLabel, selection: $settingsStore.consoleCountryCode) {
                        ForEach(settingsStore.availableCountries, id: \.code) { entry in
                            Text(entry.englishName).tag(Int(entry.code))
                        }
                    }

                    if settingsStore.regionValue >= 0
                        && !settingsStore.isCountryValidForCurrentRegion(settingsStore.regionValue) {
                        Label(l10n.strings.settingsCountryRegionWarning, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .disabled(gameSession.isPlaying)

                LabeledContent(l10n.strings.settingsPlayCoinsLabel) {
                    HStack(spacing: 8) {
                        TextField("", value: playCoinsBinding, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .font(.body.monospacedDigit())
                            .frame(width: 68)

                        Stepper("", value: playCoinsBinding, in: 0...300)
                            .labelsHidden()
                    }
                }
                .disabled(gameSession.isPlaying)

                if let errorMessage = settingsStore.profileErrorMessage, !errorMessage.isEmpty {
                    Label("\(l10n.strings.settingsProfileSaveErrorTitle): \(errorMessage)", systemImage: "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } header: {
                Text(l10n.strings.settingsUserProfileHeader)
            }

            Section {
                Picker(l10n.strings.settingsClockModeLabel, selection: $settingsStore.initClock) {
                    Text(l10n.strings.settingsClockSystemTime).tag(0)
                    Text(l10n.strings.settingsClockFixedTime).tag(1)
                }
                .disabled(gameSession.isPlaying)

                if settingsStore.initClock == 1 {
                    DatePicker(
                        l10n.strings.settingsClockStartupTimeLabel,
                        selection: fixedClockDateBinding,
                        in: SettingsStore.minFixedInitDate...,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .disabled(gameSession.isPlaying)
                } else {
                    LabeledContent(l10n.strings.settingsClockOffsetDaysLabel) {
                        HStack(spacing: 8) {
                            TextField("", value: offsetDaysBinding, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .font(.body.monospacedDigit())
                                .frame(width: 72)

                            Stepper("", value: offsetDaysBinding, in: -3_650...3_650)
                                .labelsHidden()
                        }
                    }
                    .disabled(gameSession.isPlaying)

                    HStack(spacing: 12) {
                        Picker(l10n.strings.settingsClockOffsetHoursLabel, selection: offsetHoursBinding) {
                            ForEach(0..<24, id: \.self) { hour in
                                Text(String(format: "%02d h", hour)).tag(hour)
                            }
                        }
                        .frame(maxWidth: 160)

                        Picker(l10n.strings.settingsClockOffsetMinutesLabel, selection: offsetMinutesBinding) {
                            ForEach(0..<60, id: \.self) { minute in
                                Text(String(format: "%02d m", minute)).tag(minute)
                            }
                        }
                        .frame(maxWidth: 170)

                        Spacer()

                        Button(l10n.strings.settingsClockResetOffset) {
                            settingsStore.resetClockOffset()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(settingsStore.initTimeOffset == 0)
                    }
                    .disabled(gameSession.isPlaying)

                    LabeledContent(l10n.strings.settingsClockPreviewLabel) {
                        TimelineView(.periodic(from: .now, by: 1.0)) { context in
                            let preview = settingsStore.previewClockDate(from: context.date)
                            Text(l10n.formatClockPreview(preview))
                                .font(.body.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text(l10n.strings.settingsClockHeader)
            } footer: {
                Text(l10n.strings.settingsClockFooter)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

        }
        .formStyle(.grouped)
    }

    private var gameplayForm: some View {
        Form {
            Section {
                Toggle(l10n.resolvedLanguage == .german ? "Bei App-Wechsel pausieren" : "Pause when SORA becomes inactive", isOn: $pauseBackground)
                Toggle(l10n.resolvedLanguage == .german ? "Spiel-FPS, Ausgabe-FPS und Bildzeit anzeigen" : "Show game FPS, output FPS and frame time", isOn: $showTiming)

            }
            Section(l10n.strings.settingsSpeedHeader) {
                Picker(l10n.resolvedLanguage == .german ? "Vorlaufgeschwindigkeit" : "Fast-forward speed", selection: $forwardMultiplier) {
                    Text(l10n.resolvedLanguage == .german ? "Unbegrenzt" : "Unlimited").tag(0.0)
                    ForEach([1.5, 2, 3, 4, 5, 6, 8, 10, 16], id: \.self) { value in
                        Text(String(format: "%g×", value)).tag(value)
                    }
                }
                Toggle(l10n.resolvedLanguage == .german ? "Beim Vorlauf stummschalten" : "Mute during fast-forward", isOn: $muteForward)
                Toggle(l10n.strings.settingsLimitEmulationSpeed, isOn: $settingsStore.useFrameLimit)

                LabeledContent(l10n.strings.settingsSpeedLimitLabel) {
                    HStack(spacing: 10) {
                        Menu {
                            ForEach([25, 50, 75, 100, 150, 200, 300, 400, 500, 600, 800, 1000, 1600], id: \.self) { rate in
                                Button("\(rate) %") { settingsStore.frameLimitPercent = Double(rate) }
                            }
                        } label: { Image(systemName: "speedometer") }
                        .fixedSize()
                        Slider(value: $settingsStore.frameLimitPercent, in: 10...2000, step: 5)
                            .frame(maxWidth: 190)
                        Text("\(Int(settingsStore.frameLimitPercent.rounded())) %")
                            .font(.body.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 68, alignment: .trailing)

                        if abs(settingsStore.frameLimitPercent - 100.0) > 0.5 {
                            Button("100 %") {
                                settingsStore.frameLimitPercent = 100.0
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .disabled(!settingsStore.useFrameLimit)
                }
            }

            SoraHUDSettings().id("hud")
            Toggle(tr("Erweiterte Einstellungen","Advanced settings"),isOn:$cpuDetails)
            if cpuDetails {
            Section {
                Toggle(l10n.sora("jit"), isOn: Binding(get: { !interpreter }, set: { interpreter = !$0 }))
                Stepper(l10n.sora("clock") + " · " + String(clock) + " %", value: $clock, in: 5...400, step: 5)
            } header: {
                Text(l10n.sora("cpu"))
            } footer: {
                Text(l10n.sora("cpuWarning")).font(.caption)
            }.disabled(gameSession.isPlaying).id("cpu")
            }
        }
        .formStyle(.grouped)
    }
}
