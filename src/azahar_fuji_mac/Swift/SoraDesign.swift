// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import AppKit

enum SoraDesign {
    static let gap: CGFloat = 10
    static let radius: CGFloat = 8
    static let inset: CGFloat = 18
    static let heading = Font.system(size: 17, weight: .semibold)
    static let caption = Font.callout
    static let motion = Animation.easeOut(duration: 0.14)
    static func style(_ value: Int) -> ColorScheme? { value == 1 ? .light : value == 2 ? .dark : nil }
}

struct SoraSearchBox: View {
    @Binding var text: String
    let hint: String
    @FocusState private var active: Bool
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(hint, text: $text).textFieldStyle(.plain).focused($active)
                .onExitCommand { text = ""; active = false }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
            }
        }
        .padding(8).background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: SoraDesign.radius))
        .overlay(RoundedRectangle(cornerRadius: SoraDesign.radius).stroke(active ? Color.accentColor : .clear))
    }
}

@MainActor struct SoraSettingTarget: Identifiable {
    let category: SettingsCategory
    let title: String
    let key: String
    var symbol: String { category.symbolName }
    nonisolated var id: String { title + key }
    func open(in store: SettingsStore) {
        if category == .controls, let page = Int(key) {
            UserDefaults.standard.set(page,forKey:"sora.controls.page")
        }
        store.selectedCategory = category
        store.destination = key
        store.navigationID = UUID()
    }
    static func search(_ query: String, german: Bool) -> [Self] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        var result: [Self] = []
        func add(_ cat: SettingsCategory, _ key: String, _ de: String, _ en: String, _ tags: String = "") {
            let text = de+" "+en+" "+tags
            if q.split(separator:" ").allSatisfy({ text.localizedStandardContains(String($0)) }) {
                result.append(Self(category:cat,title:german ? de : en,key:key))
            }
        }
        for c in SettingsCategory.allCases {
            let name = c.title(using: .shared)
            add(c,"",name,name)
        }
        add(.general,"","Sprache der App","Application language","Deutsch English System")
        add(.library,"","Spieleordner verwalten","Manage game folders","rescan import installieren aktualisieren")
        add(.graphics,"","Grafikqualität und Bildstil","Graphics quality and style","HD automatic renderer metal vulkan software backend")
        add(.graphics,"resolution","Interne Auflösung","Internal resolution","scale 1x 2x 3x 4x 6x 8x 10x 12x")
        add(.graphics,"profiles","Grafikprofile","Graphics presets","RPG Remaster Sharp import export")
        add(.graphics,"textures","Texturfilter und Schrift","Texture filters and fonts","xBRZ Anime4K CNN ScaleFX MMPX Spline36 bicubic schärfe sharpness hybrid")
        add(.graphics,"cache","Texturcache und Inspektor","Texture cache and inspector","HD disk speicher regeln RAM Aufnahme")
        add(.graphics,"effects","Bildeffekte und Farben","Postprocessing and colors","FXAA CAS Schärfe luminanz sharpening contrast gamma kontrast brightness sättigung shader")
        add(.graphics,"metal","Skalierung und Filterung","Scaling and filtering","MetalFX interpolation anisotrop")
        add(.graphics,"sync","Shader und Synchronisation","Shaders and sync","cache vsync Vulkan asynchron")
        add(.advanced,"","Hardware und Stereoskopie","Hardware and stereo","shader jit akkurate multiplikation 3D Augen preload vorladen texture dump")
        add(.audio,"device","Audioausgabe","Audio output","Cubeb Puffer CoreAudio Gerät latency")
        add(.audio,"mic","Mikrofon","Microphone","input recording Aufnahme")
        add(.audio,"","Lautstärke und Ton","Volume and sound","stretching stereo")
        add(.controls,"0","Controllerbelegung","Controller mapping","gamepad buttons tasten")
        add(.controls,"1","DualSense Edge · Rücktasten","DualSense Edge · Back paddles","Paddles Schnellvorlauf Halten Umschalten speed fast-forward Sony PS5")
        add(.controls,"1","Tastenkürzel und Profile","Shortcuts and profiles","keyboard tastatur Tab Space")
        add(.controls,"2","Kalibrierung und Bewegung","Calibration and motion","rumble vibration sticks deadzone totzone stylus touchscreen")
        add(.screens,"","Anordnung und Vollbild","Layout and fullscreen","tauschen abstand rotation integer swap hybrid")
        add(.gameplay,"","Schnellvorlauf","Fast-forward","speed tempo geschwindigkeit pause mute")
        add(.gameplay,"hud","Leistungsanzeige","Performance HUD","fps frame time bildzeit")
        add(.gameplay,"cpu","Prozessor","Processor","CPU JIT clock takt")
        add(.saves,"","Automatische Speicherpunkte","Automatic save states","backup quicksave Spielstand")
        add(.content,"","Pakete installieren","Install packages","CIA DLC updates mods HD")
        add(.appearance,"","Erscheinungsbild","Appearance","dark light hell dunkel akzent accent")
        add(.system,"","Konsole und Region","Console and region","New 3DS language Sprache Uhr clock Profil Geburtstag username Land")
        return result
    }
}

struct SoraLayoutSketch: View {
    let layout: Int
    let swapped: Bool
    var body: some View {
        let large = Color.accentColor
        let small = Color.secondary.opacity(0.54)
        let a = RoundedRectangle(cornerRadius: 3).fill(swapped ? small : large)
        let b = RoundedRectangle(cornerRadius: 3).fill(swapped ? large : small)
        Group {
            switch layout {
            case 1: a.frame(width: 64,height: 39)
            case 2: HStack(alignment:.bottom, spacing: 3) { a.frame(width: 51,height:31); b.frame(width:20,height:15) }
            case 3: HStack(spacing:3) { a.frame(width:39,height:24); b.frame(width:32,height:24) }
            case 5: HStack(spacing:3) { a.frame(width:46,height:28); VStack(spacing:2) { a.frame(width:21,height:13); b.frame(width:18,height:13) } }
            default: VStack(spacing:3) { a.frame(width:36,height:22); b.frame(width:29,height:22) }
            }
        }.frame(width:82,height:54).accessibilityHidden(true)
    }
}
