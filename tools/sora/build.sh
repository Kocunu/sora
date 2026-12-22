#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $(uname -m) == arm64 ]] || { echo "Use a native Apple Silicon shell"; exit 1; }
if [[ -n ${OPENSSL_ROOT_DIR:-} ]]; then
    set -- "-DOPENSSL_ROOT_DIR=$OPENSSL_ROOT_DIR" -DUSE_SYSTEM_OPENSSL=ON "$@"
fi
build_dir="${SORA_BUILD_DIR:-build}"
# Map compiler-generated source paths (including assertions) before signing.
root="$(pwd -P)"
prefix="-ffile-prefix-map=$root=."
cmake -S . -B "$build_dir" -G Ninja \
  "-DCMAKE_C_FLAGS:STRING=\"$prefix\"" "-DCMAKE_CXX_FLAGS:STRING=\"$prefix\"" \
  "-DCMAKE_OBJC_FLAGS:STRING=\"$prefix\"" "-DCMAKE_OBJCXX_FLAGS:STRING=\"$prefix\"" \
  "-DCMAKE_Swift_FLAGS:STRING=-file-prefix-map \"$root=.\"" -DCMAKE_BUILD_TYPE=Release -DENABLE_QT=OFF \
  -DENABLE_TESTS=OFF -DENABLE_MACOS_NATIVE_UI=ON -DENABLE_METAL=ON \
  -DENABLE_VULKAN=ON -DENABLE_SOFTWARE_RENDERER=ON -DENABLE_LTO=OFF -DENABLE_BUILTIN_KEYBLOB=OFF "$@"
cmake --build "$build_dir" --parallel "${SORA_JOBS:-12}" --target azahar_fuji_native
app="$build_dir/bundle/SORA.app"
codesign --verify --strict --deep "$app"
lipo -verify_arch arm64 "$app/Contents/MacOS/SORA"
[[ $(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist") == com.kocunu.sora ]]
if otool -L "$app/Contents/MacOS/SORA" | grep -Eq '/(opt/homebrew|usr/local)/'; then
    echo "Unbundled dependency"; exit 1
fi
python3 tools/sora/check_bundle.py "$app"
