// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import ImageIO
import SwiftUI

private struct GalleryState: Identifiable, Sendable {
    let titleID: UInt64
    let slot: Int
    let date: Date
    let bytes: Int
    let matchesBuild: Bool
    var name: String
    var note: String
    var pinned: Bool
    var id: String { "\(titleID)-\(slot)" }
    @MainActor var url: URL { SoraStates.url(titleID, slot) }
    @MainActor var preview: URL { url.appendingPathExtension("png") }
    @MainActor var key: String { SoraStates.metadata(titleID, slot) }
    var hexID: String { String(format: "%016llX", titleID) }

    static func isRegularFile(_ url: URL) -> Bool {
        let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        return values?.isRegularFile == true && values?.isSymbolicLink != true
    }

    /// Lists user slots 1–10 and the autosave (13). Undo backups (11, 12) are left alone.
    @MainActor static func all() throws -> [GalleryState] {
        let directory = SoraStates.directory
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: directory.path).compactMap { file in
            let parts = file.split(separator: ".")
            guard parts.count == 3, parts[2] == "cst", let id = UInt64(parts[0], radix: 16), id != 0,
                  let slot = Int(parts[1]), (1...10).contains(slot) || slot == 13 else { return nil }
            let url = SoraStates.url(id, slot)
            guard url.lastPathComponent == file, isRegularFile(url),
                  let info = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            else { return nil }
            let key = SoraStates.metadata(id, slot)
            let defaults = UserDefaults.standard
            return GalleryState(titleID: id, slot: slot,
                                date: info.contentModificationDate ?? .distantPast, bytes: info.fileSize ?? 0,
                                matchesBuild: FujiCoreController.shared().stateHeaderMatches(id, slot:slot),
                                name: defaults.string(forKey: key + ".name") ?? "",
                                note: defaults.string(forKey: key + ".note") ?? "",
                                pinned: defaults.bool(forKey: key + ".pin"))
        }
    }
}

private struct GalleryPreview: View {
    let state: GalleryState
    @ViewState private var image: CGImage?

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
            }
        }
        .task(id: "\(state.id)-\(state.date.timeIntervalSince1970)") {
            let url = state.preview
            guard GalleryState.isRegularFile(url) else { image = nil; return }
            image = await Task.detached(priority: .utility) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                kCGImageSourceThumbnailMaxPixelSize: 640]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value
        }
    }
}

struct SoraGallery: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var session: GameSessionStore
    @ViewState private var states: [GalleryState] = []
    @ViewState private var search = ""
    @ViewState private var editing: GalleryState?
    @ViewState private var removing: GalleryState?
    @ViewState private var message = ""

    init(library: LibraryStore, session: GameSessionStore) {
        self.library = library
        self.session = session
    }

    private var de: Bool { LocalizationStore.shared.resolvedLanguage == .german }
    private func tr(_ german: String, _ english: String) -> String { de ? german : english }
    private var stopped: Bool {
        !session.isPlaying && !session.isSwitching && !FujiCoreController.shared().isRunning()
    }

    private func games(_ id: UInt64) -> [FujiGameMetadata] {
        library.games.filter { $0.titleID == id }
    }
    private func title(_ state: GalleryState) -> String {
        games(state.titleID).first?.title ?? tr("Nicht in der Bibliothek", "Not in library") + " · " + state.hexID
    }
    private func slotLabel(_ slot: Int) -> String {
        slot == 13 ? "Auto" : tr("Platz ", "Slot ") + String(format: "%02d", slot)
    }

    /// Newest game first, newest state first within a game.
    private var groups: [(id: UInt64, states: [GalleryState])] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = states.filter { state in
            query.isEmpty || [title(state), state.name, state.note, slotLabel(state.slot)]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
        return Dictionary(grouping: matching, by: \.titleID)
            .map { (id: $0.key, states: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.states[0].date > $1.states[0].date }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("Speicherpunkte", "Save States")).font(.title2.bold())
                Spacer()
                TextField(tr("Suchen", "Search"), text: $search)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                Button(tr("Importieren …","Import…")) { importState() }.disabled(!stopped)
                Button { reload() } label: { Image(systemName: "arrow.clockwise") }
                    .help(tr("Neu laden", "Reload"))
                Button {
                    NSWorkspace.shared.open(SoraStates.directory)
                } label: { Image(systemName: "folder") }
                    .help(tr("Ordner im Finder öffnen", "Open folder in Finder"))
                    .disabled(!FileManager.default.fileExists(atPath: SoraStates.directory.path))
            }
            Text(tr("Zum Laden das Spiel starten, ⇧⌘S drücken und den Platz wählen. Speicherpunkte ersetzen keine Spielstände.",
                    "To restore, launch the game, press ⇧⌘S and choose the slot. States are separate from in-game saves."))
                .font(.callout).foregroundStyle(.secondary)
            if !stopped {
                Label(tr("Während der Emulation ist die Verwaltung gesperrt.",
                         "Management is locked while a game is running."), systemImage: "lock")
                    .font(.callout)
            }
            if !message.isEmpty {
                Text(message).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
            if groups.isEmpty {
                ContentUnavailableView(
                    search.isEmpty ? tr("Keine Speicherpunkte", "No save states") : tr("Keine Treffer", "No matches"),
                    systemImage: "clock.arrow.circlepath")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        ForEach(groups, id: \.id) { group in
                            VStack(alignment: .leading, spacing: 10) {
                                header(group.states[0], count: group.states.count)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 300), spacing: 14, alignment: .top)],
                                          alignment: .leading, spacing: 14) {
                                    ForEach(group.states) { card($0) }
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(minWidth: 520, maxWidth: .infinity, minHeight: 400, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { reload() }
        .onChange(of: session.isPlaying) { reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reload() }
        .sheet(item: $editing) { state in
            GalleryEditor(state: state, german: de) { name, note in
                guard verify(state) else { return }
                UserDefaults.standard.set(String(name.prefix(200)), forKey: state.key + ".name")
                UserDefaults.standard.set(String(note.prefix(200)), forKey: state.key + ".note")
                reload()
            }
        }
        .confirmationDialog(tr("Zustand in den Papierkorb legen?", "Move state to Trash?"),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { state in
            Button(tr("In den Papierkorb", "Move to Trash"), role: .destructive) { trash(state) }
            Button(tr("Abbrechen", "Cancel"), role: .cancel) {}
        } message: { state in
            Text(title(state) + " · " + slotLabel(state.slot) + "\n"
                 + tr("Name und Beschreibung werden entfernt.", "Its name and description will be removed."))
        }
    }

    private func header(_ state: GalleryState, count: Int) -> some View {
        let matches = games(state.titleID)
        return HStack(spacing: 10) {
            if let game = matches.first, let icon = library.iconImage(for: game) {
                Image(nsImage: icon).resizable().frame(width: 32, height: 32)
            }
            Text(title(state)).font(.headline).lineLimit(1)
            Text("\(count)").font(.caption).foregroundStyle(.secondary)
            Spacer()
            if matches.count == 1, let game = matches.first {
                Button(tr("Spiel starten", "Launch Game")) { launch(game) }.disabled(!stopped)
            } else if matches.count > 1 {
                // Copies sharing a title ID also share state slots; let the user pick the file.
                Menu(tr("Spiel starten", "Launch Game")) {
                    ForEach(matches, id: \.path) { game in
                        Button((game.path as NSString).lastPathComponent) { launch(game) }
                    }
                }.fixedSize().disabled(!stopped)
            }
        }
    }

    private func card(_ state: GalleryState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            GalleryPreview(state: state)
                .aspectRatio(5.0 / 6.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel(title(state) + ", " + slotLabel(state.slot))
            HStack {
                Text(slotLabel(state.slot)).monospacedDigit()
                if state.pinned { Image(systemName: "pin.fill").help(tr("Schreibgeschützt", "Pinned")) }
                Spacer()
                Menu {
                    Button(tr("Umbenennen …", "Rename…")) { editing = state }.disabled(!stopped)
                    if state.slot != 13 {
                        Button(state.pinned ? tr("Schutz aufheben", "Unpin") : tr("Schützen", "Pin")) {
                            guard verify(state) else { return }
                            UserDefaults.standard.set(!state.pinned, forKey: state.key + ".pin")
                            reload()
                        }.disabled(!stopped)
                    }
                    Button(tr("Exportieren …","Export…")) { exportState(state) }.disabled(!stopped)
                    Button(tr("Im Finder zeigen", "Reveal in Finder")) {
                        NSWorkspace.shared.activateFileViewerSelecting([state.url])
                    }
                    Divider()
                    Button(tr("In den Papierkorb …", "Move to Trash…"), role: .destructive) { removing = state }
                        .disabled(!stopped || state.pinned)
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel(tr("Aktionen", "Actions"))
            }
            Label(state.matchesBuild ? tr("Passende Version","Matching build") : tr("Version prüfen","Check version"),
                  systemImage:state.matchesBuild ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.caption).foregroundStyle(.secondary)
            if !state.name.isEmpty { Text(state.name).fontWeight(.semibold).lineLimit(1).help(state.name) }
            if !state.note.isEmpty {
                Text(state.note).font(.callout).lineLimit(2).help(state.note)
            }
            Text(state.date.formatted(date: .abbreviated, time: .shortened) + " · "
                 + ByteCountFormatter.string(fromByteCount: Int64(state.bytes), countStyle: .file))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }

    private func exportState(_ state: GalleryState) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = tr("Exportieren","Export")
        guard panel.runModal() == .OK, let folder = panel.url, verify(state) else { return }
        let target = folder.appendingPathComponent(state.url.lastPathComponent)
        do {
            try FileManager.default.copyItem(at:state.url,to:target)
            message = ""
        } catch { message = error.localizedDescription }
    }

    private func importState() {
        let panel = NSOpenPanel()
        panel.message = tr("Nur eigene .cst-Dateien mit unverändertem Namen wählen. Ein freier Platz wird verwendet.",
                           "Choose your own .cst file with its original name. Import uses an empty slot.")
        guard panel.runModal() == .OK, let source = panel.url, stopped else { return }
        let parts = source.lastPathComponent.split(separator:".")
        guard parts.count == 3, parts[2] == "cst", let id = UInt64(parts[0],radix:16), id != 0,
              !games(id).isEmpty, GalleryState.isRegularFile(source),
              let size = try? source.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              size > 0, size <= 512 * 1024 * 1024 else {
            message = tr("Datei oder Spiel nicht erkannt.","File or game not recognized.")
            return
        }
        let fm = FileManager.default
        guard let slot = (1...10).first(where:{ n in
            let url = SoraStates.url(id,n)
            return !fm.fileExists(atPath:url.path) && !fm.fileExists(atPath:url.appendingPathExtension("png").path)
                && !UserDefaults.standard.bool(forKey:SoraStates.metadata(id,n)+".pin")
        }) else { message = tr("Kein freier Platz.","No empty slot."); return }
        let url = SoraStates.url(id,slot)
        do {
            try fm.createDirectory(at:SoraStates.directory,withIntermediateDirectories:true)
            // Copy via a private staging file. link() publishes only if the destination is absent.
            let tmp = SoraStates.directory.appendingPathComponent(UUID().uuidString)
            try fm.copyItem(at:source,to:tmp)
            defer { try? fm.removeItem(at:tmp) }
            guard GalleryState.isRegularFile(tmp) else { throw CocoaError(.fileReadCorruptFile) }
            try fm.linkItem(at:tmp,to:url)
            guard FujiCoreController.shared().stateHeaderMatches(id,slot:slot) else {
                try fm.removeItem(at:url)
                message = tr("Spiel oder Version passt nicht.","Game or build mismatch.")
                return
            }
            reload()
        } catch { message = error.localizedDescription }
    }

    private func reload() {
        do {
            states = try GalleryState.all()
            message = ""
        } catch {
            states = []
            message = error.localizedDescription
        }
    }

    /// Rechecks at action time: nothing is running and the file is still the one shown.
    private func verify(_ state: GalleryState) -> Bool {
        let date = try? URL(fileURLWithPath: state.url.path)
            .resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        guard stopped, GalleryState.isRegularFile(state.url), date == state.date else {
            reload()
            message = tr("Der Zustand wurde geändert oder ein Spiel läuft.",
                         "The state changed or a game is running.")
            return false
        }
        return true
    }

    private func trash(_ state: GalleryState) {
        guard verify(state), !UserDefaults.standard.bool(forKey: state.key + ".pin") else { return }
        do {
            try FileManager.default.trashItem(at: state.url, resultingItemURL: nil)
            for suffix in [".name", ".note", ".pin"] { UserDefaults.standard.removeObject(forKey: state.key + suffix) }
            if GalleryState.isRegularFile(state.preview) {
                try FileManager.default.trashItem(at: state.preview, resultingItemURL: nil)
            }
            reload()
        } catch {
            reload()
            message = error.localizedDescription
        }
    }

    private func launch(_ game: FujiGameMetadata) {
        guard stopped else { return }
        guard FileManager.default.fileExists(atPath: game.path) else {
            message = tr("Die Spieldatei ist nicht erreichbar.", "The game file is unavailable.")
            return
        }
        session.launchGame(game)
    }
}

private struct GalleryEditor: View {
    let german: Bool
    let save: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @ViewState private var name: String
    @ViewState private var note: String

    init(state: GalleryState, german: Bool, save: @escaping (String, String) -> Void) {
        self.german = german
        self.save = save
        _name = ViewState(wrappedValue: state.name)
        _note = ViewState(wrappedValue: state.note)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(german ? "Zustand benennen" : "Name State").font(.headline)
            TextField("Name", text: $name)
            TextField(german ? "Beschreibung" : "Description", text: $note)
            HStack {
                Spacer()
                Button(german ? "Abbrechen" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(german ? "Sichern" : "Save") {
                    save(name, note)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20).frame(width: 360)
    }
}
