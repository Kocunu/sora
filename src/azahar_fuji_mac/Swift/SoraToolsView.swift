// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import UniformTypeIdentifiers

private struct CheatDraft {
    var name = ""
    var code = ""
    var notes = ""
    var enabled = false

    var valid: Bool {
        guard !name.isEmpty, name.count <= 256, !code.isEmpty, code.utf8.count <= 65536,
              !name.contains(where: { $0.isNewline || $0 == "\0" }),
              !notes.contains("\0"), !notes.contains("\r"),
              !notes.split(separator: "\n").contains(where: { $0.trimmingCharacters(in: .whitespaces) == "citra_enabled" })
        else { return false }
        let lines = code.split(separator: "\n")
        var dataLines = 0
        for line in lines {
            let bytes = Array(line.utf8)
            guard bytes.count == 17, bytes[8] == 32,
                  line.prefix(8).allSatisfy(\.isHexDigit), line.suffix(8).allSatisfy(\.isHexDigit),
                  let value = UInt32(line.suffix(8), radix: 16) else { return false }
            if dataLines > 0 { dataLines -= 1 }
            else if line.prefix(1).uppercased() == "E" { dataLines = (Int(value) + 7) / 8 }
        }
        return !lines.isEmpty && dataLines == 0
    }
}

struct SoraToolsView: View {
    @ObservedObject var session: GameSessionStore
    @Environment(\.dismiss) private var dismiss
    @ViewState private var entries = [CheatDraft]()
    @ViewState private var draft = CheatDraft()
    @ViewState private var selection: Int?
    @ViewState private var token = ""
    @ViewState private var pendingAction = ""
    @ViewState private var loaded = false
    @ViewState private var message = ""
    @ViewState private var confirmDelete = false
    @ViewState private var tagCopy: URL?
    private var de: Bool { LocalizationStore.shared.resolvedLanguage == .german }
    private var busy: Bool { !token.isEmpty }
    private var available: Bool {
        !session.isPaused && session.activeAppletSheet == nil && (session.activeGame?.titleID ?? 0) != 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(session.activeGame?.title ?? "SORA").font(.headline)
            Text(de ? "Nur offline verwenden. Fehlerhafte Cheats können Spielstände beschädigen."
                    : "Offline use only. Incorrect cheats may damage game saves.")
                .foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 14) {
                VStack {
                    List(selection: $selection) {
                        ForEach(entries.indices, id: \.self) { i in
                            Label(entries[i].name, systemImage: entries[i].enabled ? "checkmark.circle.fill" : "circle")
                                .tag(i)
                        }
                    }
                    .onChange(of: selection) { _, value in
                        draft = value.flatMap { entries.indices.contains($0) ? entries[$0] : nil } ?? CheatDraft()
                    }
                    HStack {
                        Button(de ? "Neu" : "New") { selection = nil; draft = CheatDraft() }
                        Button(de ? "Löschen" : "Delete", role: .destructive) { confirmDelete = true }
                            .disabled(selection == nil)
                        Spacer()
                    }
                }
                .frame(width: 212)
                editor
            }
            .disabled(!available || busy || !loaded)
            Divider()
            HStack {
                Button(de ? "amiibo laden…" : "Load amiibo…") { chooseTag() }
                Button(de ? "amiibo entfernen" : "Remove amiibo") { submit("eject") }
                if let tagCopy {
                    Button(de ? "Kopie zeigen" : "Show copy") {
                        NSWorkspace.shared.activateFileViewerSelecting([tagCopy])
                    }
                }
            }
            .disabled(!available || busy)
            Text(de ? "Bei der NFC-Abfrage eine BIN-Datei auswählen. Das Spiel schreibt nur in eine neue Kopie."
                    : "Choose a BIN at the NFC prompt. Game writes go to a new copy only.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Text(message).font(.callout).lineLimit(3)
                Spacer()
                if !loaded {
                    Button(de ? "Aktualisieren" : "Refresh") { submit("list") }
                        .disabled(!available || busy)
                }
                Button(de ? "Fertig" : "Done") { dismiss() }
            }
        }
        .padding(20)
        .frame(width: 680, height: 565)
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("SoraToolsResult"))) { receive($0) }
        .onAppear { submit("list") }
        .onChange(of: session.activeGame?.path) { _, _ in dismiss() }
        .alert(de ? "Cheat löschen?" : "Delete cheat?", isPresented: $confirmDelete) {
            Button(de ? "Abbrechen" : "Cancel", role: .cancel) {}
            Button(de ? "Löschen" : "Delete", role: .destructive) { submit("delete") }
        } message: { Text(draft.name) }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Name", text: $draft.name)
            Text("Gateway · XXXXXXXX YYYYYYYY").font(.caption.monospaced())
            TextEditor(text: $draft.code)
                .font(.system(.body, design: .monospaced))
                .disableAutocorrection(true)
                .border(Color.secondary.opacity(0.3))
            TextField(de ? "Notizen" : "Notes", text: $draft.notes, axis: .vertical)
                .lineLimit(1...3)
            Toggle(de ? "Aktiviert" : "Enabled", isOn: $draft.enabled)
            HStack {
                Spacer()
                Button(de ? "Speichern und anwenden" : "Save and apply") {
                    submit(selection == nil ? "add" : "edit")
                }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func submit(_ action: String, path: String? = nil) {
        guard !busy, available, let title = session.activeGame?.titleID else { return }
        let id = UUID().uuidString
        var request: [String: Any] = ["id": id, "title": title, "action": action, "index": selection ?? -1]
        if action == "add" || action == "edit" {
            var clean = draft
            clean.name = clean.name.trimmingCharacters(in: .whitespacesAndNewlines)
            clean.code = clean.code.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
            guard clean.valid else {
                message = de ? "Namen und Gateway-Code prüfen. Pro Zeile zwei Gruppen mit je acht Hex-Zeichen."
                             : "Check the name and Gateway code. Use two groups of eight hex digits per line."
                return
            }
            request["name"] = clean.name
            request["code"] = clean.code
            request["notes"] = clean.notes
            request["enabled"] = clean.enabled
        }
        if let path { request["path"] = path }
        guard SoraToolsSubmit(request) else { message = failure("session"); return }
        token = id
        pendingAction = action
        message = ""
    }

    private func receive(_ note: Notification) {
        guard let info = note.userInfo, info["id"] as? String == token else { return }
        token = ""
        if let error = info["error"] as? String, !error.isEmpty { message = failure(error); return }
        switch pendingAction {
        case "load": message = de ? "amiibo geladen" : "amiibo loaded"
        case "eject": message = de ? "amiibo entfernt" : "amiibo removed"
        default:
            guard let rows = info["entries"] as? [[String: Any]] else { message = failure("format"); return }
            entries = rows.map {
                CheatDraft(name: $0["name"] as? String ?? "", code: $0["code"] as? String ?? "",
                           notes: $0["notes"] as? String ?? "", enabled: $0["enabled"] as? Bool ?? false)
            }
            loaded = true
            if pendingAction == "add" { selection = entries.indices.last }
            if pendingAction == "delete" { selection = nil; draft = CheatDraft() }
            if pendingAction != "list" { message = de ? "Gespeichert" : "Saved" }
        }
    }

    private func chooseTag() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "bin") ?? .data]
        guard panel.runModal() == .OK, let source = panel.url, available else { return }
        do {
            let values = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true, [540, 572].contains(values.fileSize ?? 0) else {
                message = failure("tag")
                return
            }
            let folder = URL.applicationSupportDirectory.appendingPathComponent("SORA/amiibo")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard folder.resolvingSymlinksInPath().path == folder.path else { throw CocoaError(.fileWriteNoPermission) }
            let dest = folder.appendingPathComponent(UUID().uuidString + ".bin")
            let data = try Data(contentsOf: source)
            try data.write(to: dest, options: .withoutOverwriting)
            tagCopy = dest
            submit("load", path: dest.path)
        } catch { message = error.localizedDescription }
    }

    private func failure(_ key: String) -> String {
        switch key {
        case "session": de ? "Spiel starten oder fortsetzen und erneut versuchen." : "Start or resume the game and retry."
        case "search": de ? "Das Spiel sucht gerade kein amiibo." : "The game is not searching for an amiibo."
        case "active": de ? "Ein amiibo ist bereits aktiv." : "An amiibo is already active."
        case "absent": de ? "Kein amiibo aktiv." : "No active amiibo."
        case "tag": de ? "BIN-Datei prüfen (540 oder 572 Byte)." : "Check the BIN file (540 or 572 bytes)."
        case "online": de ? "Cheats nur offline verfügbar." : "Cheats are available offline only."
        case "write": de ? "Cheats konnten nicht gespeichert werden." : "Unable to save cheats."
        case "format": de ? "Cheat-Datei nicht lesbar." : "Unreadable cheat file."
        case "nfc": de ? "NFC nicht verfügbar." : "NFC is unavailable."
        default: de ? "Aktion fehlgeschlagen." : "Operation failed."
        }
    }
}
