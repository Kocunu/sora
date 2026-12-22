// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

struct SoraEnhancements: View {
    @ObservedObject var settings: SettingsStore
    let title: UInt64
    let overrides: FujiPerGameOverrides?
    let save: ((FujiPerGameOverrides) -> Void) -> Void
    @ObservedObject private var language = LocalizationStore.shared
    @AppStorage("sora.integerScaling") private var integer = false
    @AppStorage("SoraTextureFilter") private var globalFilter = 0
    @AppStorage("SoraNearestDisplay") private var nearest = false
    @ViewState var values: [String: Double] = [:]
    @ViewState private var bottom = false
    @ViewState var preview = false
    @ViewState var split = 0.5
    @ViewState var inherited = false

    var de: Bool { language.resolvedLanguage == .german }
    func tr(_ d: String, _ e: String) -> String { de ? d : e }
    var key: String { "sora.post." + String(title) }
    var prefix: String { bottom ? "b." : "t." }
    var filter: Int { overrides?.textureFilter?.intValue ?? globalFilter }
    var factor: Int { overrides?.resolutionFactor?.intValue ?? settings.resolutionFactor }
    var af: Int { overrides?.anisotropicFiltering?.intValue ?? settings.anisotropicFiltering }
    var smooth: Bool { overrides?.smoothScaling?.boolValue ?? !nearest }
    static func filterNames(german: Bool) -> [String] {
        [german ? "Aus" : "Off", "Anime4K", german ? "Bikubisch" : "Bicubic",
         "ScaleForce", "xBRZ", "MMPX 2×", "ScaleFX 3×",
         german ? "Nächster Nachbar" : "Nearest neighbor", "Bilinear", "Spline36",
         "Intelligent Hybrid", german ? "Alphamasken" : "Alpha masks", "Anime4K CNN 2× (S)"]
    }
    var algorithms: [String] { Self.filterNames(german: de) }
    static let allScales = [0, 2, 3, 4, 5, 6, 8]
    static func scales(for algorithm: Int) -> [Int] {
        switch algorithm {
        case 4: return [0, 2, 3, 4, 5, 6]
        case 5, 12: return [2]
        case 6: return [3]
        default: return allScales
        }
    }
    static let diskSizes = [0, 128, 256, 512, 1024, 2048]
    static let memorySizes = [128, 256, 512, 1024]
    var defaults: [String: Double] {
        var result: [String: Double] = [
            "textureScale": 0, "textureSharpness": 0, "bypass": 0, "fontEnabled": 0,
            "cacheMiB": 0, "memoryMiB": 256, "adaptiveFast": 0
        ]
        for p in ["t.", "b."] {
            for name in ["brightness","contrast","gamma","saturation","warmth","vibrance","cas","fxaa","first","sharpness","luma"] {
                result[p + name] = ["contrast","gamma","saturation"].contains(name) ? 1 : (name == "sharpness" ? 0.35 : 0)
            }
        }
        return result
    }
    var snapshot: [String: Double] {
        var out = defaults.merging(values) { _, value in value }
        out["integer"] = (overrides?.integerScaling?.boolValue ?? integer) ? 1 : 0
        out["resolution"] = Double(factor)
        out["af"] = Double(af)
        out["filter"] = Double(filter)
        out["textureScale"] = scaleForFilter
        out["smooth"] = smooth ? 1 : 0
        out["metalFX"] = (overrides?.enableMetalFXUpscaling?.boolValue ?? settings.enableMetalFXUpscaling) ? 1 : 0
        return out
    }
    func range(_ key: String) -> ClosedRange<Double> {
        switch key.split(separator: ".").last {
        case "brightness": return -0.3...0.3
        case "contrast": return 0.5...1.5
        case "gamma": return 0.5...2
        case "saturation": return 0...2
        case "warmth", "vibrance": return -1...1
        case "textureScale": return 0...8
        case "memoryMiB": return 128...1024
        case "cacheMiB": return 0...2048
        default: return 0...1
        }
    }
    func normalized(_ incoming: [String: Double]) -> [String: Double] {
        var out = defaults
        for (k,v) in incoming where out[k] != nil && v.isFinite {
            switch k {
            case "cacheMiB" where !Self.diskSizes.map(Double.init).contains(v),
                 "memoryMiB" where !Self.memorySizes.map(Double.init).contains(v),
                 "textureScale" where !Self.allScales.map(Double.init).contains(v):
                continue
            default: break
            }
            let limits = range(k)
            out[k] = min(limits.upperBound, max(limits.lowerBound,v))
        }
        return out
    }
    func reload() {
        let local = UserDefaults.standard.dictionary(forKey:key) as? [String:Double]
        inherited = title != 0 && local == nil
        values = normalized(local ?? (UserDefaults.standard.dictionary(forKey:"sora.post.0") as? [String:Double]) ?? [:])
    }
    func refresh() {
        FujiCoreController.shared().refreshSoraPost(preview ? Float(split) : 0)
    }
    func persist(_ input: [String:Double]) {
        values = normalized(input)
        UserDefaults.standard.set(values, forKey:key)
        inherited = false
        refresh()
    }
    func apply(_ data: [String:Double]) {
        func pick(_ k:String, _ list:[Int], _ fallback:Int = 0) -> Int {
            list.first { Double($0) == data[k] } ?? fallback
        }
        let scale = pick("resolution",[0,1,2,3,4,5,6,7,8,10,12])
        let anisotropy = pick("af",Array(0...4))
        let texture = pick("filter",Array(algorithms.indices))
        let linear = data["smooth"] != 0
        let spatial = data["metalFX"] == 1
        var updated = data
        let permitted = Self.scales(for: texture)
        updated["textureScale"] = Double(pick("textureScale", permitted, permitted.first ?? 0))
        for key in ["memoryMiB", "cacheMiB", "adaptiveFast"] where updated[key] == nil {
            updated[key] = values[key] ?? defaults[key]
        }
        persist(updated)
        if title == 0 {
            integer = data["integer"] == 1
            globalFilter = texture
            nearest = !linear
            settings.enableMetalFXUpscaling = spatial
            settings.anisotropicFiltering = anisotropy
            settings.resolutionFactor = scale
        } else {
            save {
                $0.integerScaling = NSNumber(value:data["integer"] == 1)
                $0.resolutionFactor = NSNumber(value:scale)
                $0.anisotropicFiltering = NSNumber(value:anisotropy)
                $0.textureFilter = NSNumber(value:texture)
                $0.smoothScaling = NSNumber(value:linear)
                $0.enableMetalFXUpscaling = NSNumber(value:spatial)
            }
        }
    }
    func preset(_ name:String) -> [String:Double] {
        var d = defaults
        d["integer"] = 0
        d["resolution"] = 1
        d["af"] = 0
        d["smooth"] = 1
        d["filter"] = 0
        d["metalFX"] = 0
        // Built-ins leave local storage and memory choices to the user.
        d["cacheMiB"] = values["cacheMiB"] ?? 0
        d["memoryMiB"] = values["memoryMiB"] ?? 256
        d["adaptiveFast"] = values["adaptiveFast"] ?? 0
        switch name {
        case "Anime CNN", "Anime Remaster", "Pixel Art HD", "RPG Remaster", "RPG Remaster Sharp", "Ultra HD", "Intelligent Hybrid":
            d["resolution"] = name == "Ultra HD" ? 8 : 6
            d["af"] = 4
            d["textureScale"] = 3
            switch name {
            case "Anime CNN":
                d["filter"] = 12
                d["fontEnabled"] = 1
                d["textureScale"] = 2
            case "Anime Remaster":
                d["filter"] = 1
                d["fontEnabled"] = 1
            case "Pixel Art HD":
                d["filter"] = 6
                d["af"] = 0
            case "RPG Remaster", "RPG Remaster Sharp":
                if name == "RPG Remaster Sharp" {
                    d["textureSharpness"] = 0.35
                    for p in ["t.", "b."] {
                        d[p+"cas"] = 1
                        d[p+"sharpness"] = 0.40
                        d[p+"luma"] = 1
                    }
                }
                d["filter"] = 10
                d["fontEnabled"] = 1
                d["textureScale"] = 4
            case "Ultra HD":
                d["filter"] = 9
                d["textureScale"] = 4
                d["fontEnabled"] = 1
            default:
                d["filter"] = 10
            }
        case "Sharp HD", "Anime HD", "Ultra":
            d["resolution"] = name == "Ultra" ? 8 : 4
            d["af"] = 4
            d["t.cas"] = 1
            d["t.sharpness"] = name == "Anime HD" ? 0.15 : 0.30
            if name != "Sharp HD" { d["filter"] = 1; d["textureScale"] = 3 }
            if name == "Ultra" { d["t.fxaa"] = 1 }
        case "Pixel Perfect": d["integer"] = 1; d["smooth"] = 0
        case "Pixel Art Enhanced": d["resolution"] = 3; d["filter"] = 4; d["textureScale"] = 3
        case "Performance": d["resolution"] = 2; d["bypass"] = 1
        default: break
        }
        return d
    }
    func number(_ k:String) -> Binding<Double> {
        Binding(get: { values[k] ?? defaults[k] ?? 0 }, set: { v in
            var next = values
            next[k] = v
            persist(next)
        })
    }
    func flag(_ k:String) -> Binding<Bool> {
        let n = number(k)
        return Binding(get:{n.wrappedValue > 0.5},set:{ n.wrappedValue = $0 ? 1 : 0 })
    }
    func adjust(_ label:String,_ k:String) -> some View {
        let value = number(prefix+k)
        return HStack {
            Text(label).frame(minWidth:100,alignment:.leading)
            Slider(value:value, in:range(k),step:0.01).accessibilityLabel(label)
            Text(value.wrappedValue,format:.number.precision(.fractionLength(2))).monospacedDigit().frame(width:52)
        }
    }
    func strength(_ label: String, _ key: String) -> some View {
        let n = number(key)
        return HStack(spacing: 10) {
            Text(label)
            Slider(value: n, in: 0...1, step: 0.01).accessibilityLabel(label)
            Text(n.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
                .monospacedDigit().frame(minWidth: 48, alignment: .trailing)
        }
    }
    var presets: some View {
        let names = ["Original", "Sharp HD", "Anime Remaster", "Anime CNN", "Pixel Art HD", "RPG Remaster", "RPG Remaster Sharp",
                     "Ultra HD", "Intelligent Hybrid", "Pixel Perfect", "Performance",
                     "Anime HD", "Pixel Art Enhanced", "Ultra"]
        let selected = names.first { preset($0) == snapshot } ?? tr("Eigene","Custom")
        return Section {
            HStack {
                Menu {
                    ForEach(names.prefix(11), id: \.self) { name in Button(name) { apply(preset(name)) } }
                    Menu(tr("Weitere Profile", "More presets")) {
                        ForEach(names.dropFirst(11), id: \.self) { name in Button(name) { apply(preset(name)) } }
                    }
                } label: { Label(selected,systemImage:"wand.and.stars") }
                SoraPresetFiles(german:de,current:snapshot,filterCount:algorithms.count,apply:apply)
            }
            HStack(spacing:12) {
                Label(factor > 0 ? "\(factor)× 3D" : "Auto 3D", systemImage:"cube")
                Spacer()
                Text(af == 0 ? tr("AF aus","AF off") : "AF \(1 << af)×")
                Text(smooth ? tr("Linear","Linear") : tr("Pixelgenau","Nearest"))
            }.font(.caption).foregroundStyle(.secondary)
            if title != 0 {
                if inherited { Text(tr("Globale Bildfilter aktiv","Using global effects")).foregroundStyle(.secondary) }
                else {
                    Button(tr("Globale Bildfilter übernehmen","Inherit global effects")) {
                        UserDefaults.standard.removeObject(forKey:key)
                        reload()
                        refresh()
                    }
                }
            }
        } header: { Text(tr("Grafikprofile","Graphics presets")) }
          footer: { Text(tr("Sharp HD schärft nur den oberen Bildschirm. Texturfilter werden beim Spielstart geladen.",
                            "Sharp HD sharpens only the top screen. Texture filters load at game launch.")) }
    }
    var scaleForFilter: Double {
        let options = Self.scales(for: filter)
        let current = values["textureScale"] ?? 0
        return options.map(Double.init).contains(current) ? current : Double(options.first ?? 0)
    }
    func selectFilter(_ value: Int) {
        if title == 0 { globalFilter = value }
        else { save { $0.textureFilter = NSNumber(value: value) } }
        if !Self.scales(for: value).map(Double.init).contains(values["textureScale"] ?? 0) {
            number("textureScale").wrappedValue = Double(Self.scales(for: value).first ?? 0)
        }
    }
    var textures: some View {
        let options = Self.scales(for: filter)
        let enabled = filter != 0 || flag("fontEnabled").wrappedValue
        return Section {
            Picker(tr("Texturfilter", "Texture filter"), selection: Binding(get: { filter }, set: selectFilter)) {
                ForEach(algorithms.indices, id: \.self) { index in Text(algorithms[index]).tag(index) }
            }
            .help(tr("Verarbeitet einzelne Texturen vor dem Zeichnen.", "Processes individual textures before drawing."))
            if filter == 12 {
                Text(tr("Anime4K CNN 2× (S) rekonstruiert Details. Bei feinen Konturen mit dem Original vergleichen.",
                        "Anime4K CNN 2× (S) reconstructs details. Compare fine lines with the original."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if filter == 10 {
                Label(tr("Automatische Auswahl anhand der Textureigenschaften.",
                         "Automatic selection based on texture properties."), systemImage: "wand.and.stars")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if filter != 11 {
                Toggle(tr("Schrift verbessern", "Enhance fonts"), isOn: flag("fontEnabled"))
                    .help(tr("Für geeignete Alphamasken. Auch Symbole können betroffen sein.",
                             "For compatible alpha masks. Icons may also be affected."))
            }
            if [1,2,9,10,11,12].contains(filter) || flag("fontEnabled").wrappedValue {
                strength(tr("Texturschärfe", "Texture detail"), "textureSharpness")
                    .help(tr("Beim Spielstart auf geeignete Texturen und Schriftmasken anwenden.",
                             "Apply at game launch to compatible textures and font masks."))
            }
            if enabled && options.count > 1 {
                Picker(tr("Texturfaktor", "Texture scale"), selection: Binding(
                    get: { scaleForFilter }, set: { number("textureScale").wrappedValue = $0 }
                )) {
                    ForEach(options, id: \.self) { scale in
                        Text(scale == 0 ? tr("Automatisch", "Automatic") : "\(scale)×").tag(Double(scale))
                    }
                }
                if scaleForFilter == 0 && factor == 1 {
                    Text(tr("Bei 1× einen eigenen Texturfaktor wählen.", "Select a separate texture scale at 1×."))
                        .foregroundStyle(.orange)
                } else if scaleForFilter >= 6 {
                    Text(tr("Große Faktoren erhöhen den Speicherbedarf.", "High factors use more memory."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if enabled {
                Toggle(tr("Beim Vorspulen reduzieren", "Reduce during fast-forward"), isOn: flag("adaptiveFast"))
                    .help(tr("Verringert den Aufwand für neue Texturen beim Vorspulen.",
                             "Reduces work on new textures during fast-forward."))
                Button(tr("Texturfilter zurücksetzen", "Reset texture filters")) {
                    selectFilter(0)
                    var next = values
                    for k in ["textureScale", "textureSharpness", "fontEnabled", "adaptiveFast"] { next[k] = defaults[k] }
                    persist(next)
                }
            }
        } header: { Text(tr("Texturverbesserung", "Texture enhancement")) }
          footer: { Text(tr("Nach Änderungen das Spiel neu starten. Filter können Schrift und Symbole verändern.",
                            "Restart the game after changes. Filters can affect text and icons.")) }
    }
    var textureCache: some View {
        Section {
            Picker(tr("Arbeitsspeicher", "Memory"), selection: number("memoryMiB")) {
                ForEach(Self.memorySizes, id: \.self) { Text("\($0) MiB").tag(Double($0)) }
            }
            Picker(tr("Lokaler Speicher", "Disk"), selection: number("cacheMiB")) {
                ForEach(Self.diskSizes, id: \.self) { size in
                    Text(size == 0 ? tr("Aus", "Off") : "\(size) MiB").tag(Double(size))
                }
            }
            SoraCacheStatus(title: title, de: de)
            SoraTextureInspector(title: title, de: de)
        } header: { Text(tr("Texturcache", "Texture cache")) }
          footer: { Text(tr("Der lokale Cache kann Spieltexturen enthalten. Er bleibt auf diesem Mac.",
                            "The disk cache can contain game textures and stays on this Mac.")) }
    }
    var effects: some View {
        Section {
            Picker(tr("Bildschirm","Screen"),selection:$bottom) {
                Text(tr("Oben","Top")).tag(false)
                Text(tr("Unten","Bottom")).tag(true)
            }.pickerStyle(.segmented)
            DisclosureGroup(tr("Live-Vorschau","Live preview")) {
                SoraShaderPreview(values:values,prefix:prefix,split:preview ? split : 0)
                    .aspectRatio(10.0/3.0,contentMode:.fit)
                    .clipShape(RoundedRectangle(cornerRadius:8))
                    .accessibilityLabel(tr("Testbild für Farbe und Schärfe","Color and sharpness test image"))
            }
            Toggle("FXAA",isOn:flag(prefix+"fxaa"))
            Toggle("FidelityFX CAS",isOn:flag(prefix+"cas"))
            if flag(prefix+"cas").wrappedValue {
                strength(tr("Ausgabeschärfe", "Output sharpness"), prefix+"sharpness")
                Toggle(tr("Nur Helligkeit schärfen","Sharpen luminance only"),isOn:flag(prefix+"luma"))
                    .help(tr("Begrenzt Farbverschiebungen an feinen Konturen.",
                             "Reduces color shifts on fine edges."))
                if flag(prefix+"fxaa").wrappedValue {
                    Picker(tr("Reihenfolge","Order"),selection:flag(prefix+"first")) {
                        Text("FXAA → CAS").tag(false)
                        Text("CAS → FXAA").tag(true)
                    }
                }
            }
            DisclosureGroup(tr("Farben","Colors")) {
                adjust(tr("Helligkeit","Brightness"),"brightness")
                adjust(tr("Kontrast","Contrast"),"contrast")
                adjust("Gamma","gamma")
                adjust(tr("Sättigung","Saturation"),"saturation")
                adjust(tr("Wärme","Warmth"),"warmth")
                adjust(tr("Dynamik","Vibrance"),"vibrance")
            }
            Toggle(tr("Vorher und nachher","Before and after"),isOn:$preview)
                .onChange(of:preview) { refresh() }
            if preview {
                HStack { Text(tr("Vorher","Before")); Slider(value:$split); Text(tr("Nachher","After")) }
                    .onChange(of:split) { refresh() }
            }
            Toggle(tr("Bildeffekte beim Vorspulen aussetzen","Bypass postprocessing during fast-forward"),isOn:flag("bypass"))
            Button(tr("Auf anderen Bildschirm übertragen","Copy to other screen")) {
                var next = values
                let other = bottom ? "t." : "b."
                for (k,v) in values where k.hasPrefix(prefix) { next[other + k.dropFirst(2)] = v }
                persist(next)
            }
            Button(tr("Effekte zurücksetzen","Reset effects")) {
                var next = values
                for (k,v) in defaults where k.hasPrefix(prefix) { next[k] = v }
                persist(next)
            }
        } header: { Text(tr("Metal · Bildeffekte","Metal · Postprocessing")) }
          footer: { Text(tr("Der Regler vergleicht die Bildeffekte in der Vorschau und im laufenden Spiel. 3D-Auflösung und Texturen bleiben gleich.",
                            "Compare output effects in the preview and in the running game. Internal resolution and textures stay the same.")) }
    }
    var body: some View {
        if title == 0 {
            basicGraphics.onAppear { reload() }
            Toggle(tr("Erweiterte Einstellungen","Advanced settings"),isOn:$settings.expandGraphics)
        }
        if title != 0 || settings.expandGraphics { detailedGraphics }
    }
    @ViewBuilder var detailedGraphics: some View {
        presets.onAppear { reload() }.id("profiles")
        textures.id("textures")
        textureCache.id("cache")
        effects.id("effects").onDisappear {
            preview = false
            FujiCoreController.shared().refreshSoraPost(0)
        }
    }
}
