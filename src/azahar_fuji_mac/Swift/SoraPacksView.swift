import SwiftUI
import AppKit
import UniformTypeIdentifiers
#if canImport(_Darwin_xlocale)
import _Darwin_xlocale
#endif

private enum PackIssue: Error { case unsafe, incompatible, occupied, wrongTitle, limit, archive, ddsMipmaps }

// Use Apple's ZIP reader as a byte stream. Never restore archive paths, links,
// permissions or attributes through the disk writer.
private func unpack(_ source: URL, into root: URL) throws {
    // libarchive converts ZIP names using LC_CTYPE. Keep the UTF-8 locale
    // scoped to this synchronous call, leaving the emulator threads alone.
    #if canImport(_Darwin_xlocale)
    guard let locale = newlocale(LC_CTYPE_MASK, "en_US.UTF-8", nil) else { throw PackIssue.archive }
    defer { _ = freelocale(locale) }
    guard let previous = uselocale(locale) else { throw PackIssue.archive }
    defer { _ = uselocale(previous) }
    #endif
    typealias Handle = OpaquePointer?
    guard let library = dlopen("/usr/lib/libarchive.2.dylib", RTLD_LOCAL | RTLD_NOW) else { throw PackIssue.archive }
    defer { dlclose(library) }
    func symbol<T>(_ name: String, _ type: T.Type) throws -> T {
        guard let pointer = dlsym(library, name) else { throw PackIssue.archive }
        return unsafeBitCast(pointer, to: T.self)
    }
    typealias Simple = @convention(c) (Handle) -> Int32
    typealias StringField = @convention(c) (Handle) -> UnsafePointer<CChar>?
    let create = try symbol("archive_read_new", (@convention(c) () -> Handle).self)
    let dispose = try symbol("archive_read_free", Simple.self)
    let zip = try symbol("archive_read_support_format_zip", Simple.self)
    let openFile = try symbol("archive_read_open_filename", (@convention(c) (Handle, UnsafePointer<CChar>, Int) -> Int32).self)
    let next = try symbol("archive_read_next_header", (@convention(c) (Handle, UnsafeMutablePointer<Handle>) -> Int32).self)
    let name = try symbol("archive_entry_pathname_utf8", StringField.self)
    let link = try symbol("archive_entry_hardlink", StringField.self)
    let kind = try symbol("archive_entry_filetype", (@convention(c) (Handle) -> mode_t).self)
    let read = try symbol("archive_read_data", (@convention(c) (Handle, UnsafeMutableRawPointer, Int) -> Int).self)
    guard let reader = create() else { throw PackIssue.archive }
    defer { _ = dispose(reader) }
    guard zip(reader) == 0, openFile(reader, source.path, 65536) == 0 else { throw PackIssue.archive }
    var budget = 8 << 30
    var buffer = Data(count: 131072)
    for _ in 0...100000 {
        var entry: Handle = nil
        let code = next(reader, &entry)
        if code == 1 { return }
        guard code == 0, let entry, link(entry) == nil,
              let raw = name(entry), let path = String(validatingCString: raw),
              !path.hasPrefix("/"), !path.contains("\\"), !path.contains(":"),
              path.utf8.count <= 900 else { throw PackIssue.unsafe }
        let components = path.split(separator: "/")
        guard (1...32).contains(components.count), !components.contains(".."), !components.contains("."),
              kind(entry) == S_IFREG || kind(entry) == S_IFDIR else { throw PackIssue.unsafe }
        if kind(entry) == S_IFDIR || components.first == "__MACOSX" || components.last == ".DS_Store" { continue }
        let target = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = Darwin.open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw PackIssue.unsafe }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        while true {
            let count = buffer.withUnsafeMutableBytes { read(reader, $0.baseAddress!, $0.count) }
            if count == 0 { break }
            guard count > 0 else { throw PackIssue.archive }
            budget -= count
            guard budget >= 0 else { throw PackIssue.limit }
            try output.write(contentsOf: buffer.prefix(count))
        }
        try output.close()
    }
    throw PackIssue.limit
}

// Match the core's JSON parser with ignore_comments enabled. Removing
// comments as whitespace preserves token boundaries and quoted URLs.
private func packJSON(_ data: Data) throws -> [String: Any] {
    var bytes = Array(data)
    var quoted = false
    var i = 0
    while i < bytes.count {
        let c = bytes[i]
        if quoted && c == 92 { // Escaped character
            i += 2
            continue
        }
        if c == 34 { quoted.toggle() }
        if !quoted && c == 47 && i + 1 < bytes.count {
            let start = i
            if bytes[i + 1] == 47 {
                i += 2
                while i < bytes.count && bytes[i] != 10 && bytes[i] != 13 { i += 1 }
            } else if bytes[i + 1] == 42 {
                i += 2
                while i + 1 < bytes.count && !(bytes[i] == 42 && bytes[i + 1] == 47) { i += 1 }
                guard i + 1 < bytes.count else { throw PackIssue.incompatible }
                i += 2
            } else {
                throw PackIssue.incompatible
            }
            for index in start..<i { bytes[index] = 32 }
        } else {
            i += 1
        }
    }
    guard let json = try JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any] else {
        throw PackIssue.incompatible
    }
    return json
}

private struct SoraPack: Identifiable, Sendable {
    let id: URL
    let name: String
    let enabled: Bool
    let info: PackInfo?
    let issue: PackIssue?
}

private struct PackInfo: Sendable {
    let bytes: Int
    let files: Int
    let parts: [String]
    let author, version, about: String?
}

private struct PackList: Sendable {
    let packs: [SoraPack]
    // The load folder holds files which SORA did not install.
    let unmanaged: Bool
}

private struct PackStore: Sendable {
    let title: String
    let textures: Bool
    private var fm: FileManager { .default }
    private var root: URL { URL.applicationSupportDirectory.appending(path: "SORA") }
    private var category: String { textures ? "textures" : "mods" }
    private var active: URL { root.appending(path: "load/\(category)/\(title)") }
    private var shelf: URL { root.appending(path: "Packs/\(category)/\(title)") }
    private let marker = ".sora-pack"

    private func prepare() throws {
        guard title.count == 16, title.allSatisfy(\.isHexDigit), UInt64(title, radix: 16) != 0 else { throw PackIssue.wrongTitle }
        for destination in [shelf, active.deletingLastPathComponent()] {
            var path = URL.applicationSupportDirectory
            for part in destination.pathComponents.dropFirst(path.pathComponents.count) {
                path.appendPathComponent(part)
                if mkdir(path.path, 0o700) != 0 && errno != EEXIST { throw PackIssue.unsafe }
                guard try type(path) == .typeDirectory else { throw PackIssue.unsafe }
            }
        }
    }

    private func type(_ url: URL) throws -> FileAttributeType {
        let attributes = try fm.attributesOfItem(atPath: url.path)
        guard let type = attributes[.type] as? FileAttributeType, type == .typeRegular || type == .typeDirectory else { throw PackIssue.unsafe }
        return type
    }

    private func entries(_ url: URL) throws -> [URL] {
        guard try type(url) == .typeDirectory else { throw PackIssue.unsafe }
        return try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil).filter { $0.lastPathComponent != ".DS_Store" }
    }

    private func inspect(_ url: URL) throws -> PackInfo {
        var count = 0, size = 0, compatible = false
        var hasDDS = false, skipMipmaps = true
        var files = 0
        var parts: [String: Int] = [:]
        func visit(_ current: URL, depth: Int) throws {
            count += 1
            guard count <= 100000, depth < 36 else { throw PackIssue.limit }
            let name = current.lastPathComponent
            if try type(current) == .typeDirectory {
                if name.count == 16 && name.hasPrefix("0004") && name.allSatisfy(\.isHexDigit) && name.uppercased() != title {
                    throw PackIssue.wrongTitle
                }
                for child in try entries(current) { try visit(child, depth: depth + 1) }
            } else {
                let bytes = try current.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard bytes <= (8 << 30) - size else { throw PackIssue.limit }
                size += bytes
                if name == marker && (depth != 1 || bytes > 255) { throw PackIssue.unsafe }
                if name != marker && name != "pack.json" { files += 1 }
                if textures {
                    if current.pathExtension == "dds" { hasDDS = true }
                    if ["png","ktx"].contains(current.pathExtension) { compatible = true }
                    if ["png","ktx","dds"].contains(current.pathExtension) { parts[current.pathExtension.uppercased(), default: 0] += 1 }
                } else {
                    let top = current.pathComponents[current.pathComponents.count - depth]
                    if ["romfs","romfs_ext","exefs"].contains(top) && depth > 1 ||
                        depth == 1 && ["code.ips","code.bps","exheader.bin","code.bin"].contains(name) {
                        compatible = true
                        parts[depth > 1 ? top : name, default: 0] += 1
                    }
                }
            }
        }
        try visit(url, depth: 0)
        guard compatible || hasDDS else { throw PackIssue.incompatible }
        var fields: [String: Any] = [:]
        let manifest = url.appendingPathComponent("pack.json")
        if fm.fileExists(atPath: manifest.path) {
            guard try type(manifest) == .typeRegular,
                  try manifest.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= 8 << 20
            else { throw PackIssue.incompatible }
            let json = try packJSON(Data(contentsOf: manifest))
            if textures {
                guard let options = json["options"] as? [String: Any],
                      ["flip_png_files","skip_mipmap","use_new_hash"].allSatisfy({
                          guard let value = options[$0] as? NSNumber else { return false }
                          return CFGetTypeID(value) == CFBooleanGetTypeID()
                      }) else { throw PackIssue.incompatible }
                skipMipmaps = options["skip_mipmap"] as? Bool ?? true
                if let map = json["textures"] {
                    guard let map = map as? [String: Any], map.allSatisfy({
                        let key = $0.key
                        let prefix = key.hasPrefix("0x") || key.hasPrefix("0X")
                        return UInt64(key.dropFirst(prefix ? 2 : 0), radix: 16) != nil &&
                            ($0.value is String || $0.value is [String])
                    }) else { throw PackIssue.incompatible }
                }
            }
            fields = json
        }
        // Without a manifest the core defaults to skipping mipmaps.
        if hasDDS && skipMipmaps { throw PackIssue.ddsMipmaps }
        func text(_ key: String) -> String? {
            (fields[key] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(2000)) }
        }
        return PackInfo(bytes: size, files: files, parts: parts.sorted { $0.key < $1.key }.map { "\($0.key) (\($0.value))" },
                        author: text("author"), version: text("version"), about: text("description"))
    }

    func list() throws -> PackList {
        try prepare()
        var packs: [SoraPack] = []
        for url in [active] + (try entries(shelf)).sorted(by: { $0.path < $1.path }) {
            let tag = url.appendingPathComponent(marker)
            guard (try? type(url)) == .typeDirectory, (try? type(tag)) == .typeRegular,
                  let bytes = try? tag.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes <= 255,
                  let name = try? String(contentsOf: tag, encoding: .utf8) else { continue }
            var info: PackInfo?
            var issue: PackIssue?
            do { info = try inspect(url) }
            catch { issue = error as? PackIssue ?? .unsafe }
            packs.append(SoraPack(id: url, name: name, enabled: url == active, info: info, issue: issue))
        }
        var unmanaged = false
        if !packs.contains(where: \.enabled), (try? type(active)) != nil {
            unmanaged = !((try? entries(active))?.isEmpty ?? false)
        }
        return PackList(packs: packs, unmanaged: unmanaged)
    }

    // Mark manually copied files as a managed pack without moving them.
    func adopt() throws {
        let current = try list()
        guard current.unmanaged else { throw PackIssue.occupied }
        _ = try inspect(active)
        var name = "Manual files", number = 1
        while current.packs.contains(where: { $0.name == name }) {
            number += 1
            name = "Manual files \(number)"
        }
        try Data(name.utf8).write(to: active.appendingPathComponent(marker), options: .withoutOverwriting)
    }

    func install(_ source: URL) throws {
        try prepare()
        let stage = root.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        var payload = stage.appendingPathComponent("payload")
        let folder = try type(source) == .typeDirectory
        if folder {
            guard !stage.resolvingSymlinksInPath().path.hasPrefix(source.resolvingSymlinksInPath().path + "/") else { throw PackIssue.unsafe }
            var count = 0, budget = 8 << 30
            func copy(_ from: URL, _ to: URL, depth: Int) throws {
                count += 1
                guard count <= 100000, depth <= 32 else { throw PackIssue.limit }
                if try type(from) == .typeDirectory {
                    try fm.createDirectory(at: to, withIntermediateDirectories: false)
                    for file in try entries(from) { try copy(file, to.appendingPathComponent(file.lastPathComponent), depth: depth + 1) }
                } else {
                    let bytes = try from.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard bytes <= budget else { throw PackIssue.limit }
                    budget -= bytes
                    try fm.copyItem(at: from, to: to)
                }
            }
            try copy(source, payload, depth: 0)
        } else {
            try fm.createDirectory(at: payload, withIntermediateDirectories: false)
            try unpack(source, into: payload)
        }
        while true {
            let name = payload == stage.appendingPathComponent("payload") ? source.lastPathComponent : payload.lastPathComponent
            if name.count == 16 && name.hasPrefix("0004") && name.allSatisfy(\.isHexDigit) && name.uppercased() != title {
                throw PackIssue.wrongTitle
            }
            let children = try entries(payload)
            guard children.count == 1, let first = children.first, try type(first) == .typeDirectory,
                  !["romfs","romfs_ext","exefs"].contains(first.lastPathComponent) else { break }
            payload = first
        }
        _ = try inspect(payload)
        let name = (folder ? source : source.deletingPathExtension()).lastPathComponent
        guard !(try list()).packs.contains(where: { $0.name == name }) else { throw PackIssue.occupied }
        try Data(name.utf8).write(to: payload.appendingPathComponent(marker), options: .withoutOverwriting)
        try fm.moveItem(at: payload, to: shelf.appendingPathComponent(UUID().uuidString))
    }

    func change(_ pack: SoraPack, remove: Bool) throws {
        try prepare()
        guard try list().packs.contains(where: { $0.id == pack.id && $0.name == pack.name }) else { throw PackIssue.unsafe }
        if remove {
            guard !pack.enabled else { throw PackIssue.occupied }
            try fm.trashItem(at: pack.id, resultingItemURL: nil)
        } else if pack.enabled {
            try fm.moveItem(at: active, to: shelf.appendingPathComponent(UUID().uuidString))
        } else {
            _ = try inspect(pack.id)
            // Switching parks the active pack and restores it if activation fails.
            var parked: URL?
            if fm.fileExists(atPath: active.path) {
                guard try type(active) == .typeDirectory else { throw PackIssue.occupied }
                if (try? type(active.appendingPathComponent(marker))) == .typeRegular {
                    let destination = shelf.appendingPathComponent(UUID().uuidString)
                    try fm.moveItem(at: active, to: destination)
                    parked = destination
                } else {
                    // Finder metadata alone must not block activation.
                    if try entries(active).isEmpty { unlink(active.appendingPathComponent(".DS_Store").path) }
                    guard rmdir(active.path) == 0 else { throw PackIssue.occupied }
                }
            }
            do { try fm.moveItem(at: pack.id, to: active) }
            catch {
                if let parked { try? fm.moveItem(at: parked, to: active) }
                throw error
            }
        }
    }

    func reveal() throws -> URL {
        try prepare()
        if fm.fileExists(atPath: active.path), try type(active) == .typeDirectory { return active }
        return active.deletingLastPathComponent()
    }
}

struct SoraPacksView: View {
    let titleID: String
    @Binding var replaceTextures: Bool
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var language = LocalizationStore.shared
    @ViewState private var textures = false
    @ViewState private var packs: [SoraPack] = []
    @ViewState private var busy = false
    @ViewState private var error = ""
    @ViewState private var deleting: SoraPack?
    @ViewState private var showing: URL?
    @ViewState private var unmanaged = false

    private var store: PackStore { PackStore(title: titleID, textures: textures) }
    private func tr(_ de: String, _ en: String) -> String { language.resolvedLanguage == .german ? de : en }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(tr("Spielpakete", "Game packs")).font(.title2.bold())
                Text(titleID).font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button(tr("Fertig", "Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Picker("", selection: $textures) {
                Text("Mods").tag(false)
                Text(tr("Texturen", "Textures")).tag(true)
            }.pickerStyle(.segmented).labelsHidden().onChange(of: textures) {
                packs = []
                unmanaged = false
                showing = nil
                refresh()
            }
            if textures {
                Toggle(tr("Texturersetzung für dieses Spiel", "Replace textures for this game"), isOn: $replaceTextures)
            } else {
                Text(tr("Ordner mit romfs, exefs oder einem Code-Patch importieren.", "Import a folder with romfs, exefs or a code patch."))
                    .foregroundStyle(.secondary)
            }
            if FujiCoreController.shared().isRunning() {
                Label(tr("Spiel läuft. Zum Ändern von Paketen bitte beenden.", "A game is running. Stop it to change packs."), systemImage: "lock.fill")
                    .foregroundStyle(.secondary)
            }
            if textures && !replaceTextures && packs.contains(where: \.enabled) {
                Label(tr("Ein Paket ist aktiv, aber die Texturersetzung ist aus.", "A pack is enabled, but texture replacement is off."), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if unmanaged {
                HStack {
                    Label(tr("Manuell kopierte Dateien im Zielordner blockieren das Aktivieren.", "Manually copied files in the destination block enabling packs."), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Spacer()
                    Button(tr("Als Paket verwalten", "Manage as pack")) { refresh { try $0.adopt() } }
                        .disabled(FujiCoreController.shared().isRunning())
                }
            }
            List(packs) { pack in
                HStack {
                    VStack(alignment: .leading) {
                        Text(pack.name).fontWeight(.medium).lineLimit(1)
                        Text(summary(pack)).font(.caption).foregroundStyle(pack.issue == nil ? Color.secondary : Color.orange).lineLimit(2)
                    }
                    Spacer()
                    if pack.enabled {
                        Text(tr("Aktiv", "Active")).font(.caption.bold()).foregroundStyle(.green)
                    }
                    Button { showing = pack.id } label: { Image(systemName: "info.circle") }
                        .help(tr("Paketinformationen", "Pack information"))
                        .popover(isPresented: Binding(get: { showing == pack.id }, set: { if !$0 { showing = nil } })) {
                            information(pack)
                        }
                    Button { NSWorkspace.shared.open(pack.id) } label: { Image(systemName: "folder") }
                        .help(tr("Im Finder öffnen", "Open in Finder"))
                    Button(pack.enabled ? tr("Deaktivieren", "Disable") :
                            packs.contains(where: \.enabled) ? tr("Wechseln", "Switch") : tr("Aktivieren", "Enable")) {
                        refresh { try $0.change(pack, remove: false) }
                    }.disabled(FujiCoreController.shared().isRunning() || !pack.enabled && (pack.issue != nil || unmanaged))
                    .help(!pack.enabled && packs.contains(where: \.enabled)
                          ? tr("Deaktiviert das aktive Paket und aktiviert dieses", "Disables the active pack and enables this one") : "")
                    Button { deleting = pack } label: { Image(systemName: "trash") }
                        .disabled(pack.enabled || FujiCoreController.shared().isRunning()).help(tr("Entfernen", "Remove"))
                }.padding(.vertical, 4)
            }.buttonStyle(.borderless)
            .overlay {
                if packs.isEmpty && !busy {
                    Text(tr("Ordner oder ZIP hier ablegen", "Drop a folder or ZIP here")).foregroundStyle(.secondary)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard !busy, urls.count == 1, let url = urls.first else { return false }
                refresh { try $0.install(url) }
                return true
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red).lineLimit(3) }
            HStack {
                Button(tr("Importieren …", "Import…")) {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.allowedContentTypes = [.folder, .zip]
                    if panel.runModal() == .OK, let url = panel.url {
                        refresh { try $0.install(url) }
                    }
                }
                Button(tr("Ziel im Finder", "Show destination")) {
                    do { NSWorkspace.shared.open(try store.reveal()) }
                    catch { self.error = error.localizedDescription }
                }
                Spacer()
                Text(tr("Je Kategorie ein aktives Paket", "One active pack per category")).foregroundStyle(.secondary)
            }
        }.padding(20).frame(width: 620, height: 480)
        .disabled(busy).interactiveDismissDisabled(busy)
        .onAppear { refresh() }
        .alert(tr("In den Papierkorb legen?", "Move to Trash?"), isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { pack in
            Button(tr("Entfernen", "Remove"), role: .destructive) { refresh { try $0.change(pack, remove: true) } }
            Button(tr("Abbrechen", "Cancel"), role: .cancel) {}
        } message: { Text($0.name) }
    }

    private func refresh(_ operation: (@Sendable (PackStore) throws -> Void)? = nil) {
        guard !busy else { return }
        if operation != nil && FujiCoreController.shared().isRunning() {
            error = tr("Bitte erst das Spiel beenden.", "Stop the game first.")
            return
        }
        let current = store
        busy = true
        error = ""
        Task {
            // Reload even after a failed operation so the list matches the disk.
            let result = await Task.detached { () -> (Result<Void, Error>, Result<PackList, Error>) in
                (Result { () throws -> Void in try operation?(current) }, Result { try current.list() })
            }.value
            busy = false
            // The category may have changed while this task was running.
            guard current.textures == textures else { return refresh() }
            var failure: Error?
            if case .failure(let problem) = result.0 { failure = problem }
            switch result.1 {
            case .success(let list):
                packs = list.packs
                unmanaged = list.unmanaged
            case .failure(let problem): failure = failure ?? problem
            }
            if let failure { error = (failure as? PackIssue).map { message($0) } ?? failure.localizedDescription }
        }
    }

    private func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func summary(_ pack: SoraPack) -> String {
        if let issue = pack.issue { return message(issue) }
        guard let info = pack.info else { return "" }
        return [size(info.bytes), info.version, info.author, info.about].compactMap { $0 }.joined(separator: " · ")
    }

    private func information(_ pack: SoraPack) -> some View {
        var rows = [(tr("Status", "Status"), pack.enabled ? tr("Aktiv", "Enabled") : tr("Inaktiv", "Disabled"))]
        if let info = pack.info {
            if let author = info.author { rows.append((tr("Autor", "Author"), author)) }
            if let version = info.version { rows.append((tr("Version", "Version"), version)) }
            rows.append((tr("Größe", "Size"), size(info.bytes)))
            rows.append((tr("Dateien", "Files"), String(info.files)))
            rows.append((tr("Inhalt", "Contents"), info.parts.joined(separator: ", ")))
            if let about = info.about { rows.append((tr("Beschreibung", "Description"), about)) }
        }
        if let issue = pack.issue { rows.append((tr("Problem", "Problem"), message(issue))) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(pack.name).font(.headline)
                ForEach(rows, id: \.0) { row in
                    VStack(alignment: .leading) {
                        Text(row.0).font(.caption).foregroundStyle(.secondary)
                        Text(row.1).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }.padding().frame(maxWidth: .infinity, alignment: .leading)
        }.frame(width: 320, height: 300)
    }

    private func message(_ issue: PackIssue) -> String {
        switch issue {
        case .occupied: return tr("Name oder Ziel bereits belegt. Bestehende Dateien bleiben erhalten.", "Duplicate name or occupied destination. Existing files are preserved.")
        case .wrongTitle: return tr("Die Spiel-ID stimmt nicht überein.", "The title ID does not match.")
        case .ddsMipmaps: return tr("DDS benötigt eine pack.json mit skip_mipmap = false.", "DDS requires a pack.json with skip_mipmap set to false.")
        case .limit: return tr("Paket zu groß oder zu tief verschachtelt.", "Pack too large or deeply nested.")
        case .unsafe, .incompatible, .archive:
            return tr("Unsicheres oder inkompatibles Paket. Struktur und pack.json prüfen.", "Unsafe or incompatible pack. Check folder structure and pack.json.")
        }
    }
}
