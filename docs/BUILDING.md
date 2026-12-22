# Building SORA

Use an arm64 shell, Xcode with the macOS SDK, Git, Python 3, CMake and Ninja. The local build used Homebrew OpenSSL 4. The package minimum follows the linked dylibs and is macOS 26 for this configuration.

```sh
git clone --recursive https://github.com/Kocunu/sora.git
cd sora
OPENSSL_ROOT_DIR="$(brew --prefix openssl@4)" bash tools/sora/build.sh
```

The script verifies the local signature, architecture, identifier and direct dependency paths of build/bundle/SORA.app. It disables the built-in key blob and checks the signed bundle for local paths and private file types. Use a fresh build directory for distribution, for example by setting `SORA_BUILD_DIR=build-release`.

After building, use an authorized local title for a muted, offscreen state check in temporary storage.

```sh
SORA_RENDERER=metal SORA_STATE_TEST=restart python3 tools/sora/smoke.py /path/to/title.3ds
```

SORA_CAPTURE=1 writes a local viewport image to build/captures. Keep captures local.

For a short unlimited comparison, run the following command separately for metal and vulkan. A temporary state is created at 1× and restored in isolated processes at 1×, 3× and 6×. The optional key sequence is delivered only to the guest. A and B select game buttons, S presses Start, U/D/L use the D-pad and a dot waits briefly. Timing varies, so inspect the local captures to check the scene. The script reports process CPU. System GPU samples require separate observation.

```sh
SORA_BENCH_MATRIX=1 SORA_CAPTURE=1 SORA_RENDERER=metal SORA_BENCH_KEYS=AAAA python3 tools/sora/smoke.py /path/to/title.3ds
```
