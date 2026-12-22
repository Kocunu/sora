// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A preset is a complete snapshot of the caller's numeric settings.
/// The caller owns the permitted range and normalization of each setting.
struct SoraPresetFiles: View {
    let german: Bool
    let current: [String: Double]
    let filterCount: Int
    let apply: ([String: Double]) -> Void

    @AppStorage("sora.graphics.presets.v1") private var storage = Data()

    private struct Preset: Codable {
        let version: Int
        let name: String
        let values: [String: Double]
    }

    private var presets: [Preset]? {
        if storage.isEmpty { return [] }
        guard let records = try? JSONDecoder().decode([Preset].self, from: storage),
              records.allSatisfy({ $0.version == 1 && validName($0.name) }),
              Set(records.map { $0.name.lowercased() }).count == records.count else { return nil }
        return records
    }

    private func tr(_ de: String, _ en: String) -> String { german ? de : en }

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                if let records = presets {
                    ForEach(records, id: \.name) { record in
                        Menu(record.name) {
                            Button(tr("Anwenden", "Apply")) { apply(record.values) }
                                .disabled(!compatible(record))
                            Button(tr("Umbenennen…", "Rename…")) { save(record, replacing: record.name) }
                            Button(tr("Exportieren…", "Export…")) { exportPreset(record) }
                            Divider()
                            Button(tr("Löschen…", "Delete…"), role: .destructive) { remove(record) }
                        }
                    }
                    if !records.isEmpty { Divider() }
                    Button(tr("Aktuelle Einstellungen duplizieren…", "Duplicate current settings…")) {
                        save(snapshot)
                    }
                    Button(tr("Importieren…", "Import…")) { importPreset() }
                } else {
                    Text(tr("Gespeicherte Vorlagen nicht lesbar", "Saved presets are unreadable"))
                }
                Button(tr("Aktuelle Einstellungen exportieren…", "Export current settings…")) {
                    exportPreset(snapshot)
                }
            } label: {
                Label(tr("Vorlagen", "Presets"), systemImage: "slider.horizontal.3")
            }
            .fixedSize()
            if let active = presets?.first(where: { $0.values == current }) {
                Text(active.name).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    .help(active.name)
            }
        }
        .controlSize(.small)
    }

    private var snapshot: Preset {
        Preset(version: 1, name: tr("Eigene Vorlage", "Custom preset"), values: current)
    }

    private func compatible(_ preset: Preset) -> Bool {
        // Preserve v1 presets from 0.4.0 and the first 0.4.1 preview.
        let additions: Set<String> = ["memoryMiB", "cacheMiB", "adaptiveFast", "fontEnabled"]
        let detail: Set<String> = ["textureSharpness", "t.luma", "b.luma"]
        let keys = Set(preset.values.keys)
        guard preset.version == 1,
              keys == Set(current.keys) || keys == Set(current.keys).subtracting(detail) ||
              keys == Set(current.keys).subtracting(detail.union(additions))
        else { return false }
        if preset.values["filter"] == 4 && preset.values["textureScale"] == 8 { return false }
        return preset.values.allSatisfy { key, value in
            guard value.isFinite else { return false }
            switch key.split(separator: ".").last {
            case "resolution": return [0,1,2,3,4,5,6,7,8,10,12].contains(value)
            case "af": return [0,1,2,3,4].contains(value)
            case "filter": return (0..<filterCount).contains { Double($0) == value }
            case "textureScale": return [0,2,3,4,5,6,8].contains(value)
            case "memoryMiB": return [128,256,512,1024].contains(value)
            case "cacheMiB": return [0,128,256,512,1024,2048].contains(value)
            case "brightness": return (-0.3...0.3).contains(value)
            case "contrast", "gamma": return (0.5...2).contains(value)
            case "saturation": return (0...2).contains(value)
            case "warmth", "vibrance": return (-1...1).contains(value)
            case "sharpness", "textureSharpness": return (0...1).contains(value)
            default: return value == 0 || value == 1
            }
        }
    }

    private func validName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 64 && name != "." && name != ".." &&
        name == name.trimmingCharacters(in: .whitespacesAndNewlines) &&
        name.rangeOfCharacter(from: .controlCharacters.union(.newlines)
            .union(CharacterSet(charactersIn: "/:\\"))) == nil
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = tr("Vorlagen", "Presets")
        alert.informativeText = message
        alert.runModal()
    }

    private func persist(_ records: [Preset]) {
        do {
            storage = try JSONEncoder().encode(records.sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            })
        } catch { showError(error.localizedDescription) }
    }

    private func save(_ preset: Preset, replacing original: String? = nil) {
        let alert = NSAlert()
        alert.messageText = original == nil ? tr("Vorlage speichern", "Save preset")
                                            : tr("Vorlage umbenennen", "Rename preset")
        let field = NSTextField(string: preset.name)
        field.frame.size = NSSize(width: 290, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: tr("Speichern", "Save"))
        alert.addButton(withTitle: tr("Abbrechen", "Cancel")).keyEquivalent = "\u{1b}"
        while alert.runModal() == .alertFirstButtonReturn {
            guard var records = presets else { return }
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard validName(name) else {
                alert.informativeText = tr("Name mit 1–64 Zeichen ohne Pfadtrennzeichen eingeben.",
                                           "Use 1–64 characters without path separators.")
                continue
            }
            records.removeAll { $0.name == original }
            if records.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                alert.informativeText = tr("Dieser Name ist bereits vergeben.", "This name is already in use.")
                continue
            }
            records.append(Preset(version: 1, name: name, values: preset.values))
            persist(records)
            return
        }
    }

    private func remove(_ preset: Preset) {
        let alert = NSAlert()
        alert.messageText = tr("„\(preset.name)“ löschen?", "Delete “\(preset.name)”?")
        alert.informativeText = tr("Die aktiven Einstellungen bleiben erhalten.", "Your active settings will be kept.")
        alert.addButton(withTitle: tr("Abbrechen", "Cancel")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: tr("Löschen", "Delete")).hasDestructiveAction = true
        if alert.runModal() == .alertSecondButtonReturn, let records = presets {
            persist(records.filter { $0.name != preset.name })
        }
    }

    private func importPreset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard attributes.isRegularFile == true, attributes.isSymbolicLink != true
            else { throw CocoaError(.fileReadUnsupportedScheme) }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            guard let data = try handle.read(upToCount: 65537), data.count <= 65536,
                  let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  Set(object.keys) == Set(["version", "name", "values"]),
                  let preset = try? JSONDecoder().decode(Preset.self, from: data),
                  validName(preset.name), compatible(preset) else {
                showError(tr("Eine gültige SORA-Vorlage der Version 1 mit allen Grafikoptionen auswählen (max. 64 KB).",
                             "Choose a version 1 SORA preset with all graphics settings (up to 64 KB)."))
                return
            }
            save(preset)
        } catch { showError(error.localizedDescription) }
    }

    private func exportPreset(_ preset: Preset) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = preset.name + ".json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(preset)
            guard data.count <= 65536 else {
                showError(tr("Vorlage überschreitet 64 KB.", "Preset exceeds 64 KB."))
                return
            }
            try data.write(to: url, options: .atomic)
        } catch { showError(error.localizedDescription) }
    }
}
