// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// A picker that shows "Custom" while no built-in choice matches,
/// and asks before a built-in choice replaces custom values.
private struct SoraBasicChoice<Value: Hashable & Sendable>: View {
    let title: String
    let options: [(value: Value, name: String)]
    let current: Value?
    let german: Bool
    let choose: (Value) -> Void
    @ViewState private var pending: Value? = nil

    private func tr(_ d: String, _ e: String) -> String { german ? d : e }

    var body: some View {
        Picker(title, selection: Binding<Value?>(get: { current }, set: { value in
            guard let value, value != current else { return }
            if current == nil { pending = value } else { choose(value) }
        })) {
            ForEach(options, id: \.value) { option in
                Text(option.name).tag(Optional(option.value))
            }
            if current == nil {
                Text(tr("Eigene", "Custom")).tag(Value?.none)
            }
        }
        .alert(tr("Eigene Einstellungen ersetzen?", "Replace custom settings?"),
               isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
               presenting: pending) { value in
            Button(tr("Ersetzen", "Replace")) { choose(value) }
            Button(tr("Abbrechen", "Cancel"), role: .cancel) {}
        } message: { _ in
            Text(tr("Deine eigenen Werte für „\(title)“ gehen dabei verloren.",
                    "Your custom values for “\(title)” will be lost."))
        }
    }
}

private enum SoraBasicQuality: CaseIterable {
    case original, balanced, hd, ultra

    var resolution: Int {
        switch self {
        case .original: return 1
        case .balanced: return 2
        case .hd: return 4
        case .ultra: return 8
        }
    }
    /// Stored as a power of two: 2 is 4×, 4 is 16×.
    var anisotropy: Int {
        switch self {
        case .original: return 0
        case .balanced: return 2
        case .hd, .ultra: return 4
        }
    }
}

private enum SoraBasicStyle: CaseIterable {
    case natural, anime, pixelArt

    /// Same texture values as the RPG Remaster, Anime CNN and Pixel Art HD presets.
    var texture: (filter: Int, scale: Double, fonts: Double) {
        switch self {
        case .natural: return (10, 4, 1)
        case .anime: return (12, 2, 1)
        case .pixelArt: return (6, 3, 0)
        }
    }
}

extension SoraEnhancements {
    // MARK: Current state

    private var basicQuality: SoraBasicQuality? {
        SoraBasicQuality.allCases.first { $0.resolution == factor && $0.anisotropy == af }
    }
    private var basicFonts: Double { values["fontEnabled"] ?? 0 }
    private var basicTexturesOff: Bool { filter == 0 && basicFonts == 0 }
    private var basicStyle: SoraBasicStyle? {
        if basicTexturesOff { return .natural }
        return SoraBasicStyle.allCases.first {
            $0.texture == (filter, scaleForFilter, basicFonts)
        }
    }
    private var basicTextures: Bool? {
        if basicTexturesOff { return false }
        return basicStyle == nil ? nil : true
    }
    private var basicFastForward: Int? {
        let textures = values["adaptiveFast"] == 1
        let effects = values["bypass"] == 1
        return effects ? (textures ? 2 : 1) : (textures ? nil : 0)
    }
    private func basicSharpness(_ screen: String) -> Double {
        values[screen + "cas"] == 1 ? values[screen + "sharpness"] ?? 0 : 0
    }

    // MARK: Changes, limited to the keys each control owns

    private func setBasicQuality(_ quality: SoraBasicQuality) {
        if title == 0 {
            settings.anisotropicFiltering = quality.anisotropy
            settings.resolutionFactor = quality.resolution
        } else {
            save {
                $0.resolutionFactor = NSNumber(value: quality.resolution)
                $0.anisotropicFiltering = NSNumber(value: quality.anisotropy)
            }
        }
    }
    private func setBasicStyle(_ style: SoraBasicStyle?) {
        var next = values
        if let style { next["textureScale"] = style.texture.scale }
        next["fontEnabled"] = style?.texture.fonts ?? 0
        persist(next)
        selectFilter(style?.texture.filter ?? 0)
    }
    private func setBasicFastForward(_ mode: Int) {
        var next = values
        next["adaptiveFast"] = mode == 2 ? 1 : 0
        next["bypass"] = mode > 0 ? 1 : 0
        persist(next)
    }
    private func setBasicSharpness(_ amount: Double) {
        var next = values
        for screen in ["t.", "b."] {
            next[screen + "cas"] = amount > 0 ? 1 : 0
            if amount > 0 { next[screen + "sharpness"] = amount }
        }
        persist(next)
    }

    // MARK: View

    /// Sections for use inside a Form.
    @ViewBuilder var basicGraphics: some View {
        Section {
            SoraBasicChoice(title: tr("Qualität", "Quality"), options: [
                (SoraBasicQuality.original, "Original"),
                (.balanced, tr("Ausgewogen", "Balanced")),
                (.hd, "HD"),
                (.ultra, "Ultra")
            ], current: basicQuality, german: de, choose: setBasicQuality)
            SoraBasicChoice(title: tr("Bildstil", "Visual style"), options: [
                (SoraBasicStyle.natural, tr("Natürlich", "Natural")),
                (.anime, "Anime"),
                (.pixelArt, "Pixel Art")
            ], current: basicStyle, german: de, choose: { setBasicStyle($0) })
            SoraBasicChoice(title: tr("Texturen", "Textures"), options: [
                (false, "Original"),
                (true, tr("Verbessert", "Enhanced"))
            ], current: basicTextures, german: de, choose: { setBasicStyle($0 ? .natural : nil) })
            SoraBasicChoice(title: tr("Schnellvorlauf", "During fast-forward"), options: [
                (0, tr("Volle Qualität", "Full quality")),
                (1, tr("Ausgewogen", "Balanced")),
                (2, tr("Maximales Tempo", "Maximum speed"))
            ], current: basicFastForward, german: de, choose: setBasicFastForward)
        } header: {
            Text(tr("Grafik", "Graphics"))
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Höhere Qualität braucht mehr Leistung. Anime und Pixel Art verbessern auch die Texturen. Änderungen an Stil und Texturen gelten ab dem nächsten Spielstart.",
                        "Higher quality needs more performance. Anime and Pixel Art also enhance textures. Style and texture changes apply the next time you start the game."))
                if inherited {
                    Text(tr("Dieses Spiel nutzt die globalen Bildeffekte. Änderst du Stil, Texturen, Vorspulen oder Schärfe, erhält es eigene Werte.",
                            "This game uses the global image effects. Changing style, textures, fast-forward or sharpness gives it its own values."))
                }
            }
        }
        .onAppear { reload() }

        Section {
            let top = basicSharpness("t.")
            if top == basicSharpness("b.") {
                HStack(spacing: 10) {
                    Text(tr("Schärfe", "Sharpness"))
                    Slider(value: Binding(get: { basicSharpness("t.") }, set: setBasicSharpness),
                           in: 0...1, step: 0.01)
                        .accessibilityLabel(tr("Schärfe", "Sharpness"))
                    Text(top == 0 ? tr("Aus", "Off")
                                  : top.formatted(.percent.precision(.fractionLength(0))))
                        .monospacedDigit().frame(minWidth: 48, alignment: .trailing)
                }
            } else {
                LabeledContent(tr("Schärfe", "Sharpness")) {
                    Text(tr("Eigene Werte je Bildschirm", "Custom for each screen"))
                }
                Button(tr("Wert des oberen Bildschirms für beide verwenden",
                          "Use the top screen's value for both")) { setBasicSharpness(top) }
            }
            SoraShaderPreview(values: values, prefix: "t.", split: preview ? split : 0)
                .aspectRatio(10.0 / 3.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel(tr("Testbild für Farbe und Schärfe", "Color and sharpness test image"))
            Toggle(tr("Vorher und nachher", "Before and after"), isOn: $preview)
                .onChange(of: preview) { refresh() }
            if preview {
                HStack {
                    Text(tr("Vorher", "Before"))
                    Slider(value: $split)
                        .accessibilityLabel(tr("Vergleichsposition", "Comparison position"))
                    Text(tr("Nachher", "After"))
                }
                .onChange(of: split) { refresh() }
            }
        } header: {
            Text(tr("Schärfe und Vorschau", "Sharpness and preview"))
        } footer: {
            Text(tr("Schärfe wirkt sofort, auch im laufenden Spiel. Die Vorschau zeigt den oberen Bildschirm mit einem Testbild, ohne Auflösung und Texturen.",
                    "Sharpness applies immediately, even in a running game. The preview shows the top screen's effects on a test image, without resolution or textures."))
        }
        .onDisappear {
            preview = false
            FujiCoreController.shared().refreshSoraPost(0)
        }
    }
}
