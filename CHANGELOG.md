# Changes

## 0.5.2 — DualSense Edge

Map the back paddles in Controls and check each press with live indicators. Hold the left paddle to fast-forward, or tap the right paddle to toggle it. L3 and R3 now also support both modes.

## 0.5.1 — Release privacy

Removed local source paths from release builds. The packaging check now rejects user paths, private files and external symlinks. No changes to gameplay or save locations.

## 0.5.0 — Native macOS experience

Adds home, collections, activity history, searchable settings, title profile transfer, layout previews, controller mapping conflict resolution, save state gallery, pause controls and configurable HUD. Preserves 0.4.1 rendering.

## 0.4.1 — Intelligent Texture Enhancement

- Select reconstruction per texture on Metal, including ETC2, alpha masks, Spline36 and Anime4K CNN x2 S.
- Inspect captured originals, compare eligible results and override individual textures. Optional local LRU cache.
- Tune texture detail separately from live output CAS. RPG Remaster Sharp uses bounded luminance adjustments and skips FXAA.

## 0.4.0 — Advanced graphics

- Select 1–8×, 10× or 12× internal rendering independently of texture enhancement and integer presentation.
- Process cached Metal textures with Anime4K, integer xBRZ 2–6× or ScaleFX 3×. Preserve alpha and compressed texture orientation.
- Chain FXAA, FidelityFX CAS and color adjustments separately per screen. Preview the result and bypass display effects during fast-forward.
- Use seven graphics presets, per-title overrides and local JSON import and export.

## 0.3.1 — Metal renderer accuracy

- Restrict Metal transfers to the requested mip level. This restores missing glow in the tested Awakening 3D battle.
- Preserve both equations in mixed shader blending, correct procedural texture coordinates and mip bias, and fix partial ETC2 copies and multisample feedback.
- Mirror flipped scissor bounds in scaled framebuffer coordinates.
- Accept matching states from the released 0.3.0 revision. Keep renderer and integrity checks.

## 0.3.0 — Playable Release Candidate

- Switch titles from the Emulation menu. Open the inspector to review saved previews, timestamps and per-game CPU, audio, graphics and layout options.
- Select a quick slot per title and automatic saves every 5, 10, 15 or 30 minutes of active play. Import and export in-game saves separately through Content.
- Remap the speed keys or use an Apple controller stick and trigger as a stylus. Select a microphone source, Cubeb minimum buffer, stereo output or fullscreen launch.
- Inspect pack details and switch the active mod or texture pack. Protect installations against application termination from every import entry point.
- Keep guest execution independent of busy presentation queues in fast-forward. Separate game FPS and output submissions in the timing display. Guard Metal 4 shader archive writes during compilation.

## 0.2.0 — Feature Parity preview

Integrated Fuji 0.4.0, native Apple input and audio, guarded save states, save recovery, title-specific package checks, mod and texture management, game profiles, a command palette and a new icon. See docs/COMPATIBILITY.md for the tested subset.

## 0.1.0 — Foundation

Separated the app and data paths. Preserved the local speed and multilingual CIA patch on Fuji 0.2.1. Added an arm64 build and offscreen checks.
