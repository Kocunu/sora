# 0.4.1 limitations

- See [texture limits](TEXTURES.md). Automatic recognition is heuristic. Deferred reconstruction after fast-forward differed slightly in the Awakening comparison. Keep reduction off for maximum fidelity.

- Metal display effects can be set per screen. Texture filters are shared and may soften small type. Use Sharp HD for text. High factors depend on available memory and surface dimensions.
- Fast-forward can skip display effects. Changing internal scale would invalidate cached surfaces and remains a manual choice. No automatic portrait or HUD detection. Additional neural filters are deferred.

- States require the same build or an explicitly listed predecessor (0.2.0, 0.3.0, 0.3.1 and selected 0.4.0 previews), title, source file, version, renderer and compatible CPU settings. Keep the matching app and use regular in-game saves between builds. State thumbnails may show the next rendered frame. Check disk use of permanent backups manually.
- Migration handles standard SD paths and selected missing local Fuji preferences. It does not reconcile versions or import all library metadata. Add ROM directories separately.
- The reported intense gold overlay in the Awakening 3D battle needs personal confirmation. The controlled reproduction showed weak bloom instead. Other animated effects and shadow formats still need coverage.
- MoltenVK reports an unsupported primitive restart option. No obvious missing element appeared in the compared Awakening menu. Other scenes and custom textures may differ.
- Physical controller behavior, audible playback, live cheats, amiibo and full German/English layouts need confirmation. The package is locally signed and has no notarization.

- Only one mod and one texture pack can be active per game. Real HD packs, layered mod profiles and an update installation/removal cycle remain unverified. External transfer accepts SORA export folders for SD save data. Extra data uses local backup and restore.
- A Metal 4 compiler crash coincided with concurrent archive serialization in a stress run. Access is now synchronized and the affected test passed. Longer sessions remain unverified.
- Full camera capture, native multiplayer rooms, a freeform dual-window editor and full upstream debugger tools are outside this candidate. Offscreen checks cannot validate macOS window transitions or input focus.
