// Copyright 2026 Citra Emulator Project / Azahar Emulator Project
// Licensed under GPLv2 or any later version
// Refer to the misc/licenses/gplv2.txt file included.

import AppKit
import Combine
import ImageIO
import GameController
import SwiftUI
import UniformTypeIdentifiers

extension FujiGameMetadata: @unchecked Sendable {}

private let packageExtensions = ["cia", "zcia"]

private func isPackagePath(_ path: String) -> Bool {
    (packageExtensions + ["bcia"]).contains((path as NSString).pathExtension.lowercased())
}

enum LibraryViewMode: String, CaseIterable, Identifiable {
    case list
    case grid

    var id: String { rawValue }
}

enum LibrarySortOrder: String, CaseIterable, Identifiable {
    case title = "Name"
    case region = "Region"
    case size = "Size"

    var id: String { rawValue }
}

@MainActor
final class LibraryStore: ObservableObject {
    private static let directoriesKey = "fuji.library.romDirectories"
    private static let didImportQtKey = "fuji.library.didAttemptQtConfigImport"
    private static let includeInstalledKey = "fuji.library.includeInstalled"
    private static let viewModeKey = "fuji.library.viewMode"

    @Published var romDirectories: [String]
    @Published var includeInstalled: Bool {
        didSet {
            guard isInitialized else { return }
            UserDefaults.standard.set(includeInstalled, forKey: Self.includeInstalledKey)
            if oldValue != includeInstalled {
                refresh()
            }
        }
    }
    @Published var viewMode: LibraryViewMode {
        didSet {
            guard isInitialized else { return }
            UserDefaults.standard.set(viewMode.rawValue, forKey: Self.viewModeKey)
        }
    }
    @Published private(set) var games: [FujiGameMetadata] = []
    @Published private(set) var isScanning = false
    @Published var searchText = ""
    @Published var sortOrder: LibrarySortOrder = .title
    @Published private(set) var overriddenTitleIDs: Set<UInt64> = []

    private var iconCache: [String: NSImage] = [:]
    private var isInitialized = false

    init() {
        let defaults = UserDefaults.standard
        romDirectories = defaults.stringArray(forKey: Self.directoriesKey) ?? []

        if defaults.object(forKey: Self.includeInstalledKey) == nil {
            self.includeInstalled = true
        } else {
            self.includeInstalled = defaults.bool(forKey: Self.includeInstalledKey)
        }

        if let rawMode = defaults.string(forKey: Self.viewModeKey),
           let parsedMode = LibraryViewMode(rawValue: rawMode) {
            self.viewMode = parsedMode
        } else {
            self.viewMode = .grid
        }

        self.isInitialized = true
    }

    var needsWelcome: Bool {
        if SoraLaunch.singleGame { return false }
        let defaults = UserDefaults.standard
        return !defaults.bool(forKey: Self.didImportQtKey) && romDirectories.isEmpty &&
               defaults.object(forKey: "sora.knownROMs") == nil &&
               defaults.object(forKey: "sora.post.0") == nil
    }

    func finishWelcome() {
        UserDefaults.standard.set(true, forKey: Self.didImportQtKey)
    }

    @discardableResult
    func offerFolderImport() -> Bool {
        if SoraLaunch.singleGame { return false }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.didImportQtKey), romDirectories.isEmpty else { return false }
        defaults.set(true, forKey: Self.didImportQtKey)
        let fuji = defaults.persistentDomain(forName: "io.github.azahar-fuji.native")
        let paths = Set((fuji?[Self.directoriesKey] as? [String] ?? []) + Self.importQtConfigDirectories())
        guard !paths.isEmpty else { return false }
        let folders = paths.sorted().filter {
            var dir: ObjCBool = false
            return $0.hasPrefix("/") && FileManager.default.fileExists(atPath: $0, isDirectory: &dir) && dir.boolValue
        }
        let de = LocalizationStore.shared.resolvedLanguage == .german
        let alert = NSAlert()
        alert.messageText = de ? "Spielordner aus Fuji oder Azahar übernehmen?" : "Use game folders from Fuji or Azahar?"
        let skipped = paths.count - folders.count
        alert.informativeText = (de
            ? "Nur Verweise, keine Kopien. Nicht erreichbar: \(skipped)"
            : "Only folder references will be added. Unavailable: \(skipped)") + "\n\n" + folders.joined(separator: "\n")
        if !folders.isEmpty { alert.addButton(withTitle: de ? "Übernehmen (\(folders.count))" : "Add (\(folders.count))") }
        alert.addButton(withTitle: de ? "Leer starten" : "Start empty")
        if alert.runModal() == .alertFirstButtonReturn && !folders.isEmpty {
            addDirectories(folders.map { URL(fileURLWithPath: $0, isDirectory: true) })
        }
        return true
    }

    @Published var section: LibrarySection? = .home
    @Published var collections = UserDefaults.standard.dictionary(forKey: "sora.collections") as? [String:[String]] ?? [:] {
        didSet { UserDefaults.standard.set(collections, forKey: "sora.collections") }
    }
    @Published var collection = ""
    @Published var statusFilter = ""
    @Published var statuses = UserDefaults.standard.dictionary(forKey: "sora.status") as? [String:String] ?? [:] {
        didSet { UserDefaults.standard.set(statuses, forKey: "sora.status") }
    }
    @Published private(set) var added = UserDefaults.standard.dictionary(forKey: "sora.added") as? [String:Double] ?? [:]

    private var currentRun: LibraryRun?
    fileprivate var history = (try? JSONDecoder().decode([LibraryRun].self, from: UserDefaults.standard.data(forKey: "sora.runs") ?? Data())) ?? []

    private func persistRun() {
        guard let run = currentRun else { return }
        if history.first?.id == run.id { history[0] = run }
        else { history.insert(run, at: 0) }
        history = Array(history.prefix(500))
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: "sora.runs")
        }
    }
    @Published private(set) var favorites = Set(UserDefaults.standard.stringArray(forKey: "sora.favorites") ?? [])
    @Published private(set) var sharedIDs = Set<UInt64>()
    @Published private(set) var unavailable = [String]()
    private var sessionSubscription: AnyCancellable?
    private var clockSubscription: AnyCancellable?
    private var lastTick = 0.0
    private var countedKey: String?

    func follow(_ session: GameSessionStore) {
        guard sessionSubscription == nil else { return }
        sessionSubscription = session.$activeGame.sink { [weak self, weak session] game in
            guard let self else { return }
            self.persistRun()
            self.currentRun = nil
            self.clockSubscription = nil
            self.countedKey = nil
            guard let game else { return }
            self.lastTick = ProcessInfo.processInfo.systemUptime
            self.clockSubscription = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
                .sink { [weak self, weak session] _ in
                    guard let self, let session else { return }
                    let now = ProcessInfo.processInfo.systemUptime
                    let elapsed = now - self.lastTick
                    self.lastTick = now
                    guard elapsed > 0, elapsed < 2.5, NSApp.isActive, !session.isPaused,
                          session.activeGame?.path == game.path, FujiCoreController.shared().isRunning() else {
                        self.countedKey = nil
                        return
                    }
                    let key = game.libraryKey
                    let defaults = UserDefaults.standard
                    if self.countedKey == key {
                        defaults.set(game.playSeconds + elapsed, forKey: "sora.play." + key)
                        if self.currentRun == nil {
                            self.currentRun = LibraryRun(id: UUID(), title: game.title, date: Date(), seconds: 0)
                            defaults.set(game.sessionCount + 1, forKey: "sora.sessions." + key)
                        }
                        self.currentRun?.seconds += elapsed
                        if Int(self.currentRun?.seconds ?? 0) % 30 == 1 { self.persistRun() }
                    }
                    self.countedKey = key
                    defaults.set(Date().timeIntervalSince1970, forKey: "sora.last." + key)
                }
        }
    }

    func dismissUnavailable() {
        unavailable = []
        UserDefaults.standard.set(games.filter { !$0.isInstalled }.map(\.path), forKey: "sora.knownROMs")
    }

    func toggleFavorite(_ game: FujiGameMetadata) {
        if !favorites.insert(game.libraryKey).inserted { favorites.remove(game.libraryKey) }
        UserDefaults.standard.set(Array(favorites), forKey: "sora.favorites")
    }

    func refresh() {
        if SoraLaunch.singleGame { return }
        if isScanning || FujiCoreController.shared().isRunning() {
            return
        }
        isScanning = true
        let dirs = romDirectories
        let installed = includeInstalled

        FujiCoreController.shared().scanDirectories(dirs, includeInstalled: installed) { [weak self] results in
            // The core also scans installers for metadata. Only runnable entries
            // belong in the library, including the installed copy of a base CIA.
            let scanned = results.filter { game in
                let category = game.titleID >> 32
                return !isPackagePath(game.path) && category != 0x0004000e && category != 0x0004008c
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if dirs != self.romDirectories || installed != self.includeInstalled {
                    self.isScanning = false
                    self.refresh()
                    return
                }
                let defaults = UserDefaults.standard
                let known = defaults.stringArray(forKey: "sora.knownROMs") ?? []
                let current = Set(scanned.filter { !$0.isInstalled }.map(\.path))
                self.unavailable = known.filter { path in
                    !isPackagePath(path) && !current.contains(path) && dirs.contains { path.hasPrefix($0 + "/") }
                }
                defaults.set(Array(current.union(self.unavailable)), forKey: "sora.knownROMs")
                let grouped = Dictionary(grouping: scanned, by: \.titleID)
                self.sharedIDs = Set(grouped.filter { $0.key != 0 && $0.value.count > 1 }.keys)
                let stamp = Date().timeIntervalSince1970
                var dates = self.added
                for game in scanned where dates[game.libraryKey] == nil { dates[game.libraryKey] = stamp }
                if dates != self.added { self.added = dates }
                self.games = scanned
                self.refreshPerGameOverrideFlags()
                self.rebuildIconCache(for: scanned)
                self.isScanning = false
            }
        }
    }

    func refreshPerGameOverrideFlags() {
        let controller = FujiCoreController.shared()
        var active = Set<UInt64>()
        for game in games where game.titleID != 0 {
            if controller.hasPerGameOverrides(forTitleID: game.titleID) {
                active.insert(game.titleID)
            }
        }
        overriddenTitleIDs = active
    }

    func hasPerGameOverrides(for game: FujiGameMetadata) -> Bool {
        game.titleID != 0 && overriddenTitleIDs.contains(game.titleID)
    }

    func addDirectories(_ urls: [URL]) {
        var added = false
        for url in urls where url.hasDirectoryPath {
            let path = url.standardizedFileURL.path
            if !romDirectories.contains(path) {
                romDirectories.append(path)
                added = true
            }
        }
        if added {
            section = .all
            searchText = ""
            UserDefaults.standard.set(romDirectories, forKey: Self.directoriesKey)
            refresh()
        }
    }

    func removeDirectory(_ path: String) {
        romDirectories.removeAll { $0 == path }
        UserDefaults.standard.set(romDirectories, forKey: Self.directoriesKey)
        refresh()
    }

    func promptAddFolder() {
        let strings = LocalizationStore.shared.strings
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = strings.promptAddFolderButton
        panel.message = strings.promptAddFolderMessage
        if panel.runModal() == .OK {
            addDirectories(panel.urls)
        }
    }

    func promptInstallCIA() {
        let de = LocalizationStore.shared.resolvedLanguage == .german
        let panel = NSOpenPanel()
        panel.title = de ? "CIA installieren" : "Install CIA"
        panel.prompt = de ? "Installieren" : "Install"
        panel.message = de ? "Spiele, Updates oder DLCs auswählen. Vorhandene Inhalte können ersetzt werden."
                           : "Select games, updates or DLC. Existing content may be replaced."
        panel.allowedContentTypes = packageExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        installPackages(panel.urls)
    }

    private func installPackages(_ urls: [URL]) {
        let de = LocalizationStore.shared.resolvedLanguage == .german
        let results = FujiCoreController.shared().installCIA(urls.map { $0.path }, german: de)
        let alert = NSAlert()
        alert.messageText = de ? "CIA-Installation" : "CIA installation"
        alert.informativeText = results.isEmpty
            ? (de ? "Bitte zuerst das Spiel beenden." : "Please stop the game first.")
            : results.joined(separator: "\n")
        alert.runModal()
        section = .all
        searchText = ""
        refresh()
    }

    func acceptDrop(_ urls: [URL], session: GameSessionStore) -> Bool {
        guard !urls.isEmpty, !isScanning, !session.isPlaying, urls.allSatisfy({ $0.isFileURL }) else { return false }
        if urls.allSatisfy({ packageExtensions.contains($0.pathExtension.lowercased()) }) {
            let de = LocalizationStore.shared.resolvedLanguage == .german
            let alert = NSAlert()
            alert.messageText = de ? "Pakete installieren? Inhalte können ersetzt werden." : "Install packages? Existing content may be replaced."
            alert.informativeText = urls.map(\.lastPathComponent).joined(separator: "\n")
            alert.addButton(withTitle: de ? "Abbrechen" : "Cancel")
            alert.addButton(withTitle: de ? "Installieren" : "Install")
            if alert.runModal() == .alertSecondButtonReturn { installPackages(urls) }
            return true
        }
        if urls.allSatisfy({ $0.hasDirectoryPath }) {
            addDirectories(urls)
            return true
        }
        guard urls.count == 1, let url = urls.first,
              ["3ds", "cci", "zcci", "bcci", "cxi", "zcxi", "bcxi", "3dsx", "z3dsx", "elf", "axf"].contains(url.pathExtension.lowercased())
        else { return false }
        session.switchGame(to: FujiCoreController.shared().metadata(forROMPath: url.path))
        return true
    }

    func promptOpenROM(completion: @escaping (FujiGameMetadata) -> Void) {
        let strings = LocalizationStore.shared.strings
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = strings.promptOpenROMButton
        let extensions = ["3ds", "cci", "zcci", "bcci", "cxi", "app", "zcxi", "bcxi", "3dsx", "z3dsx", "elf", "axf"]
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url {
            let game = games.first(where: { $0.path == url.path })
                ?? FujiCoreController.shared().metadata(forROMPath: url.path)
            completion(game)
        }
    }

    func filteredGames() -> [FujiGameMetadata] {
        var list = games
        switch section ?? .all {
        case .all, .home, .added, .states, .screenshots, .activity: break
        case .collections:
            let members = Set(collections[collection] ?? [])
            list = list.filter { members.contains($0.libraryKey) }
        case .installed: list = list.filter { $0.isInstalled }
        case .favorites: list = list.filter { favorites.contains($0.libraryKey) }
        case .recent: list = list.filter { $0.lastPlayed > 0 }
        case .duplicates: list = list.filter { sharedIDs.contains($0.titleID) }
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            list = list.filter {
                $0.title.localizedCaseInsensitiveContains(query) ||
                $0.longTitle.localizedCaseInsensitiveContains(query) ||
                $0.path.localizedCaseInsensitiveContains(query) ||
                $0.publisher.localizedCaseInsensitiveContains(query) ||
                String(format: "%016llX", $0.titleID).localizedCaseInsensitiveContains(query)
            }
        }

        if !statusFilter.isEmpty { list = list.filter { statuses[$0.libraryKey] == statusFilter } }
        if section == .added { return newest(list) }
        if section == .recent { return list.sorted { $0.lastPlayed > $1.lastPlayed } }
        switch sortOrder {
        case .title:
            list.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .region:
            list.sort {
                let cmp = $0.region.localizedCaseInsensitiveCompare($1.region)
                if cmp == .orderedSame {
                    return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                }
                return cmp == .orderedAscending
            }
        case .size:
            list.sort { $0.fileSize > $1.fileSize }
        }

        return list
    }

    func newest(_ list: [FujiGameMetadata]) -> [FujiGameMetadata] {
        list.sorted {
            let a = added[$0.libraryKey] ?? 0
            let b = added[$1.libraryKey] ?? 0
            return a == b ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : a > b
        }
    }

    func iconImage(for game: FujiGameMetadata) -> NSImage? {
        iconCache[game.path]
    }

    private func rebuildIconCache(for items: [FujiGameMetadata]) {
        var updated: [String: NSImage] = [:]
        for item in items {
            if let existing = iconCache[item.path] {
                updated[item.path] = existing
            } else if let rgba = item.iconRGBA, let image = Self.makeNSImage(fromRGBA48: rgba) {
                updated[item.path] = image
            }
        }
        iconCache = updated
    }

    private static func makeNSImage(fromRGBA48 data: Data) -> NSImage? {
        let width = 48
        let height = 48
        guard data.count == width * height * 4 else { return nil }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let cgImage = CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        ) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
    }

    private static func importQtConfigDirectories() -> [String] {
        let baseDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Azahar").path
        let iniURL = URL(fileURLWithPath: baseDir).appendingPathComponent("config/qt-config.ini")
        guard let contents = try? String(contentsOf: iniURL, encoding: .utf8) else {
            return []
        }

        return parseQtConfigGameDirectories(from: contents)
    }

    static func parseQtConfigGameDirectories(from iniContents: String) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        var inUISection = false
        let fileManager = FileManager.default

        iniContents.enumerateLines { rawLine, _ in
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") {
                return
            }
            if line.hasPrefix("[") && line.hasSuffix("]") {
                inUISection = (line == "[UI]")
                return
            }
            guard inUISection, let eqIndex = line.firstIndex(of: "=") else {
                return
            }

            let key = String(line[..<eqIndex]).trimmingCharacters(in: .whitespaces)
            let isGameDirPath =
                (key.hasPrefix("Paths\\gamedirs\\") && key.hasSuffix("\\path")) ||
                (key.hasPrefix("Paths/gamedirs/") && key.hasSuffix("/path"))
            guard isGameDirPath else { return }

            var value = String(line[line.index(after: eqIndex)...]).trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2 {
                value = String(value.dropFirst().dropLast())
                value = value.replacingOccurrences(of: "\\\"", with: "\"")
                value = value.replacingOccurrences(of: "\\\\", with: "\\")
            }

            if value.isEmpty || value == "." || value == "INSTALLED" || value == "SYSTEM" {
                return
            }

            let expanded = (value as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue else {
                return
            }

            let standardized = URL(fileURLWithPath: expanded).standardizedFileURL.path
            if seen.insert(standardized).inserted {
                result.append(standardized)
            }
        }

        return result
    }
}

private struct GameListRowView: View {
    let game: FujiGameMetadata
    let icon: NSImage?
    let isAlternate: Bool
    let isCurrentlyPlaying: Bool
    let hasPerGameOverrides: Bool
    let favorite: Bool
    let onFavorite: () -> Void
    let onLaunch: () -> Void
    let onInspect: (InspectorTab) -> Void
    let onManageFolders: () -> Void

    @ObservedObject private var l10n = LocalizationStore.shared
    @ViewState private var isHovered = false

    var body: some View {
        HStack(spacing: 14) {
            CoverArt(game: game, size: 48) {
                if let icon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .shadow(color: .black.opacity(0.22), radius: 3, y: 1.5)
                } else {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 48, height: 48)
                        .overlay {
                            Image(systemName: "gamecontroller.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(game.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(game.activitySubtitle ?? l10n.listSubtitle(for: game))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            HStack(spacing: 6) {
                Button(action: onFavorite) {
                    Image(systemName: favorite ? "star.fill" : "star")
                        .foregroundStyle(favorite ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help(LibrarySection.favorites.title(l10n.resolvedLanguage == .german))
                if hasPerGameOverrides {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                        .help(l10n.strings.badgeCustomSettingsHelp)
                }
                if let region = l10n.regionBadge(for: game.region) {
                    Text(region)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                        .lineLimit(1)
                }

                Text(l10n.extensionBadge(for: game))
                    .font(.system(size: 11, weight: .medium).monospaced())
                    .foregroundStyle(game.isInstalled ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(
                            game.isInstalled
                                ? Color.accentColor.opacity(0.12)
                                : Color.secondary.opacity(0.10)
                        )
                    )
                    .lineLimit(1)
            }

            Button(action: onLaunch) {
                Image(systemName: isCurrentlyPlaying ? "waveform" : "play.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.accentColor))
            }
            .buttonStyle(.plain)
            .opacity(isHovered || isCurrentlyPlaying ? 1.0 : 0.0)
            .scaleEffect(isHovered || isCurrentlyPlaying ? 1.0 : 0.85)
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .help(l10n.strings.actionPlay)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 60)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(rowBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isCurrentlyPlaying ? Color.accentColor.opacity(0.45) : Color.clear,
                    lineWidth: 1
                )
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture(count: 2, perform: onLaunch)
        .contextMenu {
            GameContextMenu(
                game: game,
                onLaunch: onLaunch,
                onInspect: onInspect,
                onManageFolders: onManageFolders
            )
        }
    }

    private var rowBackground: Color {
        if isCurrentlyPlaying {
            return Color.accentColor.opacity(0.10)
        }
        if isHovered {
            return Color.primary.opacity(0.06)
        }
        return isAlternate ? Color.primary.opacity(0.025) : Color.clear
    }
}

private struct GameTileView: View {
    @AppStorage("sora.coverSize") private var size = 160.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let game: FujiGameMetadata
    let icon: NSImage?
    let isCurrentlyPlaying: Bool
    let hasPerGameOverrides: Bool
    let favorite: Bool
    let onFavorite: () -> Void
    let onLaunch: () -> Void
    let onInspect: (InspectorTab) -> Void
    let onManageFolders: () -> Void

    @ObservedObject private var l10n = LocalizationStore.shared
    @ViewState private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.quaternary.opacity(0.5))
                    .frame(height: size - 16)
                    .overlay {
                        CoverArt(game: game, size: size - 16) {
                            if let icon {
                                Image(nsImage: icon)
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: size * 0.6, height: size * 0.6)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .shadow(color: .black.opacity(0.26), radius: 6, y: 3)
                            } else {
                                Image(systemName: "gamecontroller.fill")
                                    .font(.system(size: 34, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                if isHovered || isCurrentlyPlaying {
                    Button(action: onLaunch) {
                        Image(systemName: isCurrentlyPlaying ? "waveform" : "play.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.accentColor))
                            .shadow(radius: 4, y: 2)
                    }
                    .buttonStyle(.plain)
                    .padding(8)
                    .transition(.scale.combined(with: .opacity))
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(game.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if !game.publisher.isEmpty {
                    Text(game.publisher)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 5) {
                    Button(action: onFavorite) {
                        Image(systemName: favorite ? "star.fill" : "star")
                            .foregroundStyle(favorite ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(LibrarySection.favorites.title(l10n.resolvedLanguage == .german))
                    if hasPerGameOverrides {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                            .help(l10n.strings.badgeCustomSettingsHelp)
                    }
                    if let region = l10n.regionBadge(for: game.region) {
                        Text(region)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.secondary.opacity(0.14)))
                            .lineLimit(1)
                    }

                    Text(l10n.extensionBadge(for: game))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.top, 2)
            }

            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(isHovered ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture(count: 2, perform: onLaunch)
        .contextMenu {
            GameContextMenu(
                game: game,
                onLaunch: onLaunch,
                onInspect: onInspect,
                onManageFolders: onManageFolders
            )
        }
    }
}

private struct GameContextMenu: View {
    let game: FujiGameMetadata
    let onLaunch: () -> Void
    let onInspect: (InspectorTab) -> Void
    let onManageFolders: () -> Void

    @ObservedObject private var l10n = LocalizationStore.shared

    var body: some View {
        Button(l10n.strings.actionPlay) {
            onLaunch()
        }

        Divider()

        Button(l10n.strings.contextGameDetails) {
            onInspect(.overview)
        }
        Button(l10n.strings.contextGameSettings) {
            onInspect(.settings)
        }
        .disabled(game.titleID == 0)

        Divider()

        Button(l10n.strings.revealInFinder) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: game.path)])
        }

        if game.isApplication && game.titleID != 0 {
            let pathsInfo = FujiCoreController.shared().pathsInfo(
                forTitleID: game.titleID,
                extdataID: game.extdataID
            )
            Menu(l10n.strings.contextGameFoldersMenu) {
                if pathsInfo.saveDataExists {
                    Button(l10n.strings.contextOpenSaveFolder) {
                        _ = FujiCoreController.shared().ensureAndRevealDirectory(
                            atPath: pathsInfo.saveDataPath,
                            createIfMissing: false
                        )
                    }
                }
                if game.extdataID != 0 && pathsInfo.extdataExists {
                    Button(l10n.strings.contextOpenExtDataFolder) {
                        _ = FujiCoreController.shared().ensureAndRevealDirectory(
                            atPath: pathsInfo.extdataPath,
                            createIfMissing: false
                        )
                    }
                }
                Button(l10n.strings.contextOpenModsFolder) {
                    _ = FujiCoreController.shared().ensureAndRevealDirectory(
                        atPath: pathsInfo.modsPath,
                        createIfMissing: true
                    )
                }
                Button(l10n.strings.contextOpenCustomTexturesFolder) {
                    _ = FujiCoreController.shared().ensureAndRevealDirectory(
                        atPath: pathsInfo.customTexturesPath,
                        createIfMissing: true
                    )
                }
            }
        }

        Divider()

        Button(l10n.strings.contextManageROMFolders) {
            onManageFolders()
        }

        if game.titleID != 0 {
            Divider()
            Text(String(format: "%@: %016llX", l10n.strings.titleIDLabel, game.titleID))
        }
    }
}

private struct ManageFoldersSheet: View {
    @ObservedObject var libraryStore: LibraryStore
    @ObservedObject var gameSession: GameSessionStore
    @ObservedObject private var l10n = LocalizationStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.strings.manageFoldersTitle)
                        .font(.headline)
                    Text(l10n.strings.manageFoldersSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            List {
                if libraryStore.romDirectories.isEmpty {
                    Text(l10n.strings.manageFoldersEmpty)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(libraryStore.romDirectories, id: \.self) { dir in
                        HStack(spacing: 10) {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(URL(fileURLWithPath: dir).lastPathComponent)
                                    .font(.body)
                                    .lineLimit(1)
                                Text(dir)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: dir)])
                            } label: {
                                Image(systemName: "arrow.up.right.square")
                            }
                            .buttonStyle(.borderless)
                            .help(l10n.strings.revealInFinder)

                            Button {
                                libraryStore.removeDirectory(dir)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.borderless)
                            .disabled(libraryStore.isScanning || gameSession.isPlaying)
                            .help(l10n.strings.settingsRemoveFolderHelp)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Toggle(l10n.strings.toggleShowInstalledSDMCLong, isOn: $libraryStore.includeInstalled)
                .disabled(libraryStore.isScanning || gameSession.isPlaying)

            HStack {
                Button {
                    libraryStore.promptAddFolder()
                } label: {
                    Label(l10n.strings.buttonAddFolder, systemImage: "folder.badge.plus")
                }
                .disabled(libraryStore.isScanning || gameSession.isPlaying)

                Spacer()

                Button(l10n.strings.done) {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 500, height: 360)
    }
}

private enum ActiveLibrarySheet: Identifiable {
    case welcome
    case manageFolders
    case gameInspector(FujiGameMetadata, initialTab: InspectorTab)

    var id: String {
        switch self {
        case .welcome: return "welcome"
        case .manageFolders:
            return "manage-folders"
        case let .gameInspector(game, initialTab):
            return "inspector-\(game.path)-\(initialTab.rawValue)"
        }
    }
}

struct LibraryView: View {
    @ObservedObject var libraryStore: LibraryStore
    @ObservedObject var gameSession: GameSessionStore
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject private var l10n = LocalizationStore.shared

    @Environment(\.openSettings) private var openSettings
    @ViewState private var activeSheet: ActiveLibrarySheet?

    @AppStorage("sora.coverSize") private var coverSize = 160.0
    @ViewState private var selected = Set<String>()
    @ViewState private var newName = ""
    @ViewState private var showNew = false
    @ViewState private var removeCollection = false
    private var de: Bool { l10n.resolvedLanguage == .german }
    private func tr(_ d: String, _ e: String) -> String { de ? d : e }
    private var section: LibrarySection { libraryStore.section ?? .all }
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: max(124,coverSize), maximum: max(160,coverSize + 48)), spacing: 16)]
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            VStack(spacing: 0) {
                if section == .collections { collectionHeader }
                mainContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                statusBar
            }
            .navigationTitle(section.title(de))
            .navigationSubtitle(section == .home ? "SORA" : "")
            .searchable(
                text: $libraryStore.searchText,
                placement: .toolbar,
                prompt: l10n.strings.searchPrompt
            )
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button {
                        libraryStore.promptAddFolder()
                    } label: {
                        Label(l10n.strings.toolbarAddFolder, systemImage: "folder.badge.plus")
                    }
                    .help(l10n.strings.toolbarAddFolderHelp)

                    Button {
                        libraryStore.promptOpenROM { game in
                            gameSession.launchGame(game)
                        }
                    } label: {
                        Label(l10n.strings.toolbarOpenROM, systemImage: "doc")
                    }
                    .help(l10n.strings.toolbarOpenROMHelp)
                }

                ToolbarItemGroup(placement: .primaryAction) {
                    Button { libraryStore.promptInstallCIA() } label: {
                        Label(l10n.sora("install"), systemImage: "square.and.arrow.down")
                    }.help(l10n.sora("install")).disabled(libraryStore.isScanning)
                    Picker(l10n.strings.toolbarViewMode, selection: $libraryStore.viewMode) {
                        Image(systemName: "list.bullet")
                            .tag(LibraryViewMode.list)
                        Image(systemName: "square.grid.2x2")
                            .tag(LibraryViewMode.grid)
                    }
                    .pickerStyle(.segmented)
                    .help(l10n.strings.toolbarViewModeHelp)

                    Button {
                        openSettings()
                    } label: {
                        Label(l10n.strings.settings, systemImage: "gearshape")
                    }
                    .help(l10n.strings.toolbarSettingsHelp)
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .background(LibraryPad { action in
            guard !gameSession.isPlaying, !gameSession.isSwitching, activeSheet == nil,
                  !libraryStore.isScanning, !showNew, !removeCollection else { return }
            if action == .back {
                if selected.isEmpty { libraryStore.section = .home }
                selected.removeAll()
                return
            }
            if section == .home {
                if action == .play {
                    if let game = libraryStore.games.max(by: { $0.lastPlayed < $1.lastPlayed }), game.lastPlayed > 0 {
                        gameSession.launchGame(game)
                    }
                } else if action == .next || action == .previous { libraryStore.section = .all }
                return
            }
            guard ![.states,.activity,.screenshots].contains(section) else { return }
            let games = libraryStore.filteredGames()
            guard !games.isEmpty else { return }
            let index = games.firstIndex { selected.contains($0.libraryKey) }
            switch action {
            case .next, .previous:
                let next = index.map { ($0 + (action == .next ? 1 : games.count - 1)) % games.count } ?? 0
                selected = [games[next].libraryKey]
            case .play:
                if index == nil { selected = [games[0].libraryKey] }
                else { _ = launchSelected(games) }
            case .inspect:
                if let index { activeSheet = .gameInspector(games[index], initialTab: .overview) }
            case .back: break
            }
        })
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("SoraCommandInspector"))) { note in
            if let game = note.object as? FujiGameMetadata { activeSheet = .gameInspector(game, initialTab: .overview) }
        }
        .onChange(of: libraryStore.section) {
            selected.removeAll()
            libraryStore.statusFilter = ""
            if [.states,.screenshots,.activity].contains(section) { libraryStore.searchText = "" }
            if section == .collections && libraryStore.collections[libraryStore.collection] == nil {
                libraryStore.collection = libraryStore.collections.keys.sorted().first ?? ""
            }
        }
        .onChange(of: libraryStore.searchText) { selected.removeAll() }
        .onChange(of: libraryStore.games.map(\.libraryKey)) { _, games in selected.formIntersection(games) }
        .onChange(of: libraryStore.collection) { selected.removeAll() }
        .onChange(of: libraryStore.statusFilter) { selected.removeAll() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !gameSession.isPlaying && activeSheet == nil && !libraryStore.romDirectories.isEmpty { libraryStore.refresh() }
        }
        .alert(tr("Neue Sammlung", "New collection"), isPresented: $showNew) {
            TextField("Name", text: $newName)
            Button(tr("Erstellen", "Create")) {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, libraryStore.collections[name] == nil else { return }
                libraryStore.collections[name] = Array(selected)
                libraryStore.collection = name
                libraryStore.section = .collections
                libraryStore.searchText = ""
            }.disabled(!validName)
            Button(tr("Abbrechen","Cancel"), role: .cancel) {}
        }
        .alert(tr("Sammlung entfernen?", "Remove collection?"), isPresented: $removeCollection) {
            Button(tr("Entfernen", "Remove"), role: .destructive) {
                libraryStore.collections.removeValue(forKey: libraryStore.collection)
                libraryStore.collection = libraryStore.collections.keys.sorted().first ?? ""
            }
            Button(tr("Abbrechen", "Cancel"), role: .cancel) {}
        } message: { Text(tr("Die Spiele bleiben erhalten.", "Your games will be kept.")) }
        .dropDestination(for: URL.self) { urls, _ in
            _ = libraryStore.acceptDrop(urls, session: gameSession)
        }
        .onAppear {
            libraryStore.follow(gameSession)
            if libraryStore.needsWelcome {
                activeSheet = .welcome
            } else {
                libraryStore.offerFolderImport()
            }
            if libraryStore.games.isEmpty {
                libraryStore.refresh()
            }
        }
        .sheet(item: $activeSheet, onDismiss: {
            libraryStore.refreshPerGameOverrideFlags()
        }) { sheet in
            switch sheet {
            case .welcome:
                LibraryWelcome(library: libraryStore, settings: settingsStore, de: de) { controls in
                    activeSheet = nil
                    if controls {
                        settingsStore.selectedCategory = .controls
                        DispatchQueue.main.async { openSettings() }
                    }
                }
            case .manageFolders:
                ManageFoldersSheet(libraryStore: libraryStore, gameSession: gameSession)
            case let .gameInspector(game, initialTab):
                GameInspectorSheet(
                    game: game,
                    icon: libraryStore.iconImage(for: game),
                    initialTab: initialTab,
                    settingsStore: settingsStore,
                    gameSession: gameSession, games: libraryStore.games,
                    onOverridesChanged: {
                        libraryStore.refreshPerGameOverrideFlags()
                    }
                )
            }
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        let filtered = libraryStore.filteredGames()
        if filtered.isEmpty {
            VStack(spacing: 16) {
                if libraryStore.isScanning && libraryStore.searchText.isEmpty {
                    ProgressView()
                        .controlSize(.large)
                } else {
                    Image(systemName: libraryStore.searchText.isEmpty ? "gamecontroller.fill" : "magnifyingglass")
                        .font(.system(size: 50, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                Text(emptyHeadline)
                    .font(.title2.weight(.semibold))

                Text(emptySubtitle)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)

                if !libraryStore.searchText.isEmpty || ![.home,.all].contains(section) || !libraryStore.statusFilter.isEmpty {
                    Button(l10n.strings.buttonResetSearch) {
                        libraryStore.searchText = ""
                        libraryStore.statusFilter = ""
                        libraryStore.section = .all
                    }
                    .buttonStyle(.bordered)
                } else if !libraryStore.isScanning {
                    HStack(spacing: 12) {
                        Button {
                            libraryStore.promptAddFolder()
                        } label: {
                            Label(l10n.strings.buttonSelectROMFolder, systemImage: "folder.badge.plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)

                        Button {
                            libraryStore.promptOpenROM { game in
                                gameSession.launchGame(game)
                            }
                        } label: {
                            Label(l10n.strings.buttonOpenSingleROM, systemImage: "doc")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(32)
        } else {
            gameBrowser(filtered)

        }
    }

    private var validName: Bool {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.count < 64 && libraryStore.collections[name] == nil
    }

    private func links(_ items: [LibrarySection]) -> some View {
        ForEach(items, id: \.self) { item in
            Label(item.title(de), systemImage: item.rawValue).tag(item)
        }
    }

    @ViewBuilder private var mainContent: some View {
        if section == .states {
            SoraGallery(library: libraryStore, session: gameSession)
        } else if section == .screenshots {
            SoraCaptures(query: libraryStore.searchText, de: de)
        } else if section == .activity {
            activity
        } else if section == .home && libraryStore.searchText.isEmpty && !libraryStore.games.isEmpty {
            home
        } else if section == .collections && libraryStore.collections[libraryStore.collection]?.isEmpty != false {
            ContentUnavailableView {
                Label(section.title(de), systemImage: section.rawValue)
            } description: {
                Text(tr("Wähle Spiele in der Bibliothek aus und füge sie über das Sammlungsmenü hinzu.",
                        "Select games in the library and add them using the collections menu."))
            } actions: {
                Button(LibrarySection.all.title(de)) { libraryStore.section = .all }
            }
        } else {
            detailContent
        }
    }

    private var collectionHeader: some View {
        HStack {
            if !libraryStore.collections.isEmpty {
                Picker(section.title(de), selection: $libraryStore.collection) {
                    ForEach(libraryStore.collections.keys.sorted(), id: \.self) { Text($0).tag($0) }
                }.labelsHidden().frame(maxWidth: 250)
                Button { removeCollection = true } label: { Label(tr("Entfernen","Remove"), systemImage:"trash") }
                    .labelStyle(.iconOnly)
            }
            Spacer()
            Button { newName = ""; showNew = true } label: {
                Label(tr("Neue Sammlung", "New collection"), systemImage:"plus")
            }
        }.padding(.horizontal,20).padding(.top,12)
    }

    private var statuses: [String] { ["Backlog", "Playing", "Completed", "On Hold", "Dropped"] }
    private func statusLabel(_ value: String) -> String {
        guard de, let i = statuses.firstIndex(of: value) else { return value }
        return ["Vorgemerkt", "In Arbeit", "Abgeschlossen", "Pausiert", "Abgebrochen"][i]
    }

    private var selectionActions: some View {
        HStack {
            Menu {
                Button(tr("Alle","All")) { libraryStore.statusFilter = "" }
                ForEach(statuses, id: \.self) { key in
                    Button(statusLabel(key)) { libraryStore.statusFilter = key }
                }
            } label: {
                Label(libraryStore.statusFilter.isEmpty ? "Status" : statusLabel(libraryStore.statusFilter),
                      systemImage:"line.3.horizontal.decrease.circle")
            }
            Spacer()
            if !selected.isEmpty {
                Text(tr("\(selected.count) ausgewählt","\(selected.count) selected")).foregroundStyle(.secondary)
                Menu {
                    Button(tr("Neue Sammlung…","New collection…")) { newName = ""; showNew = true }
                    ForEach(libraryStore.collections.keys.sorted(), id: \.self) { name in
                        Button(name) {
                            libraryStore.collections[name] = Array(Set(libraryStore.collections[name] ?? []).union(selected))
                        }
                    }
                    if section == .collections {
                        Divider()
                        Button(tr("Aus Sammlung entfernen","Remove from collection")) {
                            libraryStore.collections[libraryStore.collection]?.removeAll { selected.contains($0) }
                            selected.removeAll()
                        }
                    }
                } label: { Label(tr("Sammlung","Collection"),systemImage:"rectangle.stack.badge.plus") }
                Menu {
                    ForEach(statuses, id: \.self) { key in
                        Button(statusLabel(key)) { for id in selected { libraryStore.statuses[id] = key } }
                    }
                    Button(tr("Zurücksetzen","Reset")) { for id in selected { libraryStore.statuses[id] = nil } }
                } label: { Text(tr("Status ändern","Set status")) }
                Button { selected.removeAll() } label: { Label(tr("Auswahl aufheben","Deselect"),systemImage:"xmark.circle") }
                    .labelStyle(.iconOnly)
            }
        }.controlSize(.small).padding(.horizontal,20).padding(.top,10)
    }

    private func tile(_ game: FujiGameMetadata) -> some View {
        GameTileView(game: game, icon: libraryStore.iconImage(for: game),
                     isCurrentlyPlaying: gameSession.activeGame?.path == game.path,
                     hasPerGameOverrides: libraryStore.hasPerGameOverrides(for: game),
                     favorite: libraryStore.favorites.contains(game.libraryKey),
                     onFavorite: { libraryStore.toggleFavorite(game) },
                     onLaunch: { gameSession.launchGame(game) },
                     onInspect: { activeSheet = .gameInspector(game, initialTab: $0) },
                     onManageFolders: { activeSheet = .manageFolders })
    }

    private func row(_ game: FujiGameMetadata) -> some View {
        GameListRowView(game: game, icon: libraryStore.iconImage(for: game), isAlternate: false,
                        isCurrentlyPlaying: gameSession.activeGame?.path == game.path,
                        hasPerGameOverrides: libraryStore.hasPerGameOverrides(for: game),
                        favorite: libraryStore.favorites.contains(game.libraryKey),
                        onFavorite: { libraryStore.toggleFavorite(game) },
                        onLaunch: { gameSession.launchGame(game) },
                        onInspect: { activeSheet = .gameInspector(game, initialTab: $0) },
                        onManageFolders: { activeSheet = .manageFolders })
    }

    private func gameBrowser(_ games: [FujiGameMetadata]) -> some View {
        VStack(spacing: 0) {
            selectionActions
            ScrollViewReader { reader in
                Group {
            if libraryStore.viewMode == .list {
                List(games, id: \.libraryKey, selection: $selected) { game in
                    row(game).tag(game.libraryKey).id(game.libraryKey)
                }.listStyle(.inset)
                .onKeyPress(.return) { launchSelected(games) }
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                        ForEach(games, id: \.libraryKey) { game in
                            let id = game.libraryKey
                            tile(game)
                                .background(Color.accentColor.opacity(selected.contains(id) ? 0.12 : 0),
                                            in: RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14)
                                    .strokeBorder(selected.contains(id) ? Color.accentColor : .clear, lineWidth: 2)
                                    .allowsHitTesting(false))
                                .simultaneousGesture(TapGesture().onEnded {
                                    if NSEvent.modifierFlags.contains(.command) {
                                        if !selected.insert(id).inserted { selected.remove(id) }
                                    } else { selected = [id] }
                                })
                                .focusable()
                                .onKeyPress(.return) { gameSession.launchGame(game); return .handled }
                                .onKeyPress(.space) { selected = [id]; return .handled }
                                .accessibilityAction(named: Text(l10n.strings.actionPlay)) { gameSession.launchGame(game) }
                        }
                    }.padding(16)
                }
            }
                }
                .onChange(of: selected) {
                    if selected.count == 1, let id = selected.first { reader.scrollTo(id) }
                }
            }
        }
    }

    private func launchSelected(_ games: [FujiGameMetadata]) -> KeyPress.Result {
        guard selected.count == 1, let game = games.first(where: { selected.contains($0.libraryKey) }) else { return .ignored }
        gameSession.launchGame(game)
        return .handled
    }

    private func shelf(_ section: LibrarySection, _ games: [FujiGameMetadata]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(section.title(de)).font(.headline)
                Spacer()
                Button(tr("Alle anzeigen", "Show all")) { libraryStore.section = section }.buttonStyle(.link)
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(games.prefix(12), id: \.libraryKey) { game in
                        tile(game).frame(width: coverSize)
                            .focusable()
                            .onKeyPress(.return) { gameSession.launchGame(game); return .handled }
                            .onTapGesture { activeSheet = .gameInspector(game, initialTab: .overview) }
                    }
                }
            }
        }
    }

    private var home: some View {
        let games = libraryStore.games
        let recent = games.filter { $0.lastPlayed > 0 }.sorted { $0.lastPlayed > $1.lastPlayed }
        let favorites = games.filter { libraryStore.favorites.contains($0.libraryKey) }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if let game = recent.first {
                    HStack(spacing: 20) {
                        CoverArt(game: game, size: 106) {
                            if let icon = libraryStore.iconImage(for: game) {
                                Image(nsImage: icon).resizable().interpolation(.high)
                                    .frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 17))
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(tr("Zuletzt gespielt", "Last played")).foregroundStyle(.secondary)
                            Text(game.title).font(.title2.weight(.semibold)).lineLimit(2)
                            if let info = game.activitySubtitle { Text(info).font(.callout).foregroundStyle(.secondary) }
                            HStack {
                                Button { gameSession.launchGame(game) } label: {
                                    Label(tr("Weiterspielen","Continue playing"),systemImage:"play.fill")
                                }.buttonStyle(.borderedProminent)
                                Button(l10n.strings.contextGameDetails) {
                                    activeSheet = .gameInspector(game, initialTab: .overview)
                                }
                            }.padding(.top,4)
                        }
                        Spacer(minLength:0)
                    }
                    Divider()
                }
                if recent.count > 1 { shelf(.recent, Array(recent.dropFirst())) }
                if !favorites.isEmpty { shelf(.favorites, favorites) }
                shelf(.added, libraryStore.newest(games))
                Button { libraryStore.section = .activity } label: {
                    Label(totalTime, systemImage: "clock")
                }.buttonStyle(.link)
            }.padding(24)
        }
    }

    private func time(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))
    }
    private var totalTime: String {
        tr("Gesamtspielzeit", "Total playtime") + "   " + time(libraryStore.games.reduce(0) { $0 + $1.playSeconds })
    }

    private var activity: some View {
        let history = libraryStore.history
        let games = libraryStore.filteredGames().filter { $0.playSeconds > 0 }.sorted { $0.playSeconds > $1.playSeconds }
        let calendar = Calendar.current
        let week = history.filter { calendar.isDate($0.date, equalTo: Date(), toGranularity: .weekOfYear) }
        let month = history.filter { calendar.isDate($0.date, equalTo: Date(), toGranularity: .month) }
        return List {
            Section {
                Text(totalTime).font(.headline)
                LabeledContent(tr("Diese Woche","This week"), value: time(week.reduce(0) { $0 + $1.seconds }))
                LabeledContent(tr("Diesen Monat","This month"), value: time(month.reduce(0) { $0 + $1.seconds }))
                LabeledContent(tr("Abgeschlossen","Completed"), value: String(libraryStore.games.filter { libraryStore.statuses[$0.libraryKey] == "Completed" }.count))
            }.monospacedDigit()
            Section(tr("Meistgespielt","Most played")) {
                ForEach(games, id: \.libraryKey) { game in
                    Button { activeSheet = .gameInspector(game, initialTab: .overview) } label: {
                        LabeledContent(game.title, value: time(game.playSeconds))
                    }.buttonStyle(.plain)
                }
            }
            Section(tr("Letzte Sitzungen","Session history")) {
                if history.isEmpty {
                    Text(tr("Neue Sitzungen erscheinen hier, sobald du spielst.", "New sessions appear here once you play."))
                        .foregroundStyle(.secondary)
                }
                ForEach(history.filter { libraryStore.searchText.isEmpty || $0.title.localizedCaseInsensitiveContains(libraryStore.searchText) }) { run in
                    HStack {
                        Text(run.title).lineLimit(1)
                        Spacer()
                        Text(run.date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                        Text(time(run.seconds)).monospacedDigit()
                    }
                }
            }
        }.listStyle(.inset)
    }
    private var sidebar: some View {
        let de = l10n.resolvedLanguage == .german
        return List(selection: $libraryStore.section) {
            links([.home, .all, .favorites, .recent, .added, .collections])
            Section(de ? "Verwalten" : "Manage") {
                links([.states, .screenshots, .activity, .installed])
                if !libraryStore.sharedIDs.isEmpty { links([.duplicates]) }
            }
            Section {
                Button { openSettings() } label: { Label(l10n.strings.settings, systemImage: "gearshape") }
                    .buttonStyle(.plain)
            }
            if !libraryStore.unavailable.isEmpty {
                Section(de ? "Nicht gefunden" : "Not found") {
                    ForEach(libraryStore.unavailable, id: \.self) { path in
                        Label(URL(fileURLWithPath: path).lastPathComponent, systemImage: "exclamationmark.triangle")
                            .font(.caption).lineLimit(1).help(path)
                    }
                    Button(de ? "Hinweise löschen" : "Dismiss warnings") {
                        libraryStore.dismissUnavailable()
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 178, ideal: 206, max: 320)
    }

    private var statusBar: some View {
        VStack(spacing: 0) {
            Divider()

            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    if libraryStore.isScanning {
                        ProgressView()
                            .controlSize(.small)
                    }

                    Text(statusBarCountText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()

                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.tertiary)

                    Button(l10n.strings.statusManageFolders) {
                        activeSheet = .manageFolders
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                }

                Spacer(minLength: 12)

                if ![.home, .recent, .added, .screenshots, .states, .activity].contains(section) {
                    let de = l10n.resolvedLanguage == .german
                    Picker(de ? "Sortierung" : "Sort", selection: $libraryStore.sortOrder) {
                        Text(de ? "Titel" : "Title").tag(LibrarySortOrder.title)
                        Text("Region").tag(LibrarySortOrder.region)
                        Text(de ? "Größe" : "Size").tag(LibrarySortOrder.size)
                    }.labelsHidden().controlSize(.small).fixedSize()
                }

                if libraryStore.viewMode == .grid && ![.home,.states,.activity,.screenshots].contains(section) {
                    Slider(value: $coverSize, in: 124...220, step: 4)
                        .controlSize(.small).frame(width: 84)
                        .accessibilityLabel(tr("Covergröße","Cover size"))
                }
                Button {
                    settingsStore.selectedCategory = .graphics
                    openSettings()
                } label: {
                    HStack(spacing: 5) {
                        ForEach(settingsStore.rendererStatusPills, id: \.self) { pill in
                            Text(pill)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(pill == "MetalFX" ? Color.accentColor : Color.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule()
                                        .fill(
                                            pill == "MetalFX"
                                                ? Color.accentColor.opacity(0.14)
                                                : Color.primary.opacity(0.06)
                                        )
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                                )
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .modifier(LiquidGlassCapsuleModifier())
                }
                .buttonStyle(.plain)
                .help(l10n.strings.statusOpenGraphicsSettingsHelp)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.regularMaterial)
        }
    }

    private var statusBarCountText: String {
        l10n.gamesCountText(
            total: libraryStore.games.count,
            filtered: libraryStore.filteredGames().count,
            isSearching: !libraryStore.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            isScanning: libraryStore.isScanning
        )
    }

    private var emptyHeadline: String {
        if libraryStore.isScanning {
            return l10n.strings.emptyScanningHeadline
        }
        if !libraryStore.searchText.isEmpty || ![.home,.all].contains(section) || !libraryStore.statusFilter.isEmpty {
            return l10n.strings.emptySearchHeadline
        }
        return l10n.strings.emptyLibraryHeadline
    }

    private var emptySubtitle: String {
        if !libraryStore.searchText.isEmpty || ![.home,.all].contains(section) || !libraryStore.statusFilter.isEmpty {
            return l10n.strings.emptySearchSubtitle
        }
        return l10n.strings.emptyLibrarySubtitle
    }
}


private struct LibraryRun: Codable, Identifiable {
    let id: UUID
    let title: String
    let date: Date
    var seconds: Double
}

enum LibrarySection: String, CaseIterable {
    case home = "house"
    case added = "calendar.badge.plus"
    case collections = "rectangle.stack"
    case states = "clock.arrow.circlepath"
    case screenshots = "photo.on.rectangle"
    case activity = "chart.bar"
    case all = "square.stack"
    case favorites = "star"
    case recent = "clock"
    case installed = "internaldrive"
    case duplicates = "square.on.square"

    func title(_ german: Bool) -> String {
        switch self {
        case .home: german ? "Start" : "Home"
        case .added: german ? "Neu hinzugefügt" : "Recently added"
        case .collections: german ? "Sammlungen" : "Collections"
        case .states: german ? "Speicherpunkte" : "Save States"
        case .screenshots: german ? "Bildschirmfotos" : "Screenshots"
        case .activity: german ? "Aktivität" : "Activity"
        case .all: german ? "Spielebibliothek" : "Library"
        case .favorites: german ? "Favoriten" : "Favorites"
        case .recent: german ? "Zuletzt gespielt" : "Recently played"
        case .installed: german ? "Installiert" : "Installed"
        case .duplicates: german ? "Gleiche Titel-ID" : "Shared title ID"
        }
    }
}

extension FujiGameMetadata {
    var libraryKey: String { "\(titleID)-\(fileSize)-\(path)" }
    var sessionCount: Int { UserDefaults.standard.integer(forKey: "sora.sessions." + libraryKey) }
    var playSeconds: Double { UserDefaults.standard.double(forKey: "sora.play." + libraryKey) }
    var lastPlayed: Double { UserDefaults.standard.double(forKey: "sora.last." + libraryKey) }
    var activitySubtitle: String? {
        guard lastPlayed > 0 else { return nil }
        let date = Date(timeIntervalSince1970: lastPlayed).formatted(date: .abbreviated, time: .shortened)
        let duration = Duration.seconds(playSeconds).formatted(.time(pattern: .hourMinuteSecond))
        return duration + " · " + date
    }
}

private enum CoverStorage {
    static let directory = SoraLaunch.root.appendingPathComponent("Covers")

    static func url(for id: String) -> URL? {
        guard let uuid = UUID(uuidString: id) else { return nil }
        return directory.appendingPathComponent(uuid.uuidString + ".png")
    }

    static func store(from source: URL) throws -> String {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512
        ]
        guard let image = CGImageSourceCreateWithURL(source as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(image, 0, options as CFDictionary),
              let data = NSBitmapImageRep(cgImage: thumbnail).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileReadCorruptFile) }
        let id = UUID().uuidString
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let destination = url(for: id), directory.resolvingSymlinksInPath().path == directory.path
        else { throw CocoaError(.fileWriteNoPermission) }
        try data.write(to: destination, options: .withoutOverwriting)
        return id
    }
}

@MainActor private let coverCache: NSCache<NSString, NSImage> = {
    let cache = NSCache<NSString, NSImage>()
    cache.countLimit = 96
    cache.totalCostLimit = 64 * 1024 * 1024
    return cache
}()

struct CoverArt<Fallback: View>: View {
    @AppStorage private var id: String
    @ViewState private var artwork: NSImage?
    let size: CGFloat
    let fallback: Fallback

    init(game: FujiGameMetadata, size: CGFloat, @ViewBuilder fallback: () -> Fallback) {
        _id = AppStorage(wrappedValue: "", "sora.cover." + game.libraryKey)
        self.size = size
        self.fallback = fallback()
    }

    var body: some View {
        Group {
            if let artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                fallback
            }
        }
        .task(id: id) {
            artwork = nil
            guard let url = CoverStorage.url(for: id) else { return }
            if let cached = coverCache.object(forKey: id as NSString) { artwork = cached; return }
            let bytes = await Task.detached { try? Data(contentsOf: url) }.value
            if !Task.isCancelled, let bytes, let image = NSImage(data: bytes) {
                coverCache.setObject(image, forKey: id as NSString, cost: 512 * 512 * 4)
                artwork = image
            }
        }
    }
}

struct CoverPicker: View {
    @AppStorage private var id: String
    @ViewState private var busy = false
    @ViewState private var errorText = ""
    let german: Bool

    init(game: FujiGameMetadata, german: Bool) {
        _id = AppStorage(wrappedValue: "", "sora.cover." + game.libraryKey)
        self.german = german
    }

    var body: some View {
        HStack {
            Button {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
                guard panel.runModal() == .OK, let url = panel.url else { return }
                busy = true
                errorText = ""
                Task {
                    defer { busy = false }
                    do {
                        let newID = try await Task.detached { try CoverStorage.store(from: url) }.value
                        replace(with: newID)
                    } catch { errorText = error.localizedDescription }
                }
            } label: {
                Label(german ? "Cover auswählen…" : "Choose cover…", systemImage: "photo")
            }
            if !id.isEmpty {
                Button(german ? "Originalsymbol" : "Restore icon") { replace(with: "") }
            }
            if busy { ProgressView().controlSize(.small) }
            if !errorText.isEmpty { Text(errorText).font(.caption).foregroundStyle(.red) }
        }
        .disabled(busy)
    }

    private func replace(with value: String) {
        let previous = id
        id = value
        // Discard only the generated thumbnail, never the chosen source file.
        if let url = CoverStorage.url(for: previous), url.resolvingSymlinksInPath().path == url.path,
           (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

private struct SoraCaptures: View {
    let query: String
    let de: Bool
    @ViewState private var files = [URL]()
    var body: some View {
        let visible = files.filter { query.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(query) }
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210))], spacing: 16) {
                ForEach(visible, id: \.self) { url in
                    Button { NSWorkspace.shared.open(url) } label: {
                        VStack(alignment: .leading) {
                            AsyncImage(url: url) { image in
                                image.resizable().scaledToFit()
                            } placeholder: { ProgressView() }
                            .frame(height: 146)
                            Text(url.deletingPathExtension().lastPathComponent).lineLimit(1).font(.caption)
                        }
                    }.buttonStyle(.plain)
                    .contextMenu {
                        Button(de ? "Im Finder zeigen" : "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }
                }
            }.padding(20)
        }
        .overlay {
            if visible.isEmpty {
                ContentUnavailableView(de ? "Keine Bildschirmfotos" : "No screenshots", systemImage: "photo")
            }
        }
        .task {
            files = await Task.detached {
                let folder = SoraLaunch.root.appending(path: "Screenshots")
                let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
                return all.filter { $0.pathExtension.lowercased() == "png" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
            }.value
        }
    }
}

// Observe button edges without replacing the emulator's GCController handlers.
private struct LibraryPad: NSViewRepresentable {
    enum Action { case previous, next, play, inspect, back }
    let perform: (Action) -> Void

    final class Monitor: NSView {
        var perform: ((Action) -> Void)?
        private var timer: AnyCancellable?
        private var ready = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            timer = nil
            guard window != nil else { return }
            timer = Timer.publish(every: 1.0 / 24, on: .main, in: .default).autoconnect()
                .sink { [weak self] _ in self?.poll() }
        }

        private func poll() {
            guard NSApp.isActive, let window, window.isKeyWindow, window.attachedSheet == nil,
                  !(window.firstResponder is NSTextView), let pad = GCController.current?.extendedGamepad else {
                ready = false
                return
            }
            let action: Action?
            if pad.buttonA.isPressed { action = .play }
            else if pad.buttonX.isPressed { action = .inspect }
            else if pad.buttonB.isPressed { action = .back }
            else if pad.dpad.up.isPressed || pad.dpad.left.isPressed { action = .previous }
            else if pad.dpad.down.isPressed || pad.dpad.right.isPressed { action = .next }
            else { action = nil }
            defer { ready = action == nil }
            if ready, let action { perform?(action) }
        }
    }

    func makeNSView(context: Context) -> Monitor { Monitor(frame: .zero) }
    func updateNSView(_ nsView: Monitor, context: Context) { nsView.perform = perform }
}

private struct LibraryWelcome: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var settings: SettingsStore
    let de: Bool
    let finish: (Bool) -> Void
    @ViewState private var directory: URL?
    @ViewState private var noFuji = false
    @ViewState private var hd = true
    @ViewState private var controls = false

    private func tr(_ d: String, _ e: String) -> String { de ? d : e }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("SORA", systemImage: "gamecontroller.fill")
                .font(.title2.weight(.semibold)).foregroundStyle(.tint)
            Text(tr("Richte deine Spielebibliothek ein.", "Set up your game library."))
                .font(.headline)
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(directory?.lastPathComponent ?? library.romDirectories.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? tr("Spieleordner", "Games folder")).lineLimit(1)
                    Text(tr("Deine Dateien bleiben an ihrem Speicherort.", "Your files stay in place."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(tr("Auswählen…", "Choose…")) {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.allowsMultipleSelection = false
                    if panel.runModal() == .OK { directory = panel.url }
                }
            }
            Divider()
            Toggle(tr("HD-Grafik verwenden", "Use HD graphics"), isOn: $hd)
            Text(tr("Metal mit 4× Auflösung und 16× anisotroper Filterung. Später pro Spiel anpassbar.",
                    "Metal with 4× resolution and 16× anisotropic filtering. Adjust per game later."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle(tr("Anschließend Controller einrichten", "Set up a controller next"), isOn: $controls)
            if noFuji {
                Text(tr("Keine Fuji-Ordner gefunden. Wähle einen Spieleordner aus.", "No Fuji folders found. Choose a games folder instead."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Button(tr("Überspringen", "Skip")) {
                    library.finishWelcome()
                    finish(false)
                }.keyboardShortcut(.cancelAction)
                if directory == nil && !noFuji && library.romDirectories.isEmpty {
                    Button(tr("Fuji-Ordner suchen…", "Find Fuji folders…")) {
                        noFuji = !library.offerFolderImport()
                    }
                }
                Spacer()
                Button(tr("Loslegen", "Get started")) {
                    library.finishWelcome()
                    if hd {
                        settings.graphicsAPI = 0
                        settings.resolutionFactor = 4
                        settings.anisotropicFiltering = 4
                    }
                    if let directory { library.addDirectories([directory]) }
                    finish(controls)
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 520)
        .interactiveDismissDisabled()
    }
}
