# SORA 0.4.1 · Texturen und Schärfe

Wähle unter **Einstellungen → Grafik** Metal und **RPG Remaster Sharp**. Starte das Spiel neu. Das Profil kombiniert 6× interne Auflösung, 4× Texturrekonstruktion, 16× AF, Schriftmasken, 35 % Texturschärfe und 40 % CAS im Helligkeitsmodus auf beiden Bildschirmen. FXAA bleibt aus. Für fein gezeichnete Porträts ist **Anime CNN** eine Alternative mit 2× Texturrekonstruktion.

- Die Ausgabeschärfe lässt sich je Bildschirm live von 0 bis 100 % regeln. Bei 0 % entfällt der Schärfepass. Der Vergleichsregler trennt die Bildeffekte. Die Texturschärfe greift beim nächsten Spielstart.
- **Intelligent Hybrid** wählt nach Textureigenschaften. **RPG Remaster** ergänzt Schriftmasken. Bei unsicherer Erkennung können Originale oder einzelne Symbole anders ausfallen. Die automatische Auswahl erkennt keine Figuren oder Textinhalte.
- **Texturen ab nächstem Spielstart erfassen** sammelt bei aktivem Filter bis zu 512 Originale im RAM. Unter **Texturen ansehen** gibt es Zoom, einen Vergleich für verfügbare GPU-Ergebnisse und Regeln je Textur. Regeln gelten für die erfasste Basisstufe ab dem nächsten Start. Je 32 MiB begrenzen Originale und Vorschauen. Erfasste Bilder werden beim nächsten Aufnahmestart ersetzt.
- Der lokale Cache ist standardmäßig aus. Wähle eine Größe, starte neu und prüfe Treffer und Speicher im Spielinspektor. Dateien liegen in `~/Library/Application Support/SORA/enhanced/<Titel-ID>/`. Die Speichergrenze betrifft den RAM-Cache der gespeicherten Ergebnisse. Die GPU verwaltet ihre Oberflächen separat. Treffer auf der Festplatte werden synchron gelesen. Schreibvorgänge erfolgen asynchron. Nur vollständige, geeignete RGBA8-Stufen bis 16 MiB werden gespeichert. Bei hoher Last wird die Speicherung ausgelassen.
- Die optionale Reduktion beim Vorspulen verwendet für neue Texturen vorübergehend bilineare Rekonstruktion. Die Rückkehr zur vollen Qualität erfolgt bei erneuter Verwendung und ist experimentell.

## Pipeline

| Stufe | Verarbeitung |
|---|---|
| Dekodierung | Bestehende PICA-Dekodierung und native ETC2-Uploads. Die Klassifikation liest begrenzte Stichproben der gekachelten Quelldaten. |
| Upload | Metal-Fragmentpässe vor der Rasterisierung. Nearest, bilinear, Catmull-Rom, Spline36, Anime4K, xBRZ 2–6×, ScaleFX 3×, MMPX 2×, ScaleForce, Anime4K CNN x2 S und Alphamasken. Die UI begrenzt die Faktoren je Verfahren. |
| Texturschärfe | Ein optionaler Durchlauf auf dem Quell-Mip mit lokalen Farbgrenzen vor Anime4K, CNN, Spline36 und bikubischer Rekonstruktion. Bei Schriftmasken wird die Alpha-Kontur angepasst. |
| Abtastung und Rasterisierung | Bestehende Gast-UVs, Sampler, Mip-Stufen und interne 3D-Auflösung. Renderziele, Schatten, Teilübertragungen und eigene HD-Pakete sind vom neuen persistenten Cache ausgeschlossen. |
| Komposition | Die Bildschirme werden für die Zielgröße zusammengesetzt, gegebenenfalls nach MetalFX. FXAA, CAS und Farben folgen anschließend pro Bildschirm. FXAA und CAS lassen sich umordnen. |
| Ausgabe | Der reguläre Präsentationspfad liest bei identischen Abmessungen exakt ein Texel. Bei Größenänderung kann ein älteres Bild vorübergehend interpoliert werden. CAS begrenzt das Ergebnis auf lokale Farbwerte. |

Der neue Pfad betrifft Metal. Vulkan behält seine bestehenden Filter. Software-Rendering, fremde HD-Pakete, vollständige Atlasgrenzen, bewegte Kampfszenen und physische externe Displays wurden für diesen Stand nicht umfassend geprüft. Der Inspektor bietet keinen Offline-Stapelexport. ArtCNN, CuNNy, Real-ESRGAN und separate Core-ML-Modelle sind nicht integriert.

## Herkunft

Der Uploadpfad stammt aus [Fuji](https://github.com/jaluraDEV/azahar-fuji) und der [Azahar](https://github.com/azahar-emu/azahar)- und Citra-Codebasis. Vergleichspunkte waren [PPSSPP](https://github.com/hrydgard/ppsspp/blob/master/GPU/Common/TextureCacheCommon.cpp) für das Nachholen ausgelassener Skalierung, [Dolphin](https://github.com/dolphin-emu/dolphin/blob/master/Source/Core/VideoCommon/TextureCacheBase.cpp) für Mip-Stufen und [melonDS X432R+](https://github.com/ZironZ/melonDS-X432R-Plus/tree/x432r-plus) für den Hybridansatz. Vorhandene Ports sind in [ScaleFX](SCALEFX.md) und [xBRZ](XBRZ.md) dokumentiert. Die Metal-Portierung von [Anime4K CNN x2 S](https://github.com/bloc97/Anime4K/blob/master/glsl/Upscale/Anime4K_Upscale_CNN_x2_S.glsl) übernimmt die Gewichte und erhält die ursprüngliche Transparenz. Hinweise stehen in den Shaderdateien.
