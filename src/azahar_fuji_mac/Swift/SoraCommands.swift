// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI

extension LocalizationStore {
    func sora(_ key: String) -> String {
        let lang = resolvedLanguage == .german ? "de" : "en"
        let bundle = Bundle.main.path(forResource: lang, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        return bundle.localizedString(forKey: key, value: nil, table: "Sora")
    }
}

struct SoraCommands: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var session: GameSessionStore
    @ObservedObject var settings: SettingsStore
    @ObservedObject var states: SoraStates
    @Binding var tools: Bool
    @Binding var pending: (() -> Void)?
    @ObservedObject private var language = LocalizationStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @ViewState private var query = ""
    @ViewState private var index = 0

    @FocusState private var searching: Bool
    @ViewState private var hover: Int?
    @ViewState private var recent = UserDefaults.standard.stringArray(forKey: "sora.commandHistory") ?? []
    @AppStorage("sora.saveKey") private var saveKey = "s"
    @AppStorage("sora.loadKey") private var loadKey = "l"

    private struct Action {
        let id: String
        let name: String
        let symbol: String
        var hint = ""
        var detail = ""
        var words = ""
        var targetMatch = false
        let perform: () -> Void
    }

    private var de: Bool { language.resolvedLanguage == .german }
    private func tr(_ german: String, _ english: String) -> String { de ? german : english }

    private func confirmStop() {
        let alert = NSAlert()
        alert.messageText = tr("Spiel beenden?", "Stop playing?")
        alert.informativeText = tr("Nicht gespeicherter Fortschritt geht verloren.", "Unsaved progress will be lost.")
        alert.addButton(withTitle: language.strings.cancel)
        alert.addButton(withTitle: language.strings.menuStopEmulation)
        let game = session.activeGame
        if alert.runModal() == .alertSecondButtonReturn, game === session.activeGame { session.stopGame() }
    }

    private var results: [Action] {
        let text = language.strings
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var rows = [Action(id: "settings", name: text.settings, symbol: "gearshape", hint: "⌘,") { openSettings() }]
        if let game = session.activeGame, !session.isSwitching {
            rows.append(Action(id: "pause", name: session.isPaused ? text.menuResume : text.menuPause,
                               symbol: "playpause", hint: "⌘P") { session.togglePause() })
            let code = SpeedBinding.codes().toggle
            let key = SpeedBinding.choices.first { $0.code == Int(code) }?.name ?? ""
            rows.append(Action(id: "speed", name: tr("Schnellvorlauf umschalten", "Toggle fast-forward"),
                               symbol: "forward", hint: key, words: "speed tempo unlimited") { session.toggleFastForward() })
            rows.append(Action(id: "swap", name: language.sora("swap"), symbol: "arrow.up.arrow.down",
                               hint: "⇧⌘X") { settings.swapScreen.toggle() })
            if !session.isPaused && !states.working {
                if !session.isCapturingScreenshot {
                    rows.append(Action(id: "shot", name: text.menuTakeScreenshot, symbol: "camera",
                                       words: "screenshot bildschirmfoto") { session.captureScreenshot() })
                }
                if game.titleID != 0 {
                    if session.supportsStates {
                        let slot = SoraStates.quickSlot(game.titleID)
                        rows.append(Action(id: "save", name: tr("Schnellspeichern", "Quick save"), symbol: "square.and.arrow.down",
                                           hint: "⌘" + saveKey.uppercased(), detail: "Slot \(slot)",
                                           words: "save state speicherpunkt erstellen") { states.quick(load: false, session: session) })
                        if FileManager.default.fileExists(atPath: SoraStates.url(game.titleID, slot).path) {
                            rows.append(Action(id: "load", name: tr("Schnellladen", "Quick load"), symbol: "clock.arrow.circlepath",
                                               hint: "⌘" + loadKey.uppercased(), detail: "Slot \(slot)",
                                               words: "load state speicherpunkt laden") { states.quick(load: true, session: session) })
                        }
                        rows.append(Action(id: "states", name: tr("Speicherpunkte", "Save states"),
                                           symbol: "rectangle.stack", hint: "⇧⌘S") { states.showing = true })
                    }
                    rows.append(Action(id: "tools", name: language.sora("tools"), symbol: "wrench.and.screwdriver",
                                       words: "cheats amiibo") { tools = true })
                }
            }
            rows.append(Action(id: "restart", name: language.sora("restart"), symbol: "arrow.clockwise") { session.restartGame() })
            rows.append(Action(id: "stop", name: text.menuStopEmulation, symbol: "stop", hint: "⌘.") { confirmStop() })
        } else if !session.isSwitching {
            let places: [(LibrarySection, String, String)] = [
                (.home, tr("Startseite", "Home"), "house"),
                (.all, tr("Spielebibliothek", "Library"), "square.grid.2x2"),
                (.favorites, tr("Favoriten", "Favorites"), "star"),
                (.states, tr("Speicherpunkte", "Save states"), "rectangle.stack"),
                (.screenshots, tr("Bildschirmfotos", "Screenshots"), "photo.on.rectangle"),
                (.activity, tr("Aktivität", "Activity"), "chart.bar")
            ]
            for (section, name, symbol) in places {
                rows.append(Action(id: "go." + symbol, name: name, symbol: symbol,
                                   words: section == .screenshots ? "screenshots" : "") {
                    library.searchText = ""
                    library.section = section
                })
            }
            if !library.isScanning {
                rows.append(Action(id: "folder", name: text.menuAddROMFolder, symbol: "folder.badge.plus", hint: "⇧⌘O") {
                    library.promptAddFolder()
                })
                rows.append(Action(id: "refresh", name: text.menuRefreshLibrary, symbol: "arrow.clockwise",
                                   hint: "⌘R") { library.refresh() })
                rows.append(Action(id: "install", name: language.sora("install"), symbol: "square.and.arrow.down",
                                   hint: "⌘I", words: "cia dlc update") { library.promptInstallCIA() })
            }
        }
        rows.append(Action(id: "fullscreen", name: tr("Vollbild umschalten", "Toggle fullscreen"),
                           symbol: "arrow.up.left.and.arrow.down.right", hint: "⌃⌘F") {
            NSApp.mainWindow?.toggleFullScreen(nil)
        })
        if !session.isSwitching && !library.isScanning {
            rows.append(Action(id: "open", name: text.menuOpenROM, symbol: "doc", hint: "⌘O") {
                library.promptOpenROM { session.switchGame(to: $0) }
            })
            let games = library.games.filter { $0.titleID != 0 && $0.path != session.activeGame?.path }
            if !session.isPlaying, let game = games.max(by: { $0.lastPlayed < $1.lastPlayed }), game.lastPlayed > 0 {
                rows.insert(Action(id: "continue", name: tr("Zuletzt gespielt", "Play last game"), symbol: "play.fill",
                                   detail: game.title, words: "continue weiterspielen fortsetzen") {
                    session.switchGame(to: game)
                }, at: 0)
            }
            for game in games {
                let key = String(game.titleID) + "." + (game.path as NSString).lastPathComponent
                let playID = "play." + key
                if !term.isEmpty || rows.count < 35 || recent.contains(playID) {
                    rows.append(Action(id: playID, name: game.title, symbol: "play",
                                       detail: (game.path as NSString).lastPathComponent,
                                       words: "launch starten spielen play switch wechseln") { session.switchGame(to: game) })
                }
                if !session.isPlaying && (!term.isEmpty || recent.contains("inspect." + key)) {
                    rows.append(Action(id: "inspect." + key, name: game.title, symbol: "shippingbox",
                                       detail: tr("Spielinfos · DLC & Mods", "Game info · DLC & mods"),
                                       words: "manage content packs details update inhalte verwalten") {
                        NotificationCenter.default.post(name: Notification.Name("SoraCommandInspector"), object: game)
                    })
                }
            }
        }
        for item in SoraSettingTarget.search(term, german: de) {
            rows.append(Action(id: "settings." + item.title, name: item.title, symbol: item.symbol,
                               detail: text.settings, targetMatch: true) {
                item.open(in: settings)
                openSettings()
            })
        }
        let terms = Self.fold(term).split(separator: " ").map(String.init)
        var matches: [(offset: Int, score: Int)] = []
        for (i, row) in rows.enumerated() {
            let boost = recent.firstIndex(of: row.id).map { 6 - $0 } ?? 0
            if terms.isEmpty {
                matches.append((i, boost))
            } else {
                let title = Self.fold(row.name)
                let extra = Self.fold(row.detail + " " + row.words)
                var total = 0
                for word in terms {
                    if let score = Self.score(word, title) { total += score }
                    else if extra.contains(word) || row.targetMatch { total += 12 }
                    else { total = -1; break }
                }
                if total >= 0 { matches.append((i, total + boost)) }
            }
        }
        matches.sort { $0.score == $1.score ? $0.offset < $1.offset : $0.score > $1.score }
        return matches.prefix(60).map { rows[$0.offset] }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: .current)
    }

    private static func score(_ word: String, _ title: String) -> Int? {
        if title == word { return 100 }
        if title.hasPrefix(word) { return 80 }
        if title.contains(word) { return 60 }
        guard word.count >= 2 else { return nil }
        var rest = title[...]
        var gaps = 0
        for char in word {
            guard let found = rest.firstIndex(of: char) else { return nil }
            gaps += rest.distance(from: rest.startIndex, to: found)
            rest = rest[rest.index(after: found)...]
        }
        return max(1, 38 - gaps)
    }

    private func run(_ row: Action) {
        let history = [row.id] + recent.filter { $0 != row.id }.prefix(5)
        UserDefaults.standard.set(Array(history), forKey: "sora.commandHistory")
        pending = row.perform
        dismiss()
    }

    var body: some View {
        let rows = results
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(tr("Spiele, Befehle und Einstellungen", "Games, commands and settings"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($searching)
                    .onChange(of: query) { index = 0; hover = nil }
                    .onSubmit { if rows.indices.contains(index) { run(rows[index]) } }
                    .onKeyPress(.upArrow) {
                        index = max(0, index - 1)
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        index = max(0, min(rows.count - 1, index + 1))
                        return .handled
                    }
                Button { dismiss() } label: { Text("esc").font(.caption).foregroundStyle(.secondary) }
                    .keyboardShortcut(.cancelAction).accessibilityLabel(language.strings.cancel)
            }
            .padding(16)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    if rows.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                    LazyVStack(spacing: 2) {
                        ForEach(rows.indices, id: \.self) { i in
                            result(rows[i], at: i).id(i)
                        }
                    }.padding(8)
                }
                .onChange(of: index) { reader.scrollTo(index) }
                .onChange(of: query) { if !rows.isEmpty { reader.scrollTo(0, anchor: .top) } }
                .onChange(of: rows.count) { index = min(index, max(0, rows.count - 1)) }
            }
            Divider()
            HStack {
                Label(tr("Auswählen", "Navigate"), systemImage: "arrow.up.arrow.down")
                Spacer()
                Label(tr("Ausführen", "Run"), systemImage: "return")
            }
            .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 18).padding(.vertical, 10)
        }
        .frame(width: 580, height: 410)
        .onAppear { searching = true }
    }

    private func result(_ row: Action, at i: Int) -> some View {
        let selected = i == index
        return Button { run(row) } label: {
            HStack(spacing: 10) {
                Image(systemName: row.symbol).frame(width: 21)
                Text(row.name).lineLimit(1).layoutPriority(1)
                if !row.detail.isEmpty {
                    Text(row.detail).lineLimit(1).truncationMode(.middle).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if query.isEmpty && recent.contains(row.id) {
                    Image(systemName: "clock").accessibilityLabel(tr("Zuletzt verwendet", "Recently used"))
                }
                Text(row.hint).font(.callout).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).frame(height: 37).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Color.accentColor.opacity(selected ? 0.21 : hover == i ? 0.09 : 0),
                    in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .leading) {
            if selected { Capsule().fill(.tint).frame(width: 3, height: 16) }
        }
        .onHover { inside in
            if inside { hover = i } else if hover == i { hover = nil }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
