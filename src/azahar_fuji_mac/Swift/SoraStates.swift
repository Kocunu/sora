// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Combine
import SwiftUI

@MainActor
final class SoraStates: ObservableObject {
    @Published var showing = false
    @Published var working = false
    @Published var notice = ""
    @Published var revision = 0
    private var toast: Task<Void, Never>?
    private var pendingID: UInt64?
    var de: Bool { LocalizationStore.shared.resolvedLanguage == .german }
    static func quickSlot(_ id: UInt64) -> Int {
        let slot = UserDefaults.standard.integer(forKey: "sora.quickSlot." + String(id))
        return (1...10).contains(slot) ? slot : 1
    }
    func quick(load: Bool, session: GameSessionStore) {
        guard let id = session.activeGame?.titleID else { return }
        request(Self.quickSlot(id), load: load, session: session)
    }
    static let directory = URL.applicationSupportDirectory.appending(path: "SORA/states")
    static func url(_ id: UInt64, _ slot: Int) -> URL {
        directory.appending(path: String(format: "%016llX.%02d.cst", id, slot))
    }
    static func metadata(_ id: UInt64, _ slot: Int) -> String {
        "sora.state." + url(id, slot).lastPathComponent
    }
    func reset() {
        pendingID = nil
        working = false
        showing = false
        notice = ""
    }
    func report(_ message: String) {
        toast?.cancel()
        notice = message
        toast = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.notice = "" }
        }
    }
    func request(_ slot: Int, load: Bool, session: GameSessionStore, automatic: Bool = false) {
        guard let game = session.activeGame, game.titleID != 0, !working,
              !session.isPaused, session.activeAppletSheet == nil else {
            if !automatic { report(de ? "Kein aktives Spiel mit Titel-ID" : "No active game with a title ID") }
            return
        }
        guard session.supportsStates else {
            if !automatic { report(LocalizationStore.shared.sora("saveUnsupported")) }
            return
        }
        let id = game.titleID
        let key = Self.metadata(id, slot)
        let url = Self.url(id, slot)
        let exists = FileManager.default.fileExists(atPath: url.path)
        if load && !exists { report(de ? "Platz ist leer" : "Slot is empty"); return }
        if !load && exists && UserDefaults.standard.bool(forKey: key + ".pin") {
            report(de ? "Platz geschützt" : "Slot is pinned")
            return
        }
        if !automatic && (load || exists) {
            let alert = NSAlert()
            alert.messageText = load ? (de ? "Zustand laden?" : "Load state?")
                : (de ? "Platz \(slot) überschreiben?" : "Replace slot \(slot)?")
            alert.informativeText = load
                ? (de ? "SORA sichert vorher die laufende Sitzung. Späteres Speichern im Spiel kann neuere Spielstände ersetzen." : "SORA backs up the session first. Saving in-game afterwards may replace newer game progress.")
                : (de ? "Der bisherige Zustand wird ersetzt." : "This replaces the previous state.")
            if load, let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
                alert.informativeText += "\n" + date.formatted()
            }
            alert.addButton(withTitle: de ? "Fortfahren" : "Continue")
            alert.addButton(withTitle: de ? "Abbrechen" : "Cancel").keyEquivalent = "\u{1b}"
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        guard session.activeGame?.titleID == id, FujiCoreController.shared().requestState(slot, load: load) else {
            report(de ? "Emulation ist beschäftigt" : "Emulator is busy")
            return
        }
        pendingID = id
        working = true
        report(load ? (de ? "Laden …" : "Loading…") : (de ? "Speichern …" : "Saving…"))
    }
    func finish(_ note: Notification, session: GameSessionStore) {
        guard let id = pendingID, session.activeGame?.titleID == id,
              let command = note.userInfo?["command"] as? Int else { return }
        pendingID = nil
        working = false
        if let message = note.userInfo?["error"] as? String, !message.isEmpty {
            let german = [
                "Incompatible SORA build.": "Der Zustand stammt aus einer inkompatiblen SORA-Version.",
                "Save state checksum mismatch.": "Die Prüfsumme des Zustands stimmt nicht überein.",
                "Invalid savestate": "Ungültiger oder inkompatibler Speicherzustand.",
                "State requires the original game file, update, renderer and CPU configuration.": "Bitte die ursprüngliche Spieldatei, das Update, den Renderer und die CPU-Einstellungen verwenden."
            ]
            report(de ? german[message] ?? message : message)
            return
        }
        revision += 1
        if command < 0 {
            report(de ? "Zustand geladen" : "State restored")
        } else {
            let target = Self.url(id, command).appendingPathExtension("png")
            try? FileManager.default.removeItem(at: target)
            if !session.isCapturingScreenshot {
                FujiCoreController.shared().captureScreenshot(to: target) { [weak self] _, _ in
                    Task { @MainActor in self?.revision += 1 }
                }
            }
            report(de ? "Zustand gespeichert" : "State saved")
        }
    }
    func undoSlot(_ id: UInt64) -> Int {
        func modified(_ slot: Int) -> Date {
            (try? Self.url(id, slot).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        return modified(12) > modified(11) ? 12 : 11
    }
}

private struct StateRow: View {
    @ObservedObject var store: SoraStates
    @ObservedObject var session: GameSessionStore
    let id: UInt64
    let slot: Int
    @ViewState private var removing = false
    var de: Bool { store.de }
    var file: URL { SoraStates.url(id, slot) }
    var key: String { SoraStates.metadata(id, slot) }
    var pinned: Bool { UserDefaults.standard.bool(forKey: key + ".pin") }
    func field(_ suffix: String) -> Binding<String> {
        Binding(get: { UserDefaults.standard.string(forKey: key + suffix) ?? "" },
                set: { UserDefaults.standard.set(String($0.prefix(200)), forKey: key + suffix); store.revision += 1 })
    }
    var body: some View {
        let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        HStack(spacing: 12) {
            Text(slot == 13 ? "Auto" : String(format: "%02d", slot)).monospacedDigit().frame(width: 38)
            if let date {
                if let picture = NSImage(contentsOf: file.appendingPathExtension("png")) {
                    Image(nsImage: picture).resizable().scaledToFit().frame(width: 68, height: 66)
                }
                VStack(alignment: .leading) {
                    TextField("Name", text: field(".name")).font(.headline)
                    TextField(de ? "Beschreibung" : "Description", text: field(".note"))
                    Text(date.formatted()).font(.caption).foregroundStyle(.secondary)
                }.textFieldStyle(.plain)
                if slot != 13 {
                    Button {
                        UserDefaults.standard.set(!pinned, forKey: key + ".pin")
                        store.revision += 1
                    } label: { Image(systemName: pinned ? "pin.fill" : "pin") }
                    .help(de ? "Schreibschutz" : "Protect from changes")
                }
                Button(de ? "Laden" : "Load") { store.request(slot, load: true, session: session) }
                Button(role: .destructive) { removing = true } label: { Image(systemName: "trash") }
                    .disabled(pinned)
            } else {
                Text(de ? "Leer" : "Empty").foregroundStyle(.secondary)
                Spacer()
            }
            if slot != 13 {
                Button(de ? "Speichern" : "Save") { store.request(slot, load: false, session: session) }
                    .disabled(pinned)
            }
        }
        .padding(.vertical, 6)
        .disabled(store.working)
        .confirmationDialog(de ? "Zustand löschen?" : "Delete state?", isPresented: $removing, titleVisibility: .visible) {
            Button(de ? "Löschen" : "Delete", role: .destructive) {
                do {
                    try FileManager.default.trashItem(at: file, resultingItemURL: nil)
                    try? FileManager.default.removeItem(at: file.appendingPathExtension("png"))
                    for suffix in [".name", ".note", ".pin"] { UserDefaults.standard.removeObject(forKey: key + suffix) }
                    store.revision += 1
                } catch { store.report(error.localizedDescription) }
            }
        }
    }
}

struct SoraStateManager: View {
    @ObservedObject var store: SoraStates
    @ObservedObject var session: GameSessionStore
    @AppStorage("sora.autoState") var auto = false
    @AppStorage("sora.autoMinutes") var minutes = 10
    @AppStorage("sora.saveKey") var save = "s"
    @AppStorage("sora.loadKey") var load = "l"
    var de: Bool { store.de }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(session.activeGame?.title ?? "SORA").font(.title2.bold())
                Spacer()
                Button(de ? "Fertig" : "Done") { store.showing = false }.keyboardShortcut(.defaultAction)
            }
            Text(de ? "Schnellzugriff pro Spiel. Zustände ersetzen keine Spielstände." : "Quick slot per game. States are separate from in-game saves.")
                .foregroundStyle(.secondary)
            HStack {
                if let id = session.activeGame?.titleID {
                    Picker(de ? "Platz" : "Slot", selection: Binding(
                        get: { SoraStates.quickSlot(id) },
                        set: { UserDefaults.standard.set($0, forKey: "sora.quickSlot." + String(id)); store.revision += 1 }
                    )) {
                        ForEach(1...10, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                    }.fixedSize()
                }
                Toggle(de ? "Automatisch" : "Autosave", isOn: $auto)
                Picker("", selection: $minutes) {
                    ForEach([5, 10, 15, 30], id: \.self) { Text("\($0) min").tag($0) }
                }.labelsHidden().disabled(!auto).fixedSize()
                Spacer()
                Picker(de ? "Sichern" : "Save", selection: $save) {
                    ForEach(["s","j","u","1"].filter { $0 != load }, id: \.self) { Text("⌘" + $0.uppercased()) }
                }.fixedSize()
                Picker(de ? "Laden" : "Load", selection: $load) {
                    ForEach(["l","j","y","2"].filter { $0 != save }, id: \.self) { Text("⌘" + $0.uppercased()) }
                }.fixedSize()
            }
            if let id = session.activeGame?.titleID {
                List(Array(1...10) + [13], id: \.self) { slot in
                    StateRow(store: store, session: session, id: id, slot: slot)
                }.disabled(store.working)
                HStack {
                    Button(de ? "Vorherigen Zustand laden" : "Restore previous state") {
                        store.request(store.undoSlot(id), load: true, session: session)
                    }.disabled(store.working || !FileManager.default.fileExists(atPath: SoraStates.url(id, store.undoSlot(id)).path))
                    Text(store.notice).foregroundStyle(.secondary)
                }
            }
        }.padding(20).frame(minWidth: 690, minHeight: 470)
    }
}
