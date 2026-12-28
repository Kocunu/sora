<div align="center">
  <img src="docs/images/sora.png" alt="" width="96">
  <h1>SORA</h1>
  <p>A native Nintendo 3DS emulator for Apple Silicon Macs.</p>
  <p>
    <strong><a href="https://github.com/Kocunu/sora/releases/download/sora-v0.5.2/SORA-0.5.2-macOS-arm64.zip">Download SORA 0.5.2 for Mac</a></strong> ·
    <a href="https://github.com/Kocunu/sora/releases/tag/sora-v0.5.2">Release notes</a> ·
    <a href="https://github.com/Kocunu/sora/releases/download/sora-v0.5.2/SHA256SUMS.txt">SHA-256</a>
  </p>
  <p>macOS 26 or later · English and German</p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/controls-dark.png">
    <img src="docs/images/controls-light.png" alt="SORA’s Controls window with a 3DS button diagram and keyboard mappings" width="760">
  </picture>
</div>

## Start playing

1. Unzip the download and drag **SORA.app** to **Applications**.
2. Open SORA and press **⇧⌘O** to add your games folder.
3. Double-click a game to play. Press **⌘K** to find games, commands, and settings.

SORA is ad hoc signed and has not been notarized by Apple. Bring your own compatible games. The download includes no games, keys, or firmware.

Source builds can expose a [single-game launcher protocol](docs/LAUNCHER.md). Check bundle support before use.

## Tune each game

Start with **Metal** and **HD** for 4× internal resolution. Try **Vulkan** if a scene looks wrong. You can also install HD texture packs, choose how the two screens fit your display, and save different settings for each game.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/graphics-dark.png">
    <img src="docs/images/graphics-light.png" width="49%" alt="Graphics settings with Metal, 4× native resolution and the HD preset">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/screens-dark.png">
    <img src="docs/images/screens-light.png" width="49%" alt="Five screen layouts, with Large Screen selected and a 4× size ratio">
  </picture>
</p>

| Shortcut | Action |
| --- | --- |
| [DualSense Edge](docs/CONTROLS.md#dualsense-edge) | Hold the left paddle or tap the right to toggle fast-forward |
| Tab / Hold Space | Toggle fast-forward / speed up until you release |
| ⌘S / ⌘L | Quick save / quick load |
| ⇧⌘X | Swap screens |
| ⌘I | Install an update or DLC with the game closed |

Save in-game regularly. Quick states can depend on the emulator version and graphics settings.

## Fast-forward

On an M3 Max with Metal at 6× resolution, SORA 0.3.0 reached **12.2× normal speed** in *Fire Emblem Awakening* and **25.4×** in *Strange Journey Redux*. Both short tests measured scenes waiting for input. [See the benchmark](docs/PERFORMANCE.md)

[All controls](docs/CONTROLS.md) · [Graphics guide (DE)](docs/TEXTURES.md) · [Known issues](docs/KNOWN_ISSUES.md) · [Build from source](docs/BUILDING.md)

Built on [Azahar](https://github.com/azahar-emu/azahar) and Citra. [GPLv3](LICENSE) · [Credits and licenses](THIRD_PARTY_NOTICES.md) · [Upstream history](docs/UPSTREAM.md)
