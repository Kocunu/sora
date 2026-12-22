// SPDX-License-Identifier: GPL-2.0-or-later

import AppKit
import SwiftUI

/// The bridge reads these global preferences at boot, before creating the GPU.
/// Store deviations from core defaults so an empty defaults domain works too.
struct SoraGraphicsView: View {
    let graphicsAPI: Int
    @ObservedObject private var language = LocalizationStore.shared
    @AppStorage("SoraDisableHWShader") private var softwareShaders = false
    @AppStorage("SoraDisableShaderJIT") private var interpreter = false
    @AppStorage("SoraDisableAccurateMul") private var fastMultiply = false
    @AppStorage("SoraNearestDisplay") private var nearestDisplay = false
    @AppStorage("SoraPreloadTextures") private var preload = false
    @AppStorage("SoraSyncTextures") private var synchronous = false
    @AppStorage("SoraDumpTextures") private var dump = false
    @AppStorage("SoraSkipRightEye") private var skipRightEye = false
    @AppStorage("SoraTextureFilter") private var filter = 0
    @AppStorage("SoraTextureSampling") private var sampling = 0
    @AppStorage("sora.stereo") private var stereo = 0
    @AppStorage("sora.depth") private var depth = 50
    @AppStorage("sora.swapEyes") private var swapEyes = false
    @ViewState private var confirmReset = false

    private func tr(_ de: String, _ en: String) -> String {
        language.resolvedLanguage == .german ? de : en
    }

    private func inverted(_ value: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { !value.wrappedValue }, set: { value.wrappedValue = !$0 })
    }

    static func modes(_ de: Bool) -> [String] {
        de ? ["2D · links", "Nebeneinander", "Nebeneinander · volle Breite", "Anaglyph",
              "Zeilenweise", "Zeilenweise · umgekehrt", "2D · rechts"]
           : ["2D · left", "Side by side", "Side by side · full width", "Anaglyph",
              "Interlaced", "Reverse interlaced", "2D · right"]
    }

    var body: some View {
        Form {
            Section {
                Toggle(tr("Hardware-Shader", "Hardware shaders"), isOn: inverted($softwareShaders))
                Toggle("Shader JIT", isOn: inverted($interpreter))
                Toggle(tr("Präzise Multiplikation", "Accurate multiplication"), isOn: inverted($fastMultiply))
                Toggle(tr("Rechtes Auge überspringen", "Skip right-eye rendering"), isOn: $skipRightEye).disabled(stereo != 0)
            } header: {
                Text(tr("Ab dem nächsten Spielstart · Alle Spiele", "Next game launch · All games"))
            } footer: {
                Text(tr(
                    "Bei Grafikfehlern Hardware-Shader testweise abschalten. Der JIT beschleunigt CPU-Shader. Spiele können präzise Multiplikation erzwingen oder sperren. Das rechte Auge nur bei 2D-Ausgabe überspringen.",
                    "For rendering issues, try disabling hardware shaders. JIT speeds up CPU shaders. Games can force accurate multiplication on or off. Only skip the right eye for 2D output."
                ))
            }

            Section {
                let modes = Self.modes(language.resolvedLanguage == .german)
                Picker(tr("Bildmodus", "Output mode"), selection: $stereo) {
                    ForEach(modes.indices, id: \.self) { Text(modes[$0]).tag($0) }
                }
                if stereo != 0 {
                    Stepper(tr("3D-Tiefe", "3D depth") + " · \(depth) %", value: $depth, in: 0...100, step: 5)
                    if stereo != 6 {
                        Toggle(tr("Augen vertauschen", "Swap eyes"), isOn: $swapEyes)
                    }
                }
            } header: {
                Text(tr("Stereoskopie · Metal und Vulkan", "Stereoscopy · Metal and Vulkan"))
            } footer: {
                Text(tr("3D benötigt ein kompatibles Spiel und kann mehr GPU-Zeit benötigen. Das rechte Auge bleibt für diese Modi aktiv.",
                        "3D requires a compatible game and can increase GPU load. These modes keep right-eye rendering enabled."))
            }

            Section {
                if graphicsAPI == 1 {
                    Picker(tr("Texturfilter", "Texture filter"), selection: Binding(
                        get: { filter <= 5 ? filter : 0 }, set: { filter = $0 })) {
                        let names = SoraEnhancements.filterNames(german: language.resolvedLanguage == .german)
                        ForEach(0..<6, id: \.self) { i in Text(names[i]).tag(i) }
                    }
                }
                Picker(tr("Texturabtastung", "Texture sampling"), selection: $sampling) {
                    Text(tr("Vom Spiel festgelegt", "Game controlled")).tag(0)
                    Text(tr("Nächster Nachbar", "Nearest neighbor")).tag(1)
                    Text("Linear").tag(2)
                }
                Toggle(tr("Bildausgabe glätten", "Smooth display scaling"), isOn: inverted($nearestDisplay))
            } header: {
                Text(tr("Skalierung · Metal und Vulkan", "Scaling · Metal and Vulkan"))
            } footer: {
                Text(tr(
                    "Metal-Texturfilter findest du unter Grafik. Vulkan verwendet die interne Auflösung. Die Glättung betrifft die Bildausgabe. MetalFX kann sie übernehmen.",
                    "Choose Metal texture filters in Graphics. Vulkan uses the internal resolution. Smoothing affects the final image. MetalFX can override it."
                ))
            }

            Section {
                Toggle(tr("Texturen vorladen", "Preload textures"), isOn: $preload)
                Toggle(tr("Asynchron laden", "Load asynchronously"), isOn: inverted($synchronous))
                    .disabled(preload)
                Toggle(tr("Spieltexturen als PNG speichern", "Dump game textures as PNG"), isOn: $dump)
                let directory = URL.applicationSupportDirectory.appending(path: "SORA/dump/textures")
                if FileManager.default.fileExists(atPath: directory.path) {
                    Button(tr("Exportordner im Finder öffnen", "Show dump folder in Finder")) {
                        NSWorkspace.shared.open(directory)
                    }
                }
            } header: {
                Text(tr("Texturpakete und Export", "Texture packs and export"))
            } footer: {
                Text(tr(
                    "Eigene Texturen im Spielinspektor aktivieren. Vorladen verlängert den Start und erhöht den Speicherbedarf. Asynchrones Laden kann kurz Originaltexturen zeigen. PNG-Exporte können viel Speicherplatz belegen.",
                    "Enable custom textures in the game inspector. Preloading increases startup time and memory use. Asynchronous loading can briefly show original textures. PNG dumps can use substantial disk space."
                ))
            }

            Button(tr("Diese Seite zurücksetzen …", "Reset this page…")) { confirmReset = true }
        }
        .formStyle(.grouped)
        .alert(tr("Grafikoptionen dieser Seite zurücksetzen?", "Reset graphics options on this page?"),
               isPresented: $confirmReset) {
            Button(tr("Zurücksetzen", "Reset"), role: .destructive) {
                softwareShaders = false
                interpreter = false
                fastMultiply = false
                nearestDisplay = false
                preload = false
                synchronous = false
                dump = false
                skipRightEye = false
                stereo = 0
                depth = 50
                swapEyes = false
                UserDefaults.standard.removeObject(forKey:"sora.post.0")
                FujiCoreController.shared().refreshSoraPost(0)
                filter = 0
                sampling = 0
            }
            Button(tr("Abbrechen", "Cancel"), role: .cancel) {}
        }
    }
}
