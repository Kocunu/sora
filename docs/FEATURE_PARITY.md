# SORA 0.5.0 feature audit

The native UI now adds a command palette with setting destinations, onboarding, library collections, controller pages, profile transfer, a pause panel and a save state gallery. Coverage remains partial for individual setting resets, universal search, live controller verification and independent display windows. State transfers copy the state file only.

## 0.4.1 upstream baseline

Stable release comparison checked on 2026-12-22 against [Azahar 2127.1.1](https://github.com/azahar-emu/azahar/releases/tag/2127.1.1) and Fuji 0.4.0. The integrated [Fuji v0.4.0](https://github.com/jaluraDEV/azahar-fuji/tree/v0.4.0) brings GameController, CoreHaptics, CoreAudio, its own CIA path and experimental MetalFX interpolation to the earlier baseline. SORA keeps title validation and the local shortcuts. Status below describes code available in the native frontend. See COMPATIBILITY.md for runtime evidence.

| Area | SORA | Changes and remaining gaps |
|---|---|---|
| General and emulation settings | PARTIALLY IMPLEMENTED | Migration, reset, pause, restart and speed presets through 1600%, custom and unlimited. Incomplete storage options. |
| CPU and ARM64 JIT configuration | IMPLEMENTED | Global and per-title guest clock and CPU JIT controls. |
| Renderer configuration | IMPLEMENTED | Metal, Vulkan and software with title overrides. Metal blits now isolate mip levels. See COMPATIBILITY.md for the opening battle comparison. |
| Graphics and shaders | PARTIALLY IMPLEMENTED | Hardware shaders, shader JIT, accurate multiplication, caches, sampling and right-eye control. Stereo pairs, interlacing, anaglyph, eye selection and depth. Metal supports per-screen FXAA, CAS, color, split preview and fast-forward bypass. Shared texture cache supports Anime4K, integer xBRZ and ScaleFX. Internal factors 1–8×, 10× and 12×. Additional Metal profiles, coverage reconstruction, per-texture rules, CNN, optional persistent cache and live luminance sharpening. See TEXTURES.md. No semantic asset selection or external shader editor. |
| Audio | PARTIALLY IMPLEMENTED | Fuji native output, device selection, stretching and fast-forward mute. Per-game relative volume and stretching. Cubeb minimum buffer configurable. CoreAudio uses device timing. |
| Input and hotkeys | PARTIALLY IMPLEMENTED | Profiles, calibration, motion, touchpad and selected command bindings. Optional Apple controller right-stick stylus, adjustable trigger, editable speed keys with conflicts checked. Incomplete menu remapping. |
| Library and game properties | PARTIALLY IMPLEMENTED | History, favorites, inspector, state previews, title profiles and in-session switching. Metadata import incomplete. |
| Save states | IMPLEMENTED | SoraStates manages ten manual slots, per-title quick slot, configurable active-play autosaves, previews and recovery. Compatible 0.2.0 release archives accepted after validation. |
| Save data management | PARTIALLY IMPLEMENTED | Backup and recovery for standard SD paths plus checked SORA save-folder export and import. Other storage layouts remain open. |
| CIA installation | IMPLEMENTED | Batch import, duplicate and version checks, result inventory and title filtering for compatible packages. |
| Updates and DLC | PARTIALLY IMPLEMENTED | Content view, targeted install, storage and confirmed removal. Real update cycle pending. |
| Mods and custom textures | PARTIALLY IMPLEMENTED | Folder and ZIP imports, metadata, switching with rollback, adoption of existing packs, preload and dump. One active pack per category. |
| Cheats and amiibo | PARTIALLY IMPLEMENTED | SoraTools exposes offline cheats and NFC file operations. Live checks pending. |
| Microphone | IMPLEMENTED | Device, silence and simulated static via existing audio input providers. |
| Camera | CORE SUPPORT EXISTS BUT UI MISSING | The Qt capture provider needs a native equivalent. |
| System configuration | PARTIALLY IMPLEMENTED | Clock, profile, model, SD migration. No full virtual SD management. |
| Language and region | IMPLEMENTED | English, German and system UI plus guest settings. |
| Layouts and fullscreen | PARTIALLY IMPLEMENTED | Per-game geometry, rotation and scaling. Optional fullscreen launch. No independent screen editor. |
| Multiplayer | DEFERRED | Core networking present. No native room UI. |
| Screenshots | IMPLEMENTED | Active viewport capture. |
| Diagnostics and performance | PARTIALLY IMPLEMENTED | Logging, requested and achieved speed, guest FPS, presentation submissions and frame time. No native Qt-equivalent debugger. |

## Native frontend baseline

This source audit freezes the starting point before SORA-specific changes. The status column describes **modified Fuji** (`c01ce47`). Stock Fuji [v0.2.1](https://github.com/jaluraDEV/azahar-fuji/tree/v0.2.1) (`4e4ff85`) is identical for these categories except where marked **patch**. The table below retains the original patch comparison. Implementation means a connected code path, without implying runtime validation.

Official desktop reference [Azahar 2127.1.1](https://github.com/azahar-emu/azahar/releases/tag/2127.1.1) (`5f88522`). Spot checks used the tagged [Qt actions](https://github.com/azahar-emu/azahar/blob/2127.1.1/src/citra_qt/citra_qt.cpp), [game menu](https://github.com/azahar-emu/azahar/blob/2127.1.1/src/citra_qt/game_list.cpp), [configuration](https://github.com/azahar-emu/azahar/blob/2127.1.1/src/citra_qt/configuration/configure_dialog.cpp) and [CPU settings](https://github.com/azahar-emu/azahar/blob/2127.1.1/src/citra_qt/configuration/configure_debug.cpp). The tagged Git tree is now available locally. Qt behavior beyond the reviewed paths remains unverified.

| Area | Modified Fuji | Native scope and gaps vs desktop |
|---|---|---|
| General settings | PARTIALLY IMPLEMENTED | Preferences, reset and language selection. No equivalent storage panel. |
| Emulation settings | PARTIALLY IMPLEMENTED | Pause, stop and speed limit. Native slider and bridge cap at 400%, core frame limit at 1000%. **Patch** adds an independent unlimited override. |
| CPU configuration | CORE SUPPORT EXISTS BUT UI MISSING | Qt debug panel controls guest clock separately from frame speed. |
| ARM64 JIT configuration | CORE SUPPORT EXISTS BUT UI MISSING | CPU JIT defaults on. No native JIT selector. |
| Graphics settings | PARTIALLY IMPLEMENTED | Resolution, VSync, anisotropy and MetalFX. Missing stereoscopy and right-eye controls. |
| Renderer configuration | IMPLEMENTED | Metal, Vulkan and software selectors globally and per game. Output quality requires separate checks. |
| Shader functionality | PARTIALLY IMPLEMENTED | Async Metal/Vulkan, disk cache, per-title Metal cache clearing. No shader JIT or accuracy controls. |
| Audio settings | PARTIALLY IMPLEMENTED | Volume and stretching. Device routing and DSP selection absent. |
| Input configuration | PARTIALLY IMPLEMENTED | Keyboard and SDL remapping, mouse touch and reset. Missing Qt motion and profile controls. |
| Hotkeys | PARTIALLY IMPLEMENTED | Fixed commands. **Patch** adds Tab toggle, Space hold and CIA shortcut. No editable action map. |
| Game library | PARTIALLY IMPLEMENTED | Asynchronous directories, installed titles, icons, grid/list, search and sorting. Limited history and metadata management. |
| Game properties | PARTIALLY IMPLEMENTED | Inspector, paths and individual overrides, without complete installed content inventory. |
| Save states | CORE SUPPORT EXISTS BUT UI MISSING | Qt exposes slots. No native load or save action in baseline. |
| Save data management | PARTIALLY IMPLEMENTED | Inspector provides folder access. No managed backups or restore. |
| CIA installation | PARTIALLY IMPLEMENTED | Stock has core only. **Patch** connects AM checks and installation, multiple selections, progress, localized results and refresh. No inventory verification. |
| Game updates | PARTIALLY IMPLEMENTED | **Patch** provides compatible CIA path. No dedicated version or uninstall controls as in Qt. |
| DLC management | PARTIALLY IMPLEMENTED | **Patch** provides compatible CIA path. Missing Qt DLC location and removal actions. |
| Mods | PARTIALLY IMPLEMENTED | Mod directory exposed. No pack import, conflict handling or activation manager. |
| Texture replacement | PARTIALLY IMPLEMENTED | Title override, texture directory and core preload hook. No pack selector or dumping UI. |
| Cheats | CORE SUPPORT EXISTS BUT UI MISSING | No native counterpart to Qt cheat editor. |
| Amiibo | CORE SUPPORT EXISTS BUT UI MISSING | Qt offers NFC file load and removal. |
| Camera | CORE SUPPORT EXISTS BUT UI MISSING | CAM settings exist. Native capture backend availability unverified. |
| Microphone | CORE SUPPORT EXISTS BUT UI MISSING | Apple permission callback registered. No audio input selector. |
| System configuration | PARTIALLY IMPLEMENTED | New 3DS, clock, profile, country and play coins. No virtual storage management. |
| Language and region | IMPLEMENTED | English, German and system UI preference. Separate guest language and region. |
| Screen layouts | PARTIALLY IMPLEMENTED | Default, single, large, side, hybrid and swap. No separate windows or geometry editor. |
| Fullscreen | PARTIALLY IMPLEMENTED | Standard macOS window behavior. No dedicated Qt-style viewport action found. |
| Multiplayer | CORE SUPPORT EXISTS BUT UI MISSING | Qt room browser, host and direct connect absent from SwiftUI. |
| Screenshots | IMPLEMENTED | Viewport action, destination and result notification. Disabled while paused. |
| Debugging and diagnostics | PARTIALLY IMPLEMENTED | Logging and visible errors. No Qt debugger panel. |
| Performance monitoring | PARTIALLY IMPLEMENTED | Sampled game FPS and emulation speed. No separate presentation rate or frame timing. |

## Integration evidence

- Compare `git diff 4e4ff85 c01ce47` for the eight-file speed and installer patch. Native evidence lives under `src/azahar_fuji_mac` in `FujiBridge.mm`, `Swift/SettingsStore.swift`, `Swift/GameInspectorSheet.swift`, `Swift/LibraryView.swift` and `Swift/GameSessionStore.swift`.
- In `src/core/savestate.cpp`, file operations check loader support. Loading also rejects multiplayer connections and incompatible builds. Buffer callers must preserve equivalent guards. Do not equate state restoration with in-game save backup.
- The stable release specifically fixes disabled right-eye rendering. The right_eye_disabler source matches 2127.1.1 and the GPU swap and draw hooks are present. Renderer behavior still needs visual validation.
