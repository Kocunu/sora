// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI

struct SoraTextureInspector: View {
    let title: UInt64
    let de: Bool

    @AppStorage("sora.recordTextures") private var record = false
    @ViewState private var show = false

    private func tr(_ d: String, _ e: String) -> String { de ? d : e }

    var body: some View {
        Toggle(tr("Texturen ab nächstem Spielstart erfassen", "Record textures next launch"), isOn: $record)
        HStack {
            Text(tr("Für alle Spiele mit aktivem Metal-Texturfilter. Originale bleiben im Arbeitsspeicher.",
                    "For all games with a Metal texture filter enabled. Originals stay in memory."))
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button(tr("Texturen ansehen…", "Inspect textures…")) { show = true }
                .controlSize(.small)
        }
        .sheet(isPresented: $show) {
            TextureBrowser(title: title, de: de)
        }
    }
}

private struct RecordedTexture: Identifiable {
    let id: String
    let title: UInt64
    let width: Int
    let height: Int
    let enhanced: Bool
    let mode: Int
    let format: Int

    init?(_ data: [String: String]) {
        guard let id = data["id"], UInt64(id) != nil,
              let game = UInt64(data["title"] ?? ""), game != 0,
              let w = Int(data["width"] ?? ""), w > 0,
              let h = Int(data["height"] ?? ""), h > 0 else { return nil }
        self.id = id
        title = game
        width = w
        height = h
        enhanced = data["enhanced"] == "1"
        mode = Int(data["mode"] ?? "") ?? -1
        format = Int(data["format"] ?? "") ?? -1
    }
}

private struct TextureBrowser: View {
    let title: UInt64
    let de: Bool

    @Environment(\.dismiss) private var dismiss
    @ViewState private var items: [RecordedTexture] = []
    @ViewState private var selected: RecordedTexture?
    @ViewState private var rules: [String: Int] = [:]
    @ViewState private var after = false
    @ViewState private var zoom: Double = 2
    private func tr(_ d: String, _ e: String) -> String { de ? d : e }

    private func reload() {
        let captured = FujiCoreController.shared().soraTextures().compactMap(RecordedTexture.init)
        let game = title == 0 ? captured.first?.title ?? 0 : title
        items = captured.filter { $0.title == game }
        rules = UserDefaults.standard.dictionary(forKey: "sora.rules.\(game)") as? [String: Int] ?? [:]
        selected = items.first { $0.id == selected?.id } ?? items.first
    }

    private func rule(_ item: RecordedTexture) -> Binding<Int> {
        Binding(get: { rules[item.id] ?? -1 }, set: { value in
            let key = "sora.rules.\(item.title)"
            var stored = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
            stored[item.id] = value == -1 ? nil : value
            UserDefaults.standard.set(stored, forKey: key)
            rules = stored
        })
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                ForEach(items) { item in
                    Button {
                        selected = item
                    } label: {
                        VStack(spacing: 4) {
                            TextureImage(id: item.id).frame(width: 76, height: 72)
                            Text("\(item.width)×\(item.height)").monospacedDigit().font(.caption2)
                        }
                        .padding(4)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        .overlay {
                            if item.id == selected?.id {
                                RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: 2)
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            if rules[item.id] != nil {
                                Image(systemName: "slider.horizontal.3")
                                    .padding(3).background(.regularMaterial, in: Circle())
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .help(item.id)
                }
            }
            .padding(4)
        }
        .frame(width: 290)
    }

    private func details(_ item: RecordedTexture) -> some View {
        let names = SoraEnhancements.filterNames(german: de)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                if item.enhanced {
                    Picker(tr("Vergleich", "Compare"), selection: $after) {
                        Text("Original").tag(false)
                        Text(tr("Verbessert", "Enhanced")).tag(true)
                    }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 240)
                } else {
                    Text("Original").font(.headline)
                }
                Spacer()
                Text("\(item.width) × \(item.height) · Format \(item.format)")
                    .foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical]) {
                    TextureImage(id: item.enhanced && after ? "enhanced:" + item.id : item.id)
                        .frame(width: CGFloat(item.width) * zoom, height: CGFloat(item.height) * zoom)
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                }
                .background(Color.gray.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
            }
            Picker("Zoom", selection: $zoom) {
                ForEach([1, 2, 4, 8, 16], id: \.self) { z in Text("\(z)×").tag(Double(z)) }
            }
            .pickerStyle(.segmented)
            Text("ID \(item.id)").font(.caption.monospaced()).textSelection(.enabled)
            if names.indices.contains(item.mode) {
                LabeledContent(tr("Erfasster Filter", "Recorded filter"), value: names[item.mode])
                    .font(.callout)
            }
            Picker(tr("Regel", "Override"), selection: rule(item)) {
                Text(tr("Spielprofil", "Game profile")).tag(-1)
                Text(tr("Original beibehalten", "Keep original")).tag(0)
                ForEach([1, 2, 7, 8, 9, 11], id: \.self) { code in
                    Text(names[code]).tag(code)
                }
            }
            Text(tr("Die Regel gilt für diese Textur ab dem nächsten Spielstart mit aktivem Metal-Texturfilter.",
                    "This rule applies to this texture on the next launch with a Metal texture filter enabled."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text(tr("Texturen", "Textures")).font(.title2.bold())
                if let game = items.first?.title {
                    Text(String(format: "%016llX · %ld", game, items.count))
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: reload) { Label(tr("Aktualisieren", "Refresh"), systemImage: "arrow.clockwise") }
                Button(tr("Fertig", "Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Divider()
            if let selected {
                HStack(spacing: 16) {
                    grid
                    Divider()
                    details(selected)
                }
            } else {
                ContentUnavailableView(tr("Keine Texturen erfasst", "No textures recorded"),
                    systemImage: "square.grid.3x3",
                    description: Text(tr("Aktiviere die Erfassung und einen Metal-Texturfilter. Starte das Spiel erneut und aktualisiere diese Ansicht.",
                                         "Enable recording and a Metal texture filter. Restart the game and refresh this view.")))
            }
        }
        .padding(20)
        .frame(minWidth: 760, idealWidth: 840, minHeight: 540, idealHeight: 600)
        .onAppear(perform: reload)
    }
}

/// Only request the selected original and the lazy grid's visible thumbnails.
private struct TextureImage: View {
    let id: String
    @ViewState private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.none).scaledToFit()
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .task(id: id) {
            image = nil
            await Task.yield()
            guard !Task.isCancelled else { return }
            if let data = FujiCoreController.shared().soraTexturePNG(id) {
                image = NSImage(data: data)
            }
        }
        .onDisappear { image = nil }
    }
}
