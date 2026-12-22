# Third-party notices

SORA builds on Azahar Fuji, Azahar and Citra. Copyright remains with the respective contributors. See LICENSE, LICENSE.txt, misc/licenses/gplv2.txt and the original source headers.

The native build links Apple frameworks and system libarchive. Its bundled MoltenVK and OpenSSL 4 libraries include Apache 2.0 license texts under Resources/Licenses. Apple SDK components remain subject to their own terms.

## Source dependencies

The following paths refer to the recursive source checkout. Some modules serve other targets or tests. See .gitmodules for origins, Git tree entries for pinned revisions and each module for additional notices.

- `externals/boost`  LICENSE_1_0.txt
- `externals/catch2`  LICENSE.txt
- `externals/cpp-jwt`  LICENSE
- `externals/cryptopp`  LICENSE
- `externals/cubeb`  LICENSE
- `externals/dds-ktx`  LICENSE
- `externals/discord-rpc`  LICENSE
- `externals/dllwalker`  LICENSE.txt
- `externals/dynarmic`  LICENSE.txt
- `externals/enet`  LICENSE
- `externals/faad2/faad2`  COPYING
- `externals/fmt`  LICENSE
- `externals/glslang`  LICENSE.txt, license-checker.cfg
- `externals/inih/inih`  LICENSE.txt
- `externals/libadrenotools`  LICENSE
- `externals/libressl`  COPYING
- `externals/libretro-common/libretro-common`  See module source headers and documentation
- `externals/libusb/libusb`  COPYING
- `externals/libyuv`  LICENSE
- `externals/lodepng/lodepng`  LICENSE
- `externals/microtar`  LICENSE
- `externals/nihstro`  license.txt
- `externals/oaknut`  LICENSE
- `externals/openal-soft`  COPYING, LICENSE-pffft
- `externals/sdl2/SDL`  LICENSE.txt
- `externals/sirit/sirit`  LICENSE.txt
- `externals/soundtouch`  COPYING.TXT
- `externals/spirv-headers`  LICENSE
- `externals/spirv-tools`  LICENSE
- `externals/teakra`  LICENSE
- `externals/vma`  LICENSE.txt
- `externals/vulkan-headers`  LICENSE.md
- `externals/xbyak`  COPYRIGHT
- `externals/xxHash`  LICENSE
- `externals/zstd`  COPYING, LICENSE

Metal filtering includes [Zenju xBRZ](docs/XBRZ.md) under GPLv3, [Sp00kyFox ScaleFX](docs/SCALEFX.md) under MIT and Fuji’s Anime4K path. Metal display passes adapt AMD FidelityFX CAS and mattdesl/glsl-fxaa. See the source headers and bundled Resources/Licenses files for credits and license terms.

Anime4K CNN x2 S uses the MIT-licensed weights and shader by bloc97 (2019–2021). The adapted source and notice are bundled as Anime4K-CNN.txt. Spline36 coefficients were checked against zimg (WTFPL v2). See [texture processing](docs/TEXTURES.md) and shader headers.
