// SPDX-License-Identifier: GPL-2.0-or-later
import AppKit
import SwiftUI
import UniformTypeIdentifiers

private struct ContentItem: Identifiable, Sendable {
    let name: String
    let url: URL
    var title: UInt64?
    var backup = false
    var size: Int64?
    var version: UInt16?
    var removable = false
    var id: String { name }

    // Follow AM's SD title layout. Only recognize an unambiguous TMD with
    // the expected title ID and its main content file present.
    private func inventory(_ files: [URL]) throws -> (UInt16, Bool) {
        let metadata = files.filter { $0.pathExtension == "tmd" }
        guard metadata.count == 1, let file = metadata.first,
              file.deletingLastPathComponent().path == url.path else { throw CocoaError(.fileReadCorruptFile) }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 0x240 + 0x9c4 + 0x30 * 65535), data.count >= 4
        else { throw CocoaError(.fileReadCorruptFile) }
        func read<T: FixedWidthInteger>(_ offset: Int) -> T {
            data.withUnsafeBytes { T(bigEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
        }
        let start: Int
        switch read(0) as UInt32 {
        case 0x10000, 0x10003: start = 0x240
        case 0x10001, 0x10004: start = 0x140
        case 0x10002, 0x10005: start = 0x40
        default: throw CocoaError(.fileReadCorruptFile)
        }
        let chunk = start + 0x9c4
        guard data.count >= chunk + 0x30, let title,
              read(start + 0x4c) as UInt64 == title,
              read(start + 0x9e) as UInt16 > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let count = Int(read(start + 0x9e) as UInt16)
        guard data.count >= chunk + count * 0x30 else { throw CocoaError(.fileReadCorruptFile) }
        let names = (0..<count).map { String(format: "%08x.app", read(chunk + $0 * 0x30) as UInt32) }
        let apps = files.filter { $0 != file }
        let present = Set(apps.map(\.lastPathComponent))
        guard present.contains(names[0]) else { throw CocoaError(.fileReadCorruptFile) }
        let stem = file.deletingPathExtension().lastPathComponent
        let clean = stem.count == 8 && UInt32(stem, radix: 16) != nil
            && present.count == apps.count && present.isSubset(of: Set(names))
        return (read(start + 0x9c), clean)
    }

    func inspect() throws -> Self {
        var item = self
        item.size = nil
        item.version = nil
        item.removable = false
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return item }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        var failed = false
        guard let entries = fm.enumerator(at: url, includingPropertiesForKeys: keys, errorHandler: { _, _ in
            failed = true
            return false
        }) else { throw CocoaError(.fileReadNoPermission) }
        var files: [URL] = []
        var bytes: Int64 = 0
        var standardFolders = true
        for case let file as URL in entries {
            let values = try file.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true { throw CocoaError(.fileReadNoPermission) }
            if values.isDirectory == true {
                if file.path != url.appendingPathComponent("00000000").path { standardFolders = false }
                continue
            }
            guard values.isRegularFile == true else { throw CocoaError(.fileReadNoPermission) }
            bytes += Int64(values.fileSize ?? 0)
            if title != nil { files.append(file) }
        }
        guard !failed else { throw CocoaError(.fileReadNoPermission) }
        item.size = bytes
        if let title, let (version, clean) = try? inventory(files) {
            item.version = version
            let category = title >> 32
            let suffix = String(format: "/title/%08x/%08x/content", UInt32(category), UInt32(truncatingIfNeeded: title))
            item.removable = clean && standardFolders && (category == 0x0004000e || category == 0x0004008c)
                && url.path.hasSuffix(suffix) && url.resolvingSymlinksInPath().path == url.path
        }
        return item
    }
}

struct SoraContentView: View {
    let game: FujiGameMetadata
    let paths: FujiGamePathsInfo
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var language = LocalizationStore.shared
    @ViewState private var items: [ContentItem] = []
    @ViewState private var pending: ContentItem?
    @ViewState private var recovering = false
    @ViewState private var busy = true
    @ViewState private var errorText = ""
    private var de: Bool { language.resolvedLanguage == .german }

    private var sources: [ContentItem] {
        let save = URL(fileURLWithPath: paths.saveDataPath, isDirectory: true).deletingLastPathComponent()
        let root = save.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func content(_ name: String, _ high: UInt64) -> ContentItem {
            let low = game.titleID & 0xffffffff
            let suffix = String(format: "%08x/%08x/content", UInt32(high), UInt32(low))
            return ContentItem(name: name, url: root.appendingPathComponent(suffix, isDirectory: true),
                               title: (high << 32) | low)
        }
        let base = de ? "Grundspiel" : "Base game"
        var list = [
            game.isInstalled ? content(base, 0x40000) : ContentItem(name: base, url: URL(fileURLWithPath: game.path)),
            content("Update", 0x4000e), content("DLC", 0x4008c),
            ContentItem(name: de ? "Spielstände" : "Save data", url: save, backup: true)
        ]
        if !paths.extdataPath.isEmpty {
            list.append(ContentItem(name: de ? "Zusatzdaten" : "Extra data", url: URL(fileURLWithPath: paths.extdataPath), backup: true))
        }
        list.append(ContentItem(name: "Mods", url: URL(fileURLWithPath: paths.modsPath)))
        list.append(ContentItem(name: de ? "Texturen" : "Textures", url: URL(fileURLWithPath: paths.customTexturesPath)))
        return list
    }

    private func reload() async {
        busy = true
        defer { busy = false }
        let inputs = sources
        let fileSize = Int64(clamping: game.fileSize)
        items = await Task.detached {
            inputs.enumerated().map { index, item in
                if index == 0 && item.title == nil {
                    var base = item
                    if FileManager.default.fileExists(atPath: base.url.path) { base.size = fileSize }
                    return base
                }
                do { return try item.inspect() }
                catch { var failed = item; failed.size = -1; return failed }
            }
        }.value
    }

    private func perform(_ item: ContentItem) async {
        guard !busy, !FujiCoreController.shared().isRunning() else { return }
        busy = true
        errorText = ""
        let title = String(format: "%016llX", game.titleID)
        let root = URL.applicationSupportDirectory.appendingPathComponent("SORA")
        do {
            let copy = try await Task.detached { () throws -> URL? in
                let fm = FileManager.default
                let checked = try item.inspect()
                guard checked.size != nil, checked.url.path.hasPrefix(root.path + "/sdmc/"),
                      checked.url.resolvingSymlinksInPath().path == checked.url.path
                else { throw CocoaError(.fileReadNoPermission) }
                if checked.backup {
                    let parent = root.appendingPathComponent("Backups/" + title)
                    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                    guard parent.resolvingSymlinksInPath().path == parent.path else { throw CocoaError(.fileWriteNoPermission) }
                    let dest = parent.appendingPathComponent(String(Int64(Date.now.timeIntervalSince1970 * 1000)))
                    let tmp = parent.appendingPathComponent("." + UUID().uuidString)
                    try fm.createDirectory(at: tmp, withIntermediateDirectories: false)
                    defer { try? fm.removeItem(at: tmp) }
                    let part = checked.url.lastPathComponent == "data" ? "data" : "extdata"
                    try fm.copyItem(at: checked.url, to: tmp.appendingPathComponent(part))
                    try fm.moveItem(at: tmp, to: dest)
                    return dest
                }
                guard checked.removable, checked.version == item.version, checked.size == item.size
                else { throw CocoaError(.fileWriteNoPermission) }
                try fm.trashItem(at: checked.url, resultingItemURL: nil)
                return nil
            }.value
            if let copy { NSWorkspace.shared.activateFileViewerSelecting([copy]) }
        } catch { errorText = error.localizedDescription }
        await reload()
    }

    private func install(_ category: UInt64) {
        guard !busy, !FujiCoreController.shared().isRunning() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["cia", "zcia"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        panel.title = (category == 0x4000e ? "Update" : "DLC") + " · " + game.title
        panel.message = de ? "Nur passende Titel-IDs werden installiert. Vorhandene Inhalte werden vorher gesichert."
                           : "Only matching title IDs will install. Existing content is backed up first."
        panel.prompt = de ? "Installieren" : "Install"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        busy = true
        let expected = (category << 32) | (game.titleID & 0xffffffff)
        let result = FujiCoreController.shared().installCIA(panel.urls.map { $0.path }, german: de, expectedTitle: expected)
        let alert = NSAlert()
        alert.messageText = panel.title
        alert.informativeText = result.joined(separator: "\n")
        alert.runModal()
        Task { await reload() }
    }

    private func status(_ item: ContentItem) -> String {
        guard let size = item.size else { return de ? "Nicht vorhanden" : "Absent" }
        if size < 0 { return de ? "Nicht lesbar" : "Unreadable" }
        let bytes = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
        guard item.title != nil else { return bytes }
        return (item.version.map { "v\($0)" } ?? (de ? "Ungeprüft" : "Unverified")) + " · " + bytes
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(game.title).font(.headline)
            HStack {
                Button(de ? "Update installieren …" : "Install update…") { install(0x4000e) }
                Button(de ? "DLC installieren …" : "Install DLC…") { install(0x4008c) }
                Spacer()
                Text(String(format: "%016llX", game.titleID)).font(.caption.monospaced())
            }.disabled(busy)
            List(items) { item in
                HStack {
                    VStack(alignment: .leading) {
                        Text(item.name).fontWeight(.medium)
                        Text(status(item)).foregroundStyle(.secondary).font(.caption)
                    }
                    Spacer()
                    if item.size != nil {
                        Button(language.strings.revealInFinder) {
                            NSWorkspace.shared.activateFileViewerSelecting([item.url])
                        }
                        if item.backup && (item.size ?? -1) >= 0 {
                            Button(de ? "Sichern" : "Back up") { Task { await perform(item) } }
                        }
                        if item.removable {
                            Button(role: .destructive) { pending = item } label: { Image(systemName: "trash") }
                        }
                    }
                }
                .help(item.url.path)
                .padding(.vertical, 4)
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .disabled(busy)
            if !errorText.isEmpty { Text(errorText).foregroundStyle(.red) }
            HStack {
                Button(de ? "Spielstände und Sicherungen …" : "Save data and backups…") { recovering = true }
                    .disabled(busy || game.titleID == 0)
                    .sheet(isPresented: $recovering, onDismiss: { Task { await reload() } }) {
                        SoraSaveRecovery(titleID: game.titleID, paths: paths)
                    }
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(language.strings.done) { dismiss() }.keyboardShortcut(.defaultAction).disabled(busy)
            }
        }
        .padding(20)
        .frame(width: 560, height: 515)
        .interactiveDismissDisabled(busy)
        .task { await reload() }
        .alert(de ? "In den Papierkorb verschieben?" : "Move to Trash?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { item in
            Button(language.strings.cancel, role: .cancel) {}
            Button(de ? "Entfernen" : "Remove", role: .destructive) { Task { await perform(item) } }
        } message: { item in
            Text(item.name + "\n" + item.url.path + "\n" + (de ? "Spielstände können diese Inhalte benötigen." : "Existing saves may require this content."))
        }
    }
}
