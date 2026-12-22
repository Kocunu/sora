# ScaleFX 3× for Metal

SORA adapts Sp00kyFox’s ScaleFX (2017-03-01) from the [libretro Slang shader collection](https://github.com/libretro/slang-shaders/tree/3f4b8a3570d77de3f954effe053f62e855350885/edge-smoothing/scalefx). The reference consists of `scalefx.slangp` and `shaders/scalefx-pass0.slang` through `scalefx-pass4.slang`. Each source carries the MIT license reproduced below and in [the Metal port](../src/video_core/host_shaders/sora_scalefx.metal).

## Integration

Compile alongside `metal_filter.metal` using its full-screen vertex stage. Each fragment function takes normalized coordinates over the entire input texture. Each pass reads the previous pass at texture index 0, with the original image as the initial source. The original also replaces the reference preset’s stock copy.

| Fragment | Additional input at index 1 | Target | Output |
| --- | --- | --- | --- |
| `sora_scalefx_pass0` | — | 1× RGBA16Float | Color distances |
| `sora_scalefx_pass1` | — | 1× RGBA16Float | Corner strength |
| `sora_scalefx_pass2` | Pass 0 | 1× RGBA8Unorm | Edge flags |
| `sora_scalefx_pass3` | — | 1× RGBA8Unorm | Neighbor indices |
| `sora_scalefx_pass4` | Original | 3× color | Selected RGBA texels |

The port uses the preset defaults of 0.5 for the threshold, with anti-alias filtering and corner filtering enabled. Integer texel coordinates clamp at image edges. No sampler is required. The decision passes compare RGB and the final pass copies the selected pixel’s alpha. The two packed targets require linear UNORM channels and disabled blending. The floating-point intermediates can round close edge comparisons differently from a full-precision reference.

## MIT license

Copyright (c) 2016 Sp00kyFox - ScaleFX@web.de

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
