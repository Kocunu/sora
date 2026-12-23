# Default shortcuts

| Keys | Action |
|---|---|
| ⌘O / ⇧⌘O | Open game / add game folder |
| ⌘I / ⌘R | Install compatible packages / refresh |
| ⌘K | Search commands |
| ⌘P / ⌘. | Pause or resume / stop |
| ⌘S / ⌘L | Quick save / load |
| ⇧⌘S | Manage states during supported gameplay |
| ⇧⌘X | Swap screens |
| Tab | Toggle fast-forward, unlimited by default |
| Space | Hold fast-forward and restore the prior selection on release |

⌘Tab remains a system shortcut. Losing focus clears held input and retains the toggle. Requested speed and measured emulation speed can differ.

Use ⇧⌘S to choose the quick slot for the active title and the automatic interval. The automatic slot is separate. The game inspector offers a read-only list while stopped. Quick load keeps an emergency backup and asks for confirmation.

Controller settings offer optional right-stick stylus control with a left or right trigger, sensitivity and speed-key remapping. Enabling the stylus reserves the chosen trigger and right stick. The crosshair requires Metal or Vulkan. Select Switch Game from Emulation to change titles after confirmation.

## DualSense Edge

Open **Settings → Controls → Profiles & shortcuts → DualSense Edge**. The left paddle holds fast-forward and the right paddle toggles it. You can swap them, turn either off, or assign another shortcut. The mappings apply to all games. L3 and R3 under **Advanced** also support hold and toggle.

Enable gamepad input under **Mapping**. Press each paddle and check its indicator before launching a game. If the indicator stays inactive, try a USB data cable. If a normal game action also fires, clear the matching assignment in the controller’s hardware profile. SORA does not change the controller firmware or profiles.

SORA reads the Edge’s full USB and Bluetooth input reports through macOS IOKit. Compact reports do not expose the two independent buttons. The report layout follows the [SDL DualSense driver](https://github.com/libsdl-org/SDL/blob/main/src/joystick/hidapi/SDL_hidapi_ps5.c).
