import AppKit
import UniformTypeIdentifiers
import SwiftUI

extension FujiGamePathsInfo: @unchecked Sendable {}
extension FujiPerGameOverrides: @unchecked Sendable {}

enum InspectorTab: Int, Hashable {
    case overview = 0
    case settings = 1
    case states = 2
}

private enum OverrideSentinel {
    static let global: Int = -100
}

@MainActor
private final class GameInspectorViewModel: ObservableObject {
    let game: FujiGameMetadata
    let onOverridesChanged: () -> Void

    @Published var selectedTab: InspectorTab
    @Published private(set) var pathsInfo: FujiGamePathsInfo
    @Published var isShowingClearCacheAlert = false
    @Published var didCopyTitleID = false
    @Published var deletedCacheFileCount: Int?

    @Published var overrides: FujiPerGameOverrides
    @Published private(set) var hasAnyOverride: Bool

    init(
        game: FujiGameMetadata,
        initialTab: InspectorTab,
        onOverridesChanged: @escaping () -> Void
    ) {
        self.game = game
        self.onOverridesChanged = onOverridesChanged
        self.selectedTab = (game.titleID == 0 && initialTab == .settings) ? .overview : initialTab
        self.pathsInfo = FujiCoreController.shared().pathsInfo(
            forTitleID: game.titleID,
            extdataID: game.extdataID
        )
        let loaded = FujiCoreController.shared().perGameOverrides(forTitleID: game.titleID)
        let copy = (loaded.copy() as? FujiPerGameOverrides) ?? FujiPerGameOverrides()
        self.overrides = copy
        self.hasAnyOverride = copy.hasAnyOverride || UserDefaults.standard.object(forKey:"sora.post." + String(game.titleID)) != nil
    }

    func refreshPathsInfo() {
        pathsInfo = FujiCoreController.shared().pathsInfo(
            forTitleID: game.titleID,
            extdataID: game.extdataID
        )
    }

    func copyTitleID() {
        guard game.titleID != 0 else { return }
        let hex = String(format: "%016llX", game.titleID)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(hex, forType: .string)
        didCopyTitleID = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            self?.didCopyTitleID = false
        }
    }

    func revealROMInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: game.path)])
    }

    func openDirectory(_ path: String, createIfMissing: Bool) {
        _ = FujiCoreController.shared().ensureAndRevealDirectory(
            atPath: path,
            createIfMissing: createIfMissing
        )
        refreshPathsInfo()
    }

    func clearShaderCache() {
        let deleted = FujiCoreController.shared().clearMetalShaderCache(forTitleID: game.titleID)
        refreshPathsInfo()
        if deleted > 0 {
            deletedCacheFileCount = Int(deleted)
        }
    }

    func resetAllOverrides() {
        guard game.titleID != 0 else { return }
        UserDefaults.standard.removeObject(forKey:"sora.post." + String(game.titleID))
        FujiCoreController.shared().refreshSoraPost(0)
        FujiCoreController.shared().resetPerGameOverrides(forTitleID: game.titleID)
        overrides = FujiPerGameOverrides()
        hasAnyOverride = false
        onOverridesChanged()
    }

    func updateOverride(_ mutate: (FujiPerGameOverrides) -> Void) {
        guard game.titleID != 0 else { return }
        let updated = (overrides.copy() as? FujiPerGameOverrides) ?? FujiPerGameOverrides()
        mutate(updated)
        FujiCoreController.shared().save(updated, forTitleID: game.titleID)
        overrides = updated
        hasAnyOverride = updated.hasAnyOverride || UserDefaults.standard.object(forKey: "sora.post." + String(game.titleID)) != nil
        onOverridesChanged()
    }
}

/// Portable preferences never carry paths, saves, texture packs, dumping permissions or device IDs.
private struct TitleSettingsFile: Codable {
    let schema: String
    let values: [String: Double]
    let effects: [String: Double]?
    private static var fields: [String: ReferenceWritableKeyPath<FujiPerGameOverrides, NSNumber?>] { [
        "graphicsAPI": \.graphicsAPI,
        "resolutionFactor": \.resolutionFactor,
        "enableMetalFXUpscaling": \.enableMetalFXUpscaling,
        "enableMetalFXFrameInterpolation": \.enableMetalFXFrameInterpolation,
        "anisotropicFiltering": \.anisotropicFiltering,
        "metalAsyncShaderCompilation": \.metalAsyncShaderCompilation,
        "vulkanAsyncShaderCompilation": \.vulkanAsyncShaderCompilation,
        "useDiskShaderCache": \.useDiskShaderCache,
        "useVSync": \.useVSync,
        "layoutOption": \.layoutOption,
        "swapScreen": \.swapScreen,
        "isNew3DS": \.isNew3DS,
        "regionValue": \.regionValue,
        "useFrameLimit": \.useFrameLimit,
        "frameLimitPercent": \.frameLimitPercent,
        "integerScaling": \.integerScaling,
        "rotateScreens": \.rotateScreens,
        "screenGap": \.screenGap,
        "screenRatio": \.screenRatio,
        "smallScreenPosition": \.smallScreenPosition,
        "hardwareShaders": \.hardwareShaders,
        "shaderJIT": \.shaderJIT,
        "accurateMultiply": \.accurateMultiply,
        "smoothScaling": \.smoothScaling,
        "preloadTextures": \.preloadTextures,
        "asyncTextures": \.asyncTextures,
        "skipRightEye": \.skipRightEye,
        "cpuClock": \.cpuClock,
        "cpuJIT": \.cpuJIT,
        "volumeScale": \.volumeScale,
        "stretchAudio": \.stretchAudio,
        "stereoMode": \.stereoMode,
        "stereoDepth": \.stereoDepth,
        "swapEyes": \.swapEyes,
        "textureFilter": \.textureFilter,
        "textureSampling": \.textureSampling,
    ] }

    @MainActor init(_ title: UInt64) {
        schema = "sora.title.1"
        let source = FujiCoreController.shared().perGameOverrides(forTitleID: title)
        values = Self.fields.compactMapValues { source[keyPath: $0]?.doubleValue }
        effects = UserDefaults.standard.dictionary(forKey: "sora.post." + String(title)) as? [String: Double]
    }

    private static func valid(_ name: String, _ v: Double) -> Bool {
        guard v.isFinite, fields[name] != nil else { return false }
        if name == "frameLimitPercent" { return (10...2000).contains(v) }
        guard v.rounded() == v else { return false }
        switch name {
        case "graphicsAPI", "textureSampling": return (0...2).contains(v)
        case "resolutionFactor": return (0...8).contains(v) || v == 10 || v == 12
        case "anisotropicFiltering": return (0...4).contains(v)
        case "layoutOption": return [0,1,2,3,5].contains(v)
        case "regionValue": return (-1...6).contains(v)
        case "screenRatio": return (1...16).contains(v)
        case "screenGap", "stereoDepth", "volumeScale": return (0...100).contains(v)
        case "smallScreenPosition": return (0...7).contains(v)
        case "textureFilter": return (0...12).contains(v)
        case "stereoMode": return (0...6).contains(v)
        case "cpuClock": return (5...400).contains(v)
        default: return v == 0 || v == 1
        }
    }

    private static func validEffect(_ key: String, _ v: Double) -> Bool {
        guard v.isFinite else { return false }
        switch key {
        case "textureScale": return [0,2,3,4,5,6,8].contains(v)
        case "textureSharpness": return (0...1).contains(v)
        case "memoryMiB": return [128,256,512,1024].contains(v)
        case "cacheMiB": return [0,128,256,512,1024,2048].contains(v)
        case "bypass", "fontEnabled", "adaptiveFast": return v == 0 || v == 1
        default: break
        }
        guard key.hasPrefix("t.") || key.hasPrefix("b.") else { return false }
        switch key.dropFirst(2) {
        case "brightness": return (-0.3...0.3).contains(v)
        case "contrast": return (0.5...1.5).contains(v)
        case "gamma": return (0.5...2).contains(v)
        case "saturation": return (0...2).contains(v)
        case "warmth", "vibrance": return (-1...1).contains(v)
        case "sharpness": return (0...1).contains(v)
        case "fxaa", "first", "cas", "luma": return v == 0 || v == 1
        default: return false
        }
    }
    var valid: Bool {
        schema == "sora.title.1" && values.allSatisfy(Self.valid) &&
            (effects?.allSatisfy(Self.validEffect) ?? true)
    }

    @MainActor func apply(to model: GameInspectorViewModel) {
        guard valid else { return }
        let defaults = UserDefaults.standard
        let post = "sora.post." + String(model.game.titleID)
        // Keep local cache storage choices when transferring an effects profile.
        if var effects {
            let local = defaults.dictionary(forKey: post) ?? defaults.dictionary(forKey: "sora.post.0")
            effects["cacheMiB"] = local?["cacheMiB"] as? Double ?? 0
            effects["memoryMiB"] = local?["memoryMiB"] as? Double ?? 256
            defaults.set(effects, forKey: post)
        } else {
            defaults.removeObject(forKey: post)
        }
        model.updateOverride { target in
            for (name, field) in Self.fields {
                target[keyPath: field] = values[name].map { NSNumber(value: $0) }
            }
        }
        FujiCoreController.shared().refreshSoraPost(0)
    }
}

struct GameInspectorSheet: View {
    let games: [FujiGameMetadata]
    let game: FujiGameMetadata
    let icon: NSImage?
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var gameSession: GameSessionStore
    @ObservedObject private var l10n = LocalizationStore.shared
    let onOverridesChanged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: GameInspectorViewModel
    @ViewState private var showEnhancements = false
    @ViewState private var showPacks = false
    @ViewState private var showContent = false
    @AppStorage private var notes: String

    init(
        game: FujiGameMetadata,
        icon: NSImage?,
        initialTab: InspectorTab,
        settingsStore: SettingsStore,
        gameSession: GameSessionStore,
        games: [FujiGameMetadata] = [],
        onOverridesChanged: @escaping () -> Void
    ) {
        self.game = game
        self.icon = icon
        _notes = AppStorage(wrappedValue: "", "sora.notes." + game.libraryKey)
        self.settingsStore = settingsStore
        self.games = games
        self.gameSession = gameSession
        self.onOverridesChanged = onOverridesChanged
        _viewModel = StateObject(
            wrappedValue: GameInspectorViewModel(
                game: game,
                initialTab: initialTab,
                onOverridesChanged: onOverridesChanged
            )
        )
    }

    private var isCurrentlyPlaying: Bool {
        gameSession.isPlaying && gameSession.activeGame?.path == game.path
    }

    private func tr(_ de: String, _ en: String) -> String {
        l10n.resolvedLanguage == .german ? de : en
    }

    private var effectiveLayout: Int {
        viewModel.overrides.layoutOption?.intValue ?? settingsStore.layoutOption
    }

    private var profileSummary: String {
        let api = [0: "Metal", 1: "Vulkan", 2: "Software"][effectiveGraphicsAPI] ?? settingsStore.graphicsAPILabel
        let scale = viewModel.overrides.resolutionFactor?.intValue ?? settingsStore.resolutionFactor
        let resolution = scale == 0 ? l10n.strings.auto : "\(scale)×"
        let renderer = effectiveGraphicsAPI == 2 ? api : api + " · " + resolution
        return renderer + " · " + l10n.layoutTitle(for: effectiveLayout)
    }

    private var effectiveGraphicsAPI: Int {
        viewModel.overrides.graphicsAPI?.intValue ?? settingsStore.graphicsAPI
    }

    var body: some View {
        VStack(spacing: 0) {
            headerSection
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 12)

            Picker("", selection: $viewModel.selectedTab) {
                Text(l10n.strings.inspectorTabOverview).tag(InspectorTab.overview)
                Text(l10n.strings.inspectorTabSettings).tag(InspectorTab.settings)
                if game.titleID != 0 {
                    Text(l10n.sora("states")).tag(InspectorTab.states)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.bottom, 12)

            Divider()

            ScrollView {
                Group {
                    if viewModel.selectedTab == .overview {
                        overviewTab
                    } else if viewModel.selectedTab == .states {
                        savedStatesTab
                    } else {
                        settingsTab
                    }
                }
                .padding(20)
            }

            Divider()

            footerBar
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .frame(width: 560, height: 560)
        .alert(l10n.strings.inspectorClearCacheAlertTitle, isPresented: $viewModel.isShowingClearCacheAlert) {
            Button(l10n.strings.cancel, role: .cancel) {}
            Button(l10n.strings.inspectorClearCacheConfirm, role: .destructive) {
                viewModel.clearShaderCache()
            }
        } message: {
            Text(
                l10n.clearCacheAlertMessage(
                    bytes: viewModel.pathsInfo.shaderCacheBytes,
                    count: viewModel.pathsInfo.shaderCacheFileCount
                )
            )
        }
    }

    // MARK: - Header

    private var headerTitle: String {
        let trimmed = game.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        return URL(fileURLWithPath: game.path).deletingPathExtension().lastPathComponent
    }

    private var headerSection: some View {
        HStack(alignment: .top, spacing: 14) {
            CoverArt(game: game, size: 68) {
                if let icon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.secondary.opacity(0.14))
                        Image(systemName: "gamecontroller.fill")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 68, height: 68)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(headerTitle)
                        .font(.headline)
                        .lineLimit(1)

                    if isCurrentlyPlaying {
                        Text(l10n.strings.inspectorRunningBadge)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.16), in: Capsule())
                            .foregroundStyle(.green)
                    }
                }

                let subtitle = headerSubtitle
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                HStack(spacing: 6) {
                    if let region = l10n.regionBadge(for: game.region) {
                        inspectorBadge(region, tint: .blue)
                    }

                    inspectorBadge(l10n.extensionBadge(for: game), tint: .secondary)

                    if game.fileSize > 0 {
                        inspectorBadge(l10n.formatByteCount(game.fileSize), tint: .secondary)
                    }

                    if game.titleID != 0 {
                        Button {
                            viewModel.copyTitleID()
                        } label: {
                            HStack(spacing: 4) {
                                Text(String(format: "%016llX", game.titleID))
                                    .font(.caption2.monospaced())
                                Image(systemName: viewModel.didCopyTitleID ? "checkmark" : "doc.on.doc")
                                    .font(.caption2)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.secondary.opacity(0.14), in: Capsule())
                            .foregroundStyle(viewModel.didCopyTitleID ? .green : .secondary)
                        }
                        .buttonStyle(.plain)
                        .help(l10n.strings.inspectorCopyTitleIDHelp)
                    }
                }
                .padding(.top, 2)
            }

            Spacer(minLength: 0)
        }
    }

    private var headerSubtitle: String {
        let trimmedLong = game.longTitle
            .replacingOccurrences(of: "\n", with: " · ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPublisher = game.publisher.trimmingCharacters(in: .whitespacesAndNewlines)

        if !trimmedLong.isEmpty && !trimmedPublisher.isEmpty
            && trimmedLong.caseInsensitiveCompare(headerTitle) != .orderedSame {
            return "\(trimmedLong) — \(trimmedPublisher)"
        }
        if !trimmedLong.isEmpty
            && trimmedLong.caseInsensitiveCompare(headerTitle) != .orderedSame {
            return trimmedLong
        }
        return trimmedPublisher
    }

    private func inspectorBadge(_ label: String, tint: Color) -> some View {
        Text(label)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
            .foregroundStyle(tint == .secondary ? Color.secondary : tint)
    }

    // MARK: - Tab 1: Overview & Files

    private var overviewTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            let german = l10n.resolvedLanguage == .german
            if game.isApplication && game.titleID != 0 {
                if game.titleID >> 32 == 0x00040000 && !viewModel.pathsInfo.saveDataPath.isEmpty {
                    Button {
                        showContent = true
                    } label: {
                        Label(german ? "Spielinhalte verwalten" : "Manage game content", systemImage: "externaldrive")
                    }
                    .disabled(gameSession.isPlaying)
                    .sheet(isPresented: $showContent, onDismiss: { viewModel.refreshPathsInfo() }) {
                        SoraContentView(game: game, paths: viewModel.pathsInfo)
                    }
                }
                Button {
                    showPacks = true
                } label: {
                    Label(german ? "Mods und Texturpakete" : "Mods and texture packs", systemImage: "shippingbox")
                }
                .disabled(gameSession.isPlaying)
                .sheet(isPresented: $showPacks, onDismiss: { viewModel.refreshPathsInfo() }) {
                    SoraPacksView(titleID: String(format: "%016llX", game.titleID), replaceTextures: Binding(
                        get: { viewModel.overrides.useCustomTextures?.boolValue ?? false },
                        set: { value in viewModel.updateOverride { $0.useCustomTextures = NSNumber(value: value) } }
                    ))
                }
            }

            if game.titleID != 0 {
                MappingPicker(titleID: game.titleID, german: german).disabled(gameSession.isPlaying)
            }
            CoverPicker(game: game, german: german)
            if game.titleID != 0 {
                Button {
                    viewModel.selectedTab = .settings
                } label: {
                    Label(profileSummary, systemImage: "slider.horizontal.3")
                }.buttonStyle(.link)
            }
            metadataSection
            GroupBox(german ? "Notizen" : "Notes") {
                TextField(german ? "Notiz hinzufügen" : "Add a note", text: $notes, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(2...6)
                    .padding(6)
            }

            if game.isApplication && game.titleID != 0 {
                foldersSection
                shaderCacheSection
            } else {
                homebrewNoticeSection
            }
        }
    }

    private var metadataSection: some View {
        GroupBox(l10n.strings.inspectorMetadataSection) {
            VStack(alignment: .leading, spacing: 10) {
                metadataRow(label: l10n.strings.titleIDLabel) {
                    if game.titleID != 0 {
                        HStack(spacing: 6) {
                            Text(String(format: "%016llX", game.titleID))
                                .font(.callout.monospaced())
                                .textSelection(.enabled)
                            Button {
                                viewModel.copyTitleID()
                            } label: {
                                Image(systemName: viewModel.didCopyTitleID ? "checkmark.circle.fill" : "doc.on.doc")
                                    .foregroundStyle(viewModel.didCopyTitleID ? .green : .secondary)
                            }
                            .buttonStyle(.borderless)
                            .help(l10n.strings.inspectorCopyTitleIDShortHelp)
                        }
                    } else {
                        Text(l10n.strings.inspectorNotPresentHomebrew)
                            .foregroundStyle(.secondary)
                    }
                }

                if game.extdataID != 0 {
                    metadataRow(label: l10n.strings.inspectorExtDataID) {
                        Text(String(format: "%016llX", game.extdataID))
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                    }
                }

                let count = UserDefaults.standard.integer(forKey: "sora.sessions." + game.libraryKey)
                if count > 0 {
                    metadataRow(label: tr("Spielsitzungen", "Sessions")) {
                        Text(count, format: .number).monospacedDigit()
                    }
                }
                if let activity = game.activitySubtitle {
                    metadataRow(label: l10n.resolvedLanguage == .german ? "Spielzeit · Zuletzt" : "Time · Last played") {
                        Text(activity).monospacedDigit()
                    }
                }

                metadataRow(label: l10n.strings.inspectorFileSize) {
                    Text(game.fileSize > 0 ? l10n.formatByteCount(game.fileSize) : l10n.strings.unknown)
                }

                metadataRow(label: l10n.strings.inspectorLocation) {
                    Text(game.isInstalled ? l10n.strings.inspectorLocationInstalled : l10n.strings.inspectorLocationROMFile)
                }

                metadataRow(label: l10n.strings.inspectorFilePath) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(game.path)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)

                        Spacer(minLength: 4)

                        Button(l10n.strings.revealInFinder) {
                            viewModel.revealROMInFinder()
                        }
                        .controlSize(.small)
                    }
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func metadataRow<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var foldersSection: some View {
        GroupBox(l10n.strings.inspectorFoldersSection) {
            VStack(alignment: .leading, spacing: 10) {
                folderActionRow(
                    title: l10n.strings.inspectorSaveDataFolder,
                    path: viewModel.pathsInfo.saveDataPath,
                    exists: viewModel.pathsInfo.saveDataExists,
                    statusWhenMissing: l10n.strings.inspectorFolderEmpty,
                    createIfMissing: false,
                    disableWhenMissing: true
                )

                if game.extdataID != 0 {
                    Divider()
                    folderActionRow(
                        title: l10n.strings.inspectorExtDataFolder,
                        path: viewModel.pathsInfo.extdataPath,
                        exists: viewModel.pathsInfo.extdataExists,
                        statusWhenMissing: l10n.strings.inspectorFolderEmpty,
                        createIfMissing: false,
                        disableWhenMissing: true
                    )
                }

                Divider()

                folderActionRow(
                    title: l10n.strings.inspectorModsFolder,
                    path: viewModel.pathsInfo.modsPath,
                    exists: viewModel.pathsInfo.modsExists,
                    statusWhenMissing: l10n.strings.inspectorFolderWillCreate,
                    createIfMissing: true,
                    disableWhenMissing: false
                )

                Divider()

                folderActionRow(
                    title: l10n.strings.inspectorCustomTexturesFolder,
                    path: viewModel.pathsInfo.customTexturesPath,
                    exists: viewModel.pathsInfo.customTexturesExists,
                    statusWhenMissing: l10n.strings.inspectorFolderWillCreate,
                    createIfMissing: true,
                    disableWhenMissing: false
                )
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func folderActionRow(
        title: String,
        path: String,
        exists: Bool,
        statusWhenMissing: String,
        createIfMissing: Bool,
        disableWhenMissing: Bool
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.callout.weight(.medium))
                    Text(exists ? l10n.strings.inspectorFolderExists : statusWhenMissing)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            (exists ? Color.green : Color.secondary).opacity(0.14),
                            in: Capsule()
                        )
                        .foregroundStyle(exists ? .green : .secondary)
                }

                Text(path)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            Button(l10n.strings.inspectorOpenFolder) {
                viewModel.openDirectory(path, createIfMissing: createIfMissing)
            }
            .controlSize(.small)
            .disabled(path.isEmpty || (disableWhenMissing && !exists))
        }
    }

    private var shaderCacheSection: some View {
        GroupBox(l10n.strings.inspectorShaderCacheSection) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        if viewModel.pathsInfo.shaderCacheFileCount > 0 {
                            Text(
                                l10n.cacheFilesSummary(
                                    bytes: viewModel.pathsInfo.shaderCacheBytes,
                                    count: viewModel.pathsInfo.shaderCacheFileCount
                                )
                            )
                            .font(.callout.weight(.medium))
                        } else {
                            Text(l10n.strings.inspectorNoCache)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.secondary)
                        }

                        Text(viewModel.pathsInfo.shaderCacheDirectory)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 8)

                    Button(l10n.strings.inspectorClearShaderCache, role: .destructive) {
                        viewModel.isShowingClearCacheAlert = true
                    }
                    .controlSize(.small)
                    .disabled(viewModel.pathsInfo.shaderCacheFileCount == 0 || isCurrentlyPlaying)
                }

                if isCurrentlyPlaying {
                    Text(l10n.strings.inspectorClearCacheDisabledRunning)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let deletedCount = viewModel.deletedCacheFileCount {
                    Text(l10n.cacheClearedBanner(count: deletedCount))
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var homebrewNoticeSection: some View {
        GroupBox(l10n.strings.inspectorManagementSection) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                    .font(.title3)
                Text(l10n.strings.inspectorHomebrewOverviewNotice)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Tab 2: Per-Game Settings

    private var settingsTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            if game.titleID == 0 {
                GroupBox {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "slider.horizontal.3")
                            .foregroundStyle(.secondary)
                            .font(.title3)
                        Text(l10n.strings.inspectorHomebrewSettingsNotice)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                overridesHeaderBar

                if isCurrentlyPlaying {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(.blue)
                        Text(l10n.strings.inspectorLiveSettingsBanner)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                displayOverridesSection
                graphicsOverridesSection
                if effectiveGraphicsAPI != 2 {
                    shaderOverrides
                    stereoOverrides
                    textureOverrides
                }
                systemOverridesSection
                processorAndAudioOverrides
            }
        }
    }

    private func profileError() {
        let alert = NSAlert()
        alert.messageText = tr("Profil konnte nicht übertragen werden", "Could not transfer profile")
        alert.informativeText = tr("Prüfe die Datei und die Zugriffsrechte. SORA erwartet ein gültiges Spielprofil im JSON-Format.",
                                   "Check the file and permissions. SORA expects a valid game profile in JSON format.")
        alert.runModal()
    }

    private func apply(_ profile: TitleSettingsFile) {
        guard profile.valid else { profileError(); return }
        let alert = NSAlert()
        alert.messageText = tr("Spielprofil ersetzen?", "Replace game profile?")
        alert.informativeText = headerTitle + "\n" + tr(
            "Übernimmt die Einstellungen einschließlich Bildfiltern. Nicht gesetzte Optionen folgen wieder den globalen Werten. Spielstände, Steuerungszuordnung und installierte Inhalte bleiben erhalten.",
            "Applies the settings including visual effects. Unset options return to global values. Saves, control mappings and installed content are kept.")
        alert.addButton(withTitle: l10n.strings.cancel)
        alert.addButton(withTitle: tr("Übernehmen", "Apply"))
        if alert.runModal() == .alertSecondButtonReturn && !gameSession.isPlaying { profile.apply(to: viewModel) }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard attributes.isRegularFile == true, attributes.isSymbolicLink != true else { profileError(); return }
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            guard let data = try file.read(upToCount: 65537), data.count <= 65536 else { profileError(); return }
            apply(try JSONDecoder().decode(TitleSettingsFile.self, from: data))
        } catch { profileError() }
    }

    private func exportSettings() {
        let file = TitleSettingsFile(game.titleID)
        guard file.valid else { profileError(); return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "SORA-" + headerTitle.replacingOccurrences(of: "/", with: "-") + ".json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(file).write(to: url, options: .atomic)
        } catch { profileError() }
    }

    private var profileMenu: some View {
        Menu {
            Button(tr("Profil exportieren …", "Export profile…"), action: exportSettings)
            Button(tr("Profil importieren …", "Import profile…"), action: importSettings)
            Menu(tr("Von Spiel übernehmen", "Copy from game")) {
                ForEach(games.filter { $0.titleID != 0 && $0.titleID != game.titleID }, id: \.path) { other in
                    Button(other.title + " · " + String(format: "%08llX", other.titleID & 0xFFFFFFFF)) {
                        apply(TitleSettingsFile(other.titleID))
                    }
                }
            }.disabled(!games.contains { $0.titleID != 0 && $0.titleID != game.titleID })
        } label: { Label(tr("Profil", "Profile"), systemImage: "doc.on.doc") }
        .fixedSize().controlSize(.small).disabled(gameSession.isPlaying)
    }

    private var overridesHeaderBar: some View {
        HStack {
            HStack(spacing: 6) {
                Circle()
                    .fill(viewModel.hasAnyOverride ? Color.accentColor : Color.secondary.opacity(0.4))
                    .frame(width: 8, height: 8)
                Text(
                    viewModel.hasAnyOverride
                        ? l10n.strings.inspectorUsingCustomOverrides
                        : l10n.strings.inspectorFollowingGlobal
                )
                .font(.callout.weight(.medium))
            }

            Spacer()

            profileMenu
            Button(l10n.strings.inspectorResetAllToGlobal) {
                let alert = NSAlert()
                alert.messageText = tr("Globale Einstellungen übernehmen?", "Restore global settings?")
                alert.informativeText = headerTitle + "\n" + tr(
                    "Alle Einstellungen dieser Titel-ID werden zurückgesetzt. Installierte Dateien bleiben erhalten.",
                    "Resets all overrides for this title ID. Installed files are kept.")
                alert.addButton(withTitle: l10n.strings.cancel)
                alert.addButton(withTitle: tr("Zurücksetzen", "Reset")).hasDestructiveAction = true
                if alert.runModal() == .alertSecondButtonReturn { viewModel.resetAllOverrides() }
            }
            .controlSize(.small)
            .disabled(!viewModel.hasAnyOverride && UserDefaults.standard.object(forKey:"sora.post." + String(game.titleID)) == nil)
        }
    }

    private var graphicsOverridesSection: some View {
        GroupBox(l10n.strings.inspectorGroupGraphics) {
            VStack(spacing: 10) {
                overrideIntPicker(
                    title: l10n.strings.settingsGraphicsAPI,
                    globalLabel: settingsStore.graphicsAPILabel,
                    current: viewModel.overrides.graphicsAPI,
                    choices: [(0, "Metal"), (1, "Vulkan"), (2, "Software")]
                ) { $0.graphicsAPI = $1 }

                Divider()

                overrideIntPicker(
                    title: l10n.strings.inspectorResolution,
                    globalLabel: settingsStore.resolutionStatusLabel,
                    current: viewModel.overrides.resolutionFactor,
                    choices: [(0, l10n.strings.auto)] + SoraInternalScale.factors.map {
                        ($0, "\($0)× (\(400 * $0)×\(240 * $0))")
                    }
                ) { $0.resolutionFactor = $1 }
                .disabled(effectiveGraphicsAPI == 2)
                if effectiveGraphicsAPI != 2 {
                    SoraScaleNotice(factor: viewModel.overrides.resolutionFactor?.intValue ?? settingsStore.resolutionFactor)
                }

                if effectiveGraphicsAPI == 0 {
                    Divider()

                    Button {
                        showEnhancements = true
                    } label: {
                        Label(tr("Bildfilter und Grafikprofile", "Effects and graphics presets"), systemImage:"wand.and.stars")
                    }
                    .sheet(isPresented:$showEnhancements) {
                        VStack {
                            HStack {
                                Text(headerTitle).font(.headline).lineLimit(1)
                                Spacer()
                                Button(tr("Fertig","Done")) { showEnhancements = false }.keyboardShortcut(.defaultAction)
                            }.padding()
                            Form {
                                SoraEnhancements(settings:settingsStore,title:game.titleID,overrides:viewModel.overrides,
                                                 save:{ viewModel.updateOverride($0) })
                            }.formStyle(.grouped)
                        }.frame(minWidth:520,idealWidth:580,minHeight:480,idealHeight:640)
                    }
                    Divider()
                    overrideBoolPicker(
                        title: l10n.strings.inspectorMetalFXUpscaling,
                        globalValue: settingsStore.enableMetalFXUpscaling,
                        current: viewModel.overrides.enableMetalFXUpscaling
                    ) { $0.enableMetalFXUpscaling = $1 }

                    Divider()

                    overrideBoolPicker(
                        title: l10n.strings.inspectorMetalFXFrameInterpolation,
                        globalValue: settingsStore.enableMetalFXFrameInterpolation,
                        current: viewModel.overrides.enableMetalFXFrameInterpolation
                    ) { $0.enableMetalFXFrameInterpolation = $1 }

                    Divider()

                    overrideBoolPicker(
                        title: l10n.strings.inspectorAsyncShadersMetal,
                        globalValue: settingsStore.metalAsyncShaderCompilation,
                        current: viewModel.overrides.metalAsyncShaderCompilation
                    ) { $0.metalAsyncShaderCompilation = $1 }
                } else if effectiveGraphicsAPI == 1 {
                    Divider()

                    overrideBoolPicker(
                        title: l10n.strings.inspectorAsyncShadersVulkan,
                        globalValue: settingsStore.vulkanAsyncShaderCompilation,
                        current: viewModel.overrides.vulkanAsyncShaderCompilation
                    ) { $0.vulkanAsyncShaderCompilation = $1 }
                }

                Divider()

                overrideIntPicker(
                    title: l10n.strings.settingsAnisotropicFiltering,
                    globalLabel: anisotropicLabel(for: settingsStore.anisotropicFiltering),
                    current: viewModel.overrides.anisotropicFiltering,
                    choices: [(0, "Auto (1×)"), (1, "2×"), (2, "4×"), (3, "8×"), (4, "16×")]
                ) { $0.anisotropicFiltering = $1 }
                .disabled(effectiveGraphicsAPI != 0)

                Divider()

                overrideBoolPicker(
                    title: l10n.strings.inspectorDiskShaderCache,
                    globalValue: settingsStore.useDiskShaderCache,
                    current: viewModel.overrides.useDiskShaderCache
                ) { $0.useDiskShaderCache = $1 }
                .disabled(effectiveGraphicsAPI == 2)

                Divider()

                overrideBoolPicker(
                    title: "VSync",
                    globalValue: settingsStore.useVSync,
                    current: viewModel.overrides.useVSync
                ) { $0.useVSync = $1 }

            }
            .padding(6)
        }
    }

    private func profileSwitch(_ title: String, _ key: ReferenceWritableKeyPath<FujiPerGameOverrides, NSNumber?>,
                               _ preference: String, inverted: Bool = false) -> some View {
        overrideBoolPicker(
            title: title,
            globalValue: UserDefaults.standard.bool(forKey: preference) != inverted,
            current: viewModel.overrides[keyPath: key]
        ) { $0[keyPath: key] = $1 }
    }

    private var stereoOverrides: some View {
        let defaults = UserDefaults.standard
        let modes = SoraGraphicsView.modes(l10n.resolvedLanguage == .german)
        let global = min(max(defaults.integer(forKey: "sora.stereo"), 0), 6)
        let depth = (defaults.object(forKey: "sora.depth") as? Int) ?? 50
        let mode = viewModel.overrides.stereoMode?.intValue ?? global
        return GroupBox(tr("Stereoskopie", "Stereoscopy")) {
            VStack(spacing: 10) {
                overrideIntPicker(title: tr("Bildmodus", "Output mode"), globalLabel: modes[global],
                    current: viewModel.overrides.stereoMode,
                    choices: modes.indices.map { ($0, modes[$0]) }) { $0.stereoMode = $1 }
                if mode != 0 {
                    overrideIntPicker(title: tr("3D-Tiefe", "3D depth"), globalLabel: "\(depth) %",
                        current: viewModel.overrides.stereoDepth,
                        choices: stride(from: 0, through: 100, by: 5).map { ($0, "\($0) %") }) { $0.stereoDepth = $1 }
                    if mode != 6 {
                        profileSwitch(tr("Augen vertauschen", "Swap eyes"), \.swapEyes, "sora.swapEyes")
                    }
                    Text(tr("Das rechte Auge bleibt aktiv.", "Right-eye rendering stays enabled."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(6)
        }
    }

    private var shaderOverrides: some View {
        GroupBox(tr("Shader · ab dem nächsten Start", "Shaders · next launch")) {
            VStack(spacing: 10) {
                profileSwitch(tr("Hardware-Shader", "Hardware shaders"), \.hardwareShaders,
                              "SoraDisableHWShader", inverted: true)
                Divider()
                profileSwitch("Shader JIT", \.shaderJIT, "SoraDisableShaderJIT", inverted: true)
                Divider()
                profileSwitch(tr("Präzise Multiplikation", "Accurate multiplication"), \.accurateMultiply,
                              "SoraDisableAccurateMul", inverted: true)
                Divider()
                profileSwitch(tr("Rechtes Auge überspringen", "Skip right-eye rendering"), \.skipRightEye,
                              "SoraSkipRightEye")
                Text(tr("Bei Grafikfehlern Hardware-Shader testweise deaktivieren. Einzelne Titel können präzise Multiplikation erzwingen.",
                        "For rendering issues, try disabling hardware shaders. Some titles force accurate multiplication."))
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(6)
        }
    }

    private var textureOverrides: some View {
        let filters = SoraEnhancements.filterNames(german: l10n.resolvedLanguage == .german)
        let sampling = [tr("Spielvorgabe", "Game controlled"), tr("Nächster Nachbar", "Nearest"), "Linear"]
        let defaults = UserDefaults.standard
        let filter = min(max(defaults.integer(forKey: "SoraTextureFilter"), 0), filters.count - 1)
        let sample = min(max(defaults.integer(forKey: "SoraTextureSampling"), 0), 2)
        return GroupBox(tr("Texturen · ab dem nächsten Start", "Textures · next launch")) {
            VStack(spacing: 10) {
                overrideIntPicker(title: tr("Texturfilter", "Texture filter"), globalLabel: filters[filter],
                                  current: viewModel.overrides.textureFilter,
                                  choices: filters.indices.filter { $0 <= 5 || effectiveGraphicsAPI == 0 }.map { ($0, filters[$0]) }) { $0.textureFilter = $1 }
                Divider()
                overrideIntPicker(title: tr("Texturabtastung", "Texture sampling"), globalLabel: sampling[sample],
                                  current: viewModel.overrides.textureSampling,
                                  choices: sampling.indices.map { ($0, sampling[$0]) }) { $0.textureSampling = $1 }
                Divider()
                profileSwitch(tr("Bildausgabe glätten", "Smooth display scaling"), \.smoothScaling,
                              "SoraNearestDisplay", inverted: true)
                Divider()
                overrideBoolPicker(title: l10n.strings.inspectorCustomTextures,
                                   globalValue: false, current: viewModel.overrides.useCustomTextures
                ) { $0.useCustomTextures = $1 }
                if viewModel.overrides.useCustomTextures?.boolValue == true {
                    profileSwitch(tr("Texturen vorladen", "Preload textures"), \.preloadTextures, "SoraPreloadTextures")
                    if !(viewModel.overrides.preloadTextures?.boolValue ?? defaults.bool(forKey: "SoraPreloadTextures")) {
                        profileSwitch(tr("Asynchron laden", "Load asynchronously"), \.asyncTextures,
                                      "SoraSyncTextures", inverted: true)
                    }
                }
                Divider()
                profileSwitch(tr("Texturen als PNG exportieren", "Dump textures to PNG"), \.dumpTextures, "SoraDumpTextures")
                Text(tr("Filter benötigen eine erhöhte interne Auflösung. Der PNG-Export kann viel Speicherplatz belegen.",
                        "Filters need a higher internal resolution. PNG exports can consume substantial disk space."))
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(6)
        }
    }

    private var largeScreenOptions: some View {
        let positions = l10n.resolvedLanguage == .german
            ? ["Oben rechts", "Mitte rechts", "Unten rechts", "Oben links", "Mitte links", "Unten links", "Darüber", "Darunter"]
            : ["Top right", "Middle right", "Bottom right", "Top left", "Middle left", "Bottom left", "Above", "Below"]
        let ratio = UserDefaults.standard.integer(forKey: "sora.ratio")
        return VStack(spacing: 10) {
            overrideIntPicker(title: l10n.sora("layoutRatio"),
                              globalLabel: "\((1...16).contains(ratio) ? ratio : 4)×",
                              current: viewModel.overrides.screenRatio,
                              choices: (1...16).map { ($0, "\($0)×") }) { $0.screenRatio = $1 }
            overrideIntPicker(title: tr("Kleiner Bildschirm", "Small screen position"),
                              globalLabel: positions[2], current: viewModel.overrides.smallScreenPosition,
                              choices: positions.indices.map { ($0, positions[$0]) }) { $0.smallScreenPosition = $1 }
        }
    }

    private var gapControl: some View {
        let global = min(max(UserDefaults.standard.integer(forKey: "sora.gap"), 0), 100)
        let custom = viewModel.overrides.screenGap?.intValue
        return HStack {
            Text(l10n.sora("layoutGap"))
            Spacer()
            if let custom {
                Stepper("\(custom) px", value: Binding(
                    get: { custom }, set: { value in viewModel.updateOverride { $0.screenGap = NSNumber(value: value) } }
                ), in: 0...100)
                .fixedSize()
                Button("Global") { viewModel.updateOverride { $0.screenGap = nil } }
            } else {
                Text(l10n.globalOption("\(global) px")).foregroundStyle(.secondary)
                Button(l10n.strings.inspectorCustomValue) {
                    viewModel.updateOverride { $0.screenGap = NSNumber(value: global) }
                }
            }
        }
        .controlSize(.small)
    }

    private var displayOverridesSection: some View {
        GroupBox(l10n.strings.inspectorGroupDisplay) {
            VStack(spacing: 10) {
                overrideIntPicker(
                    title: l10n.strings.settingsScreenLayout,
                    globalLabel: l10n.layoutTitle(for: settingsStore.layoutOption),
                    current: viewModel.overrides.layoutOption,
                    choices: SettingsStore.layoutChoices.map { ($0.id, $0.title(using: l10n)) }
                ) { $0.layoutOption = $1 }

                Divider()

                overrideBoolPicker(
                    title: l10n.strings.settingsSwapScreens,
                    globalValue: settingsStore.swapScreen,
                    current: viewModel.overrides.swapScreen
                ) { $0.swapScreen = $1 }
                Divider()
                profileSwitch(l10n.sora("rotate"), \.rotateScreens, "sora.rotate")
                profileSwitch(l10n.sora("integer"), \.integerScaling, "sora.integerScaling")
                if [0, 2, 3].contains(effectiveLayout) {
                    Divider()
                    gapControl
                }
                if effectiveLayout == 2 {
                    largeScreenOptions
                }
            }
            .padding(6)
        }
    }

    private var processorAndAudioOverrides: some View {
        let savedClock = UserDefaults.standard.integer(forKey: "sora.cpu")
        let globalClock = (5...400).contains(savedClock) ? savedClock : 100
        return GroupBox(tr("CPU und Audio", "CPU and audio")) {
            VStack(spacing: 10) {
                profileSwitch(l10n.sora("jit"), \.cpuJIT, "sora.interpreter", inverted: true)
                overrideIntPicker(title: l10n.sora("clock"), globalLabel: "\(globalClock) %",
                    current: viewModel.overrides.cpuClock,
                    choices: stride(from: 5, through: 400, by: 5).map { ($0, "\($0) %") }) { $0.cpuClock = $1 }
                Text(l10n.sora("cpuWarning")).font(.caption).foregroundStyle(.secondary)
                Divider()
                overrideBoolPicker(title: l10n.strings.settingsAudioStretchTitle,
                    globalValue: settingsStore.enableAudioStretching,
                    current: viewModel.overrides.stretchAudio) { $0.stretchAudio = $1 }
                overrideIntPicker(title: tr("Anteil der Gesamtlautstärke", "Share of master volume"),
                    globalLabel: "100 %", current: viewModel.overrides.volumeScale,
                    choices: stride(from: 0, through: 100, by: 5).map { ($0, "\($0) %") }) { $0.volumeScale = $1 }
            }.padding(6)
        }
    }

    private var systemOverridesSection: some View {
        GroupBox(l10n.strings.inspectorGroupSystem) {
            VStack(spacing: 10) {
                overrideBoolPicker(
                    title: l10n.strings.settingsNew3DSMode,
                    globalValue: settingsStore.isNew3DS,
                    current: viewModel.overrides.isNew3DS
                ) { $0.isNew3DS = $1 }

                Divider()

                overrideIntPicker(
                    title: l10n.strings.inspectorRegion,
                    globalLabel: l10n.regionDisplayName(for: settingsStore.regionValue),
                    current: viewModel.overrides.regionValue,
                    choices: [-1, 0, 1, 2, 3, 4, 5, 6].map { ($0, l10n.regionDisplayName(for: $0)) }
                ) { $0.regionValue = $1 }

                Divider()

                overrideBoolPicker(
                    title: l10n.strings.inspectorFrameLimitEnabled,
                    globalValue: settingsStore.useFrameLimit,
                    current: viewModel.overrides.useFrameLimit
                ) { $0.useFrameLimit = $1 }

                Divider()

                if viewModel.overrides.useFrameLimit?.boolValue ?? settingsStore.useFrameLimit {
                    frameLimitPercentControl
                } else {
                    Text(l10n.resolvedLanguage == .german ? "Geschwindigkeit unbegrenzt" : "Unlimited speed")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(6)
        }
    }

    private var frameLimitPercentControl: some View {
        let isOverridden = viewModel.overrides.frameLimitPercent != nil
        let globalPercent = Int(settingsStore.frameLimitPercent.rounded())
        let effectivePercent = viewModel.overrides.frameLimitPercent?.intValue ?? globalPercent

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(l10n.strings.inspectorFrameLimitPercent)
                    .font(.callout)
                Spacer()
                Picker(
                    "",
                    selection: Binding<Int>(
                        get: { isOverridden ? 1 : 0 },
                        set: { mode in
                            viewModel.updateOverride { target in
                                if mode == 0 {
                                    target.frameLimitPercent = nil
                                } else if target.frameLimitPercent == nil {
                                    target.frameLimitPercent = NSNumber(value: globalPercent)
                                }
                            }
                        }
                    )
                ) {
                    Text(l10n.globalOption("\(globalPercent) %")).tag(0)
                    Text(l10n.strings.inspectorCustomValue).tag(1)
                }
                .labelsHidden()
                .frame(width: 210)
            }

            if isOverridden {
                HStack(spacing: 10) {
                    Slider(
                        value: Binding<Double>(
                            get: { Double(effectivePercent) },
                            set: { newValue in
                                let clamped = min(max(Int(newValue.rounded()), 10), 2000)
                                viewModel.updateOverride { target in
                                    target.frameLimitPercent = NSNumber(value: clamped)
                                }
                            }
                        ),
                        in: 10...2000,
                        step: 5
                    )
                    Text("\(effectivePercent) %")
                        .font(.callout.monospacedDigit())
                        .frame(width: 52, alignment: .trailing)
                }
            }
        }
    }

    private func overrideBoolPicker(
        title: String,
        globalValue: Bool,
        current: NSNumber?,
        assign: @escaping (FujiPerGameOverrides, NSNumber?) -> Void
    ) -> some View {
        let globalText = globalValue ? l10n.strings.enabled : l10n.strings.disabled
        return HStack {
            Text(title)
                .font(.callout)
            Spacer()
            Picker(
                "",
                selection: Binding<Int>(
                    get: {
                        guard let current else { return OverrideSentinel.global }
                        return current.boolValue ? 1 : 0
                    },
                    set: { newTag in
                        let value: NSNumber? = (newTag == OverrideSentinel.global)
                            ? nil
                            : NSNumber(value: newTag == 1)
                        viewModel.updateOverride { target in
                            assign(target, value)
                        }
                    }
                )
            ) {
                Text(l10n.globalOption(globalText)).tag(OverrideSentinel.global)
                Text(l10n.strings.enabled).tag(1)
                Text(l10n.strings.disabled).tag(0)
            }
            .labelsHidden()
            .frame(width: 210)
        }
    }

    private func overrideIntPicker(
        title: String,
        globalLabel: String,
        current: NSNumber?,
        choices: [(Int, String)],
        assign: @escaping (FujiPerGameOverrides, NSNumber?) -> Void
    ) -> some View {
        HStack {
            Text(title)
                .font(.callout)
            Spacer()
            Picker(
                "",
                selection: Binding<Int>(
                    get: { current?.intValue ?? OverrideSentinel.global },
                    set: { newTag in
                        let value: NSNumber? = (newTag == OverrideSentinel.global)
                            ? nil
                            : NSNumber(value: newTag)
                        viewModel.updateOverride { target in
                            assign(target, value)
                        }
                    }
                )
            ) {
                Text(l10n.globalOption(globalLabel)).tag(OverrideSentinel.global)
                ForEach(choices, id: \.0) { choice in
                    Text(choice.1).tag(choice.0)
                }
            }
            .labelsHidden()
            .frame(width: 210)
        }
    }

    // MARK: - Read-only save state inventory

    private var savedStatesTab: some View {
        let slots = (Array(1...10) + [13]).filter { slot in
            let url = SoraStates.url(game.titleID, slot)
            let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            return info?.isRegularFile == true && info?.isSymbolicLink != true
        }
        return LazyVStack(alignment: .leading, spacing: 12) {
            Label(tr("Zum Laden das Spiel starten, ⇧⌘S drücken und beim gewünschten Platz „Laden“ wählen.",
                     "To restore a state, launch this game, press ⇧⌘S and choose Load next to the desired slot."),
                  systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if slots.isEmpty {
                ContentUnavailableView(
                    tr("Keine Speicherzustände", "No save states"),
                    systemImage: "clock.arrow.circlepath",
                    description: Text(tr("Spielinterne Speicherstände werden separat verwaltet.",
                                         "In-game saves are managed separately.")))
            }
            ForEach(slots, id: \.self) { slot in
                Divider()
                savedStateRow(slot)
            }
        }
    }

    private func savedStateRow(_ slot: Int) -> some View {
        let url = SoraStates.url(game.titleID, slot)
        let key = SoraStates.metadata(game.titleID, slot)
        let info = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let preview = url.appendingPathExtension("png")
        let defaults = UserDefaults.standard
        let name = defaults.string(forKey: key + ".name") ?? ""
        let note = defaults.string(forKey: key + ".note") ?? ""
        return HStack(spacing: 12) {
            Group {
                if (try? preview.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                   let image = NSImage(contentsOf: preview) {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .frame(width: 84, height: 72)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(slot == 13 ? "Auto" : tr("Platz ", "Slot ") + String(slot)).monospacedDigit()
                    if defaults.bool(forKey: key + ".pin") {
                        Image(systemName: "pin.fill").help(tr("Schreibgeschützt", "Pinned"))
                    }
                    if !name.isEmpty {
                        Text(name).fontWeight(.semibold).lineLimit(1).help(name)
                    }
                }
                if !note.isEmpty { Text(note).font(.callout).textSelection(.enabled) }
                HStack {
                    if let date = info?.contentModificationDate {
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let bytes = info?.fileSize {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                    }
                }.font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } label: {
                Label(l10n.strings.revealInFinder, systemImage: "folder").labelStyle(.iconOnly)
            }
            .help(l10n.strings.revealInFinder)
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            if game.titleID != 0 && viewModel.selectedTab != .states {
                Text(l10n.strings.inspectorAutoSaveFooter)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button { viewModel.revealROMInFinder() } label: {
                Label(tr("Im Finder zeigen", "Show in Finder"), systemImage: "folder")
            }.labelStyle(.iconOnly).help(tr("Im Finder zeigen", "Show in Finder"))
            if !gameSession.isPlaying && game.isApplication {
                Button {
                    dismiss()
                    gameSession.switchGame(to: game)
                } label: {
                    Label(tr("Spielen", "Play"), systemImage: "play.fill")
                }.disabled(gameSession.isSwitching || !FileManager.default.fileExists(atPath: game.path))
            }
            Button(l10n.strings.done) {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
    }

    // MARK: - Helpers

    private func anisotropicLabel(for value: Int) -> String {
        switch value {
        case 1: return "2×"
        case 2: return "4×"
        case 3: return "8×"
        case 4: return "16×"
        default: return "Auto (1×)"
        }
    }
}

private struct MappingPicker: View {
    let titleID: UInt64
    let german: Bool
    @AppStorage("sora.input.profiles.v1") private var data = Data()
    @ViewState private var selected = ""
    var body: some View {
        let key = String(format: "sora.mapping.%016llX", titleID)
        let names = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?.keys.sorted() ?? []
        Picker(german ? "Tastenprofil" : "Input mapping", selection: $selected) {
            Text(german ? "Global" : "Global").tag("")
            ForEach(names, id: \.self) { Text(verbatim: $0).tag($0) }
        }
        .onAppear {
            let saved = UserDefaults.standard.string(forKey: key) ?? ""
            selected = names.contains(saved) ? saved : ""
        }
        .onChange(of: selected) { _, value in UserDefaults.standard.set(value, forKey: key) }
    }
}
