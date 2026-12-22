// SPDX-License-Identifier: GPL-2.0-or-later
import AppKit
import Darwin
import CryptoKit
import SwiftUI

private struct RecoveryItem: Identifiable, Sendable {
    let source: URL
    let timestamp: Int64
    let target: URL?
    var id: String { source.path }
    var date: Date { Date(timeIntervalSince1970: Double(timestamp) / 1000) }

    func label(_ de: Bool) -> String {
        source.lastPathComponent == "data"
            ? (de ? "Spielstände" : "Save data")
            : (de ? "Zusatzdaten" : "Extra data")
    }
}

private struct RecoveryStore: Sendable {
    let root: URL
    let title: UInt64
    let savePath: String
    let extraPath: String
    private var backups: URL {
        root.appendingPathComponent(String(format: "Backups/%016llX", title), isDirectory: true)
    }

    private func destination(_ part: String) -> URL? {
        let zero = String(repeating: "0", count: 32)
        let sd = root.appendingPathComponent("sdmc/Nintendo 3DS/\(zero)/\(zero)", isDirectory: true)
        if part == "data" {
            let suffix = String(format: "title/%08x/%08x/data", UInt32(title >> 32), UInt32(truncatingIfNeeded: title))
            let folder = sd.appendingPathComponent(suffix, isDirectory: true)
            guard savePath.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ==
                    (folder.path + "/00000001").dropFirst(), savePath.hasPrefix("/") else { return nil }
            return folder
        }
        let prefix = sd.path + "/extdata/"
        guard extraPath.hasPrefix(prefix) else { return nil }
        let ids = extraPath.dropFirst(prefix.count).split(separator: "/")
        guard ids.count == 2, ids.allSatisfy({ $0.count == 8 && $0.allSatisfy { $0.isASCII && $0.isHexDigit } })
        else { return nil }
        return URL(fileURLWithPath: extraPath, isDirectory: true)
    }

    private func kind(_ url: URL) throws -> mode_t? {
        var info = stat()
        guard fstatat(AT_FDCWD, url.path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0 else {
            if errno == ENOENT { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return info.st_mode & S_IFMT
    }

    func entries() throws -> [RecoveryItem] {
        guard title != 0, try kind(backups) == S_IFDIR else { return [] }
        var result: [RecoveryItem] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: backups.path) {
            guard name.count == 13, let stamp = Int64(name), String(stamp) == name else { continue }
            for part in ["data", "extdata"] {
                let source = backups.appendingPathComponent(name + "/" + part, isDirectory: true)
                guard (try? kind(source)) == S_IFDIR else { continue }
                result.append(RecoveryItem(source: source, timestamp: stamp, target: destination(part)))
            }
        }
        return result.sorted { $0.timestamp > $1.timestamp }
    }

    private func verify(_ directory: URL, depth: Int = 0) throws -> Int {
        guard depth < 96, try kind(directory) == S_IFDIR else { throw CocoaError(.fileReadNoPermission) }
        var files = 0
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) {
            let child = directory.appendingPathComponent(name)
            switch try kind(child) {
            case S_IFDIR: files += try verify(child, depth: depth + 1)
            case S_IFREG: if name != ".DS_Store" { files += 1 }
            default: throw CocoaError(.fileReadNoPermission)
            }
        }
        return files
    }

    // The exported folder contains only the permanent SD archive and its
    // sibling format metadata. Manifest paths are compared, never opened.
    private struct Manifest: Codable, Equatable {
        let version: Int
        let titleID: String
        let entries: [String: String]
    }

    private var titleHex: String { String(format: "%016llX", title) }
    private let manifestName = "SORA-save.json"

    private func reader(_ file: URL) throws -> FileHandle {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else {
            close(fd)
            throw CocoaError(.fileReadNoPermission)
        }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    private func readManifest(_ folder: URL) throws -> Manifest {
        let file = try reader(folder.appendingPathComponent(manifestName))
        defer { try? file.close() }
        let limit = 8 << 20
        guard let data = try file.read(upToCount: limit + 1), data.count <= limit,
              let value = try? JSONDecoder().decode(Manifest.self, from: data),
              value.version == 1 else { throw CocoaError(.fileReadCorruptFile) }
        guard value.titleID == titleHex else { throw TransferIssue.title }
        return value
    }

    private func inventory(_ source: URL, copyingTo output: URL? = nil) throws -> Manifest {
        var entries: [String: String] = [:]
        var budget = 4 << 30
        var hasData = false
        func visit(_ input: URL, _ destination: URL?, _ prefix: String, _ depth: Int) throws {
            guard depth < 64, try kind(input) == S_IFDIR else { throw CocoaError(.fileReadNoPermission) }
            if let destination, mkdir(destination.path, 0o700) != 0 { throw CocoaError(.fileWriteNoPermission) }
            for name in try FileManager.default.contentsOfDirectory(atPath: input.path) where name != ".DS_Store" {
                let key = prefix + name
                let child = input.appendingPathComponent(name)
                let target = destination?.appendingPathComponent(name)
                let type = try kind(child)
                guard entries.count < 16384, entries[key] == nil, key.utf8.count <= 400,
                      depth > 0 || (name == "00000001" && type == S_IFDIR) ||
                          (name == "00000001.metadata" && type == S_IFREG)
                else { throw CocoaError(.fileReadCorruptFile) }
                if type == S_IFDIR {
                    entries[key] = "directory"
                    try visit(child, target, key + "/", depth + 1)
                    continue
                }
                guard type == S_IFREG else { throw CocoaError(.fileReadNoPermission) }
                let file = try reader(child)
                defer { try? file.close() }
                var writer: FileHandle?
                if let target {
                    let fd = open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW_ANY, 0o600)
                    guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
                    writer = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                }
                var hash = SHA256()
                while let data = try file.read(upToCount: 256 << 10), !data.isEmpty {
                    budget -= data.count
                    guard budget >= 0 else { throw CocoaError(.fileReadTooLarge) }
                    hash.update(data: data)
                    try writer?.write(contentsOf: data)
                    if depth > 0 { hasData = true }
                }
                try writer?.close()
                entries[key] = Data(hash.finalize()).base64EncodedString()
            }
        }
        try visit(source, output, "", 0)
        guard hasData else { throw CocoaError(.fileReadCorruptFile) }
        return Manifest(version: 1, titleID: titleHex, entries: entries)
    }

    enum TransferIssue: Error { case title, folder, unsupported }

    func transfer(folder: URL, importing: Bool,
                  allowed: @MainActor @Sendable () -> Bool) async throws -> RecoveryItem {
        guard title >> 32 == 0x00040000, let live = destination("data") else { throw TransferIssue.unsupported }
        guard folder.isFileURL, try kind(folder) == S_IFDIR,
              !folder.standardizedFileURL.pathComponents.starts(with: root.standardizedFileURL.pathComponents,
                  by: { $0.caseInsensitiveCompare($1) == .orderedSame }) else { throw TransferIssue.folder }
        let expected = importing ? try readManifest(folder) : nil
        if importing {
            for directory in [root.appendingPathComponent("Backups"), backups] {
                if mkdir(directory.path, 0o700) != 0 && errno != EEXIST { throw CocoaError(.fileWriteNoPermission) }
                guard try kind(directory) == S_IFDIR else { throw CocoaError(.fileWriteNoPermission) }
            }
        }
        let parent = importing ? backups : folder
        let stage = parent.appendingPathComponent(".sora-" + UUID().uuidString, isDirectory: true)
        guard mkdir(stage.path, 0o700) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { try? FileManager.default.removeItem(at: stage) }
        let source = importing ? folder.appendingPathComponent("data") : live
        let copied = stage.appendingPathComponent("data")
        let manifest = try inventory(source, copyingTo: copied)
        guard expected == nil || expected == manifest, try inventory(copied) == manifest else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let encoded = try JSONEncoder().encode(manifest)
        guard encoded.count <= 8 << 20 else { throw CocoaError(.fileReadTooLarge) }
        try encoded.write(to: stage.appendingPathComponent(manifestName), options: .withoutOverwriting)
        return try await MainActor.run {
            let stamp = Int64(Date().timeIntervalSince1970 * 1000)
            let slot = parent.appendingPathComponent(importing ? String(stamp) : "SORA-\(titleHex)-\(stamp)", isDirectory: true)
            guard allowed(), try kind(stage) == S_IFDIR,
                  renamex_np(stage.path, slot.path, UInt32(RENAME_EXCL)) == 0 else {
                throw CocoaError(.fileWriteNoPermission)
            }
            return RecoveryItem(source: slot.appendingPathComponent("data", isDirectory: true),
                                timestamp: stamp, target: live)
        }
    }

    func restore(_ item: RecoveryItem, allowed: @MainActor @Sendable () -> Bool) async throws {
        let part = item.source.lastPathComponent
        guard let target = item.target, target == destination(part),
              item.source.path == backups.path + "/\(item.timestamp)/" + part,
              try verify(item.source) > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let fm = FileManager.default
        let staging = backups.appendingPathComponent("." + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        let payload = staging.appendingPathComponent(part, isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        try fm.copyItem(at: item.source, to: payload)
        guard try verify(payload) > 0 else { throw CocoaError(.fileReadCorruptFile) }

        let slot = item.source.deletingLastPathComponent()
        if part == "data", try kind(slot.appendingPathComponent(manifestName)) != nil {
            guard try readManifest(slot) == inventory(payload) else { throw CocoaError(.fileReadCorruptFile) }
        }

        var parent = root
        for name in target.deletingLastPathComponent().pathComponents.dropFirst(root.pathComponents.count) {
            parent.appendPathComponent(name, isDirectory: true)
            if try kind(parent) == nil { try fm.createDirectory(at: parent, withIntermediateDirectories: false) }
            guard try kind(parent) == S_IFDIR else { throw CocoaError(.fileWriteNoPermission) }
        }
        let existing = try kind(target) != nil
        if existing { _ = try verify(target) }
        // Only the final publish runs on the main actor, serialized with game launch.
        try await MainActor.run {
            guard allowed(), try kind(parent) == S_IFDIR,
                  try kind(target) == (existing ? S_IFDIR : nil), try kind(payload) == S_IFDIR
            else { throw CocoaError(.fileWriteNoPermission) }
            if existing {
                // Place the complete copy in a fresh backup slot first. Atomic
                // exchange leaves the old live tree in that slot, outside cleanup.
                let stamp = String(Int64(Date().timeIntervalSince1970 * 1000))
                let slot = backups.appendingPathComponent(stamp, isDirectory: true)
                guard mkdir(slot.path, 0o700) == 0 else { throw CocoaError(.fileWriteNoPermission) }
                let swap = slot.appendingPathComponent(part, isDirectory: true)
                guard renamex_np(payload.path, swap.path, UInt32(RENAME_EXCL)) == 0,
                      renamex_np(swap.path, target.path, UInt32(RENAME_SWAP)) == 0
                else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            } else if renamex_np(payload.path, target.path, UInt32(RENAME_EXCL)) != 0 {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
    }
}

struct SoraSaveRecovery: View {
    let titleID: UInt64
    let paths: FujiGamePathsInfo
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var language = LocalizationStore.shared
    @ViewState private var items: [RecoveryItem] = []
    @ViewState private var pending: RecoveryItem?
    @ViewState private var busy = true
    @ViewState private var message = ""
    private var de: Bool { language.resolvedLanguage == .german }

    private func refresh(restoring item: RecoveryItem? = nil) async {
        busy = true
        defer { busy = false }
        let store = RecoveryStore(root: URL.applicationSupportDirectory.appendingPathComponent("SORA"),
                                  title: titleID, savePath: paths.saveDataPath, extraPath: paths.extdataPath)
        do {
            if let item {
                guard !FujiCoreController.shared().isRunning() else {
                    message = de ? "Bitte zuerst das Spiel beenden." : "Stop emulation first."
                    return
                }
                message = ""
                try await Task.detached {
                    try await store.restore(item) { !FujiCoreController.shared().isRunning() }
                }.value
                message = de ? "Wiederherstellung abgeschlossen." : "Restore completed."
            }
            items = try await Task.detached { try store.entries() }.value
        } catch { message = error.localizedDescription }
    }

    private func transfer(importing: Bool) {
        guard !busy else { return }
        guard !FujiCoreController.shared().isRunning() else {
            message = de ? "Bitte zuerst das Spiel beenden." : "Stop emulation first."
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = !importing
        panel.resolvesAliases = false
        panel.message = importing
            ? (de ? "Exportordner mit SORA-save.json auswählen. Der Import erstellt zuerst eine lokale Sicherung."
                  : "Choose the exported folder containing SORA-save.json. Import creates a local backup first.")
            : (de ? "Zielordner für eine neue Kopie der SD-Spielstände auswählen."
                  : "Choose a destination for a new copy of the permanent SD save.")
        panel.prompt = importing ? (de ? "Importieren" : "Import") : (de ? "Exportieren" : "Export")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let store = RecoveryStore(root: URL.applicationSupportDirectory.appendingPathComponent("SORA"),
                                  title: titleID, savePath: paths.saveDataPath, extraPath: paths.extdataPath)
        busy = true
        message = ""
        Task {
            defer { busy = false }
            do {
                let item = try await Task.detached {
                    try await store.transfer(folder: folder, importing: importing) {
                        !FujiCoreController.shared().isRunning()
                    }
                }.value
                if importing {
                    items.insert(item, at: 0)
                    message = de ? "Sicherung importiert." : "Backup imported."
                    pending = item
                } else {
                    NSWorkspace.shared.activateFileViewerSelecting([item.source.deletingLastPathComponent()])
                    message = de ? "Spielstände exportiert." : "Save data exported."
                }
            } catch RecoveryStore.TransferIssue.title {
                message = de ? "Diese Sicherung gehört zu einem anderen Spiel." : "This backup belongs to another title."
            } catch RecoveryStore.TransferIssue.folder {
                message = de ? "Einen Ordner außerhalb der SORA-Daten wählen." : "Choose a folder outside SORA data."
            } catch {
                message = error.localizedDescription
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(de ? "Spielstände und Sicherungen" : "Save data and backups").font(.headline)
            Text(String(format: "%016llX", titleID)).font(.caption.monospaced())
            if titleID >> 32 == 0x00040000 && !paths.saveDataPath.isEmpty {
                HStack {
                    Button(de ? "SD-Spielstände importieren …" : "Import SD save…") { transfer(importing: true) }
                    Button(de ? "SD-Spielstände exportieren …" : "Export SD save…") { transfer(importing: false) }
                        .disabled(!FileManager.default.fileExists(atPath: paths.saveDataPath))
                }
                .disabled(busy)
            }
            List(items) { item in
                HStack {
                    VStack(alignment: .leading) {
                        Text(item.label(de))
                        Text(item.date.formatted(date: .abbreviated, time: .standard)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(language.strings.revealInFinder) {
                        NSWorkspace.shared.activateFileViewerSelecting([item.source])
                    }
                    if item.target != nil {
                        Button(de ? "Wiederherstellen…" : "Restore…") { pending = item }
                    }
                }.buttonStyle(.bordered).controlSize(.small).padding(.vertical, 4)
            }
            .disabled(busy)
            .overlay {
                if !busy && items.isEmpty { Text(de ? "Keine Sicherungen" : "No backups").foregroundStyle(.secondary) }
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Text(message).font(.callout)
                Spacer()
                Button(language.strings.done) { dismiss() }.keyboardShortcut(.defaultAction).disabled(busy)
            }
        }
        .padding(20).frame(width: 580, height: 440).interactiveDismissDisabled(busy)
        .task { await refresh() }
        .alert(de ? "Aktuelle Daten ersetzen?" : "Replace current data?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { item in
            Button(language.strings.cancel, role: .cancel) {}
            Button(de ? "Wiederherstellen" : "Restore", role: .destructive) {
                Task { await refresh(restoring: item) }
            }
        } message: { item in
            Text(item.label(de) + " · " + item.date.formatted(date: .abbreviated, time: .standard) + "\n" +
                 (de ? "Die bisherigen Daten bleiben als separate Sicherung erhalten." :
                       "Your current data will be kept as a separate backup."))
        }
    }
}
