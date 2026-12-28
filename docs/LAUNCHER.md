# Single-game launcher protocol 1

This interface is available in source builds with the integer `SORALaunchProtocol`
set to 1 in Info.plist. Check that key before sending commands. Starting earlier
versions with unknown arguments can open a normal library window. Starting the
new app without these switches still opens the library.

Run the bundle executable directly with an argument array. Substitute your
own application and cartridge paths. Use a trusted local cartridge you own.

```sh
exe="/Applications/SORA.app/Contents/MacOS/SORA"
"$exe" --sora-info
"$exe" --sora-rom "/absolute/path/game.3ds"
"$exe" --sora-rom "/absolute/path/game.3ds" --fresh-shaders
"$exe" --sora-rom "/absolute/path/game.cci" --sora-root "/absolute/path/dedicated-data"
```

The first command prints a JSON object and exits before starting SwiftUI,
opening a game or creating profile folders. The object contains protocol, build,
version, supported extensions, capabilities, preference domain, local data root,
relative directories and a few numeric global overrides. Missing overrides use
application defaults. A game can override global values. Treat the response as
private device information.

## Lifetime and ownership

Close any previously installed SORA build first. Each cooperating instance
acquires an exclusive nonblocking lock on `.sora-session.lock` in its data root.
Older builds and other writers can ignore it. Keep applications using the
same preferences domain closed even with separate data directories.

A single-game session accepts one existing, readable, nonempty .3ds or .cci
file. Supply its absolute path. Preflight cannot validate every cartridge.
The normal profile must already exist. Run SORA once interactively to set it
up. The library scan and initial folder import do not run in single-game mode.

Read stdout as a stream. The newline-delimited token `SORA_STARTED` means the
core accepted the launch. Shader compilation and loading can still be active.
Do not infer success from process creation alone. Treat an exit without the
token as an unconfirmed start. Stop with the usual stop command or request
graceful termination through NSRunningApplication. SORA shuts down its core
and exits when the game stops. Wait for actual process termination before
inspecting saves. Startup failures include 64 for arguments, 66 for input,
73 for directory creation and 75 for an unavailable session lock.

## Data

Default launches share SORA's existing device preferences, game configuration,
SD card, saves, states, shaders and replacements. Before changing builds,
make verified backups. SORA's state compatibility checks still apply. Do not
reuse a state slot across revisions without checking it first.

The optional `--sora-root` redirects emulator data to an existing trusted,
writable local directory. Provision an empty regular file named `.sora-profile`
in that directory to opt in. Avoid symlinks, overlapping roots, aliases and
cloud folders. This is data separation, not a sandbox. Settings, input,
window geometry and library history still use device-local application defaults.
Names, pins and notes for state slots are keyed by the alternate data root.

The optional final argument `--fresh-shaders` directs new shader writes to a
unique temporary directory before initializing the renderer. It leaves the
existing cache intact. Use it to compare a slow first launch. Repeated launches
with the regular cache can be faster. The OS may reclaim temporary files.

## Verification

Run this preflight in a writable checkout after building. It uses a temporary
home and no real game.

```sh
python3 tools/sora/check_launcher.py build/bundle/SORA.app/Contents/MacOS/SORA
```

For manual tests use a separate QA bundle identifier, an isolated home,
and a verified copy of the complete data tree. Confirm the reported root and
domain before opening a game. Validate both a normal library start and a
single-game launch, test the busy lock, inspect the start token, quit cleanly
and compare the original saves and preferences.
