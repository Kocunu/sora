// SORA contributors, 2026
// SPDX-License-Identifier: GPL-2.0-or-later

import AppKit
import Darwin
import SwiftUI

private enum ImportGroup: String, CaseIterable, Sendable {
    case saves, extras, content, mods, textures

    func label(_ de: Bool) -> String {
        switch self {
        case .saves: return de ? "Spielstände (SD)" : "In-game saves (SD)"
        case .extras: return de ? "Zusatzdaten (SD)" : "Extra data (SD)"
        case .content: return de ? "Installierte Spiele, Updates und DLC" : "Installed games, updates and DLC"
        case .mods: return "Mods"
        case .textures: return de ? "Eigene Texturen" : "Custom textures"
        }
    }

    var roots: [String] {
        // Matches the virtual SD card IDs in core/hle/service/fs/archive.h.
        let id = String(repeating: "0", count: 32)
        let sd = "sdmc/Nintendo 3DS/\(id)/\(id)"
        switch self {
        case .saves: return [sd + "/title/00040000"]
        case .extras: return [sd + "/extdata/00000000"]
        case .content: return ["00040000", "0004000e", "0004008c"].map { sd + "/title/" + $0 }
        case .mods: return ["load/mods"]
        case .textures: return ["load/textures"]
        }
    }
}

private struct SoraImport: Sendable {
    let source: URL
    let destination: URL
    let selected: Set<ImportGroup>
    let de: Bool

    enum Failure: Error { case unsafeItem, io }

    private func isDirectory(_ url: URL) throws -> Bool {
        var info = stat()
        guard fstatat(AT_FDCWD, url.path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        switch info.st_mode & S_IFMT {
        case S_IFDIR: return true
        case S_IFREG: return false
        default: throw Failure.unsafeItem
        }
    }

    private func items(_ dir: URL) throws -> [String] {
        guard try isDirectory(dir) else { throw Failure.unsafeItem }
        return try FileManager.default.contentsOfDirectory(atPath: dir.path).filter {
            $0 != ".DS_Store" && !$0.hasPrefix("._")
        }
    }

    private func copyTree(_ from: URL, _ to: URL, depth: Int = 0) throws -> Int {
        guard depth < 96 else { throw Failure.unsafeItem }
        if try isDirectory(from) {
            guard mkdir(to.path, 0o700) == 0 else { throw Failure.io }
            var count = 0
            for name in try items(from) {
                count += try copyTree(from.appendingPathComponent(name), to.appendingPathComponent(name),
                                      depth: depth + 1)
            }
            return count
        }
        let input = open(from.path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard input >= 0 else { throw Failure.io }
        defer { close(input) }
        var info = stat()
        guard fstat(input, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw Failure.unsafeItem }
        let output = open(to.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW_ANY, 0o600)
        guard output >= 0 else { throw Failure.io }
        defer { close(output) }
        guard fcopyfile(input, output, nil, copyfile_flags_t(COPYFILE_DATA)) == 0,
              fsync(output) == 0 else { throw Failure.io }
        return 1
    }

    // Publish a complete title component or leave the old component untouched.
    private func publish(_ relative: String) throws -> Bool {
        let from = source.appendingPathComponent(relative)
        guard try isDirectory(from) else { throw Failure.unsafeItem }
        var parent = destination
        let parts = relative.split(separator: "/")
        for part in parts.dropLast() {
            parent.appendPathComponent(String(part))
            if mkdir(parent.path, 0o700) != 0 && errno != EEXIST { throw Failure.io }
            guard try isDirectory(parent) else { throw Failure.unsafeItem }
        }
        let target = destination.appendingPathComponent(relative)
        var info = stat()
        if lstat(target.path, &info) == 0 { return false }
        guard errno == ENOENT else { throw Failure.io }
        let stage = destination.appendingPathComponent(".import-" + UUID().uuidString)
        guard mkdir(stage.path, 0o700) == 0 else { throw Failure.io }
        defer { try? FileManager.default.removeItem(at: stage) }
        let payload = stage.appendingPathComponent("payload")
        guard try copyTree(from, payload) > 0 else { return false }
        if renamex_np(payload.path, target.path, UInt32(RENAME_EXCL)) == 0 { return true }
        if errno == EEXIST { return false }
        throw Failure.io
    }

    func run() -> String {
        guard (try? isDirectory(source)) == true, (try? isDirectory(destination)) == true,
              source.standardizedFileURL.path.lowercased() != destination.standardizedFileURL.path.lowercased()
        else { return de ? "Ungültiger Quell- oder Zielordner." : "Invalid source or destination folder." }
        var report = [de ? "Kopiert · Vorhanden/leer · Fehler" : "Copied · Existing/empty · Errors"]
        for group in ImportGroup.allCases where selected.contains(group) {
            var copied = 0, skipped = 0, errors = 0
            for root in group.roots {
                do {
                    for title in try items(source.appendingPathComponent(root)) where !title.hasPrefix(".") {
                        guard title.count == (root.hasPrefix("load/") ? 16 : 8),
                              title.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { errors += 1; continue }
                        var path = root + "/" + title
                        if group == .saves { path += "/data" }
                        if group == .content { path += "/content" }
                        do {
                            if try publish(path) { copied += 1 } else { skipped += 1 }
                        } catch let e as POSIXError where e.code == .ENOENT {
                            // A cartridge save usually has no installed content and vice versa.
                        } catch { errors += 1 }
                    }
                } catch let e as POSIXError where e.code == .ENOENT {
                    continue
                } catch { errors += 1 }
            }
            report.append("\(group.label(de))    \(copied) · \(skipped) · \(errors)")
        }
        return report.joined(separator: "\n")
    }
}

struct SoraMigrationView: View {
    @ObservedObject var settings: SettingsStore
    @ViewState private var preferences = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var language = LocalizationStore.shared
    @ViewState private var source = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Azahar")
    @ViewState private var selected = Set<ImportGroup>()
    @ViewState private var busy = false
    @ViewState private var report = ""
    private var de: Bool { language.resolvedLanguage == .german }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(de ? "Azahar-Daten übernehmen" : "Import Azahar data").font(.title2.bold())
            Text(de ? "Beende Azahar und Fuji vor dem Kopieren. Vorhandene Daten in SORA bleiben erhalten. Verknüpfungen werden abgelehnt." :
                 "Quit Azahar and Fuji before copying. Existing SORA data is preserved. Symbolic links are rejected.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(source.path).lineLimit(1).truncationMode(.middle).help(source.path)
                Spacer()
                Button(de ? "Quelle wählen…" : "Choose source…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.resolvesAliases = false
                    if panel.runModal() == .OK, let url = panel.url { source = url; report = "" }
                }
            }.disabled(busy)
            Divider()
            ForEach(ImportGroup.allCases, id: \.self) { group in
                Toggle(group.label(de), isOn: Binding(get: { selected.contains(group) }, set: { enabled in
                    if enabled { selected.insert(group) } else { selected.remove(group) }
                    report = ""
                })).disabled(busy)
            }
            Toggle(de ? "Fehlende Belegungen und Optionen aus lokalen Fuji-Einstellungen" :
                   "Missing bindings and options from local Fuji preferences", isOn: $preferences)
                .disabled(busy).onChange(of: preferences) { report = "" }
            Text(de ? "Nur Standardordner der virtuellen SD-Karte. ROM-Ordner separat hinzufügen. Spielversionen werden nicht geprüft." :
                 "Standard virtual SD folders only. Add ROM folders separately. Game versions are not checked.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !report.isEmpty { Text(report).monospacedDigit().textSelection(.enabled) }
            Divider()
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(language.strings.done) { dismiss() }.disabled(busy).keyboardShortcut(.cancelAction)
                Button(de ? "Kopieren" : "Copy") { start() }
                    .disabled(busy || (selected.isEmpty && !preferences)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 520).interactiveDismissDisabled(busy)
    }

    private func start() {
        let core = FujiCoreController.shared()
        guard !core.isRunning(), let path = core.defaultUserDirectoryPath(), !path.isEmpty else {
            report = de ? "Bitte zuerst das Spiel beenden." : "Stop emulation first."
            return
        }
        let job = SoraImport(source: source, destination: URL(fileURLWithPath: path), selected: selected, de: de)
        busy = true
        report = ""
        Task {
            if !selected.isEmpty {
                report = await Task.detached(priority: .utility) { job.run() }.value
            }
            if preferences {
                let count = settings.importFujiPreferences()
                if !report.isEmpty { report += "\n" }
                report += count < 0 ? (de ? "Spiel läuft. Optionen übersprungen." : "Game running. Options skipped.") :
                    (de ? "Aus Fuji übernommen      " : "Imported from Fuji      ") + String(count)
            }
            busy = false
        }
    }
}
