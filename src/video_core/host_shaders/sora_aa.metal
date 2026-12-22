// Post-processing helpers for Metal. No kernels: append to a shader that already has
// #include <metal_stdlib> and `using namespace metal;`.
// `pixel` is 1 / texture size. `smp` should be a linear, clamp-to-edge, normalized sampler.

// ============================================================================================
// sora_cas: AMD FidelityFX CAS 1.20190610, sharpen-only (noScaling) path, non-packed float.
// Ported to MSL from:
//   https://github.com/GPUOpen-Effects/FidelityFX-CAS/blob/master/ffx-cas/ffx_cas.h
// Configuration: CAS_GO_SLOWER (exact reciprocal and square root), CAS_BETTER_DIAGONALS off,
// CAS_SLOW off (green weight drives all channels), identity CasInput.
// Port changes: texture fetches replace CasLoad; the local maximum is kept above zero to avoid
// 0 * infinity on black neighborhoods. CAS expects linear color in [0, 1].
//
// Copyright (c) 2017-2019 Advanced Micro Devices, Inc. All rights reserved.
// Permission is hereby granted, free of charge, to any person obtaining a copy of this software
// and associated documentation files (the "Software"), to deal in the Software without
// restriction, including without limitation the rights to use, copy, modify, merge, publish,
// distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the
// Software is furnished to do so, subject to the following conditions:
// The above copyright notice and this permission notice shall be included in all copies or
// substantial portions of the Software.
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING
// BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
// NONINFRINGEMENT.  IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM,
// DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
// ============================================================================================
// The presentation framebuffer stores display-encoded RGB.
float3 sora_linear(float3 x) {
    return select(x/12.92f, pow((x+.055f)/1.055f, float3(2.4f)), x>.04045f);
}
// CAS operates on the composed target. Read exact texels to keep the cross
// centered even at noninteger Retina scale ratios. The edge guard is SORA's.
float3 sora_cas(texture2d<float> tex, uint2 p, float sharpness, bool luma) {
    const float3 b = sora_linear(tex.read(p - uint2(0,1)).rgb);
    const float3 d = sora_linear(tex.read(p - uint2(1,0)).rgb);
    const float3 e = sora_linear(tex.read(p).rgb);
    const float3 f = sora_linear(tex.read(p + uint2(1,0)).rgb);
    const float3 h = sora_linear(tex.read(p + uint2(0,1)).rgb);

    const float3 mn = min(min(min(d, e), min(f, b)), h);
    const float3 mx = max(max(max(d, e), max(f, b)), h);

    const float3 rcp_mx = 1.0f / max(mx, float3(1.0f / 32768.0f));
    const float3 amp = sqrt(saturate(min(mn, 1.0f - mx) * rcp_mx));

    const float peak = -1.0f / mix(8.0f, 5.0f, saturate(sharpness));
    const float w = amp.g * peak;
    const float rcp_weight = 1.0f / (1.0f + 4.0f * w);
    float3 result = saturate((b * w + d * w + f * w + h * w + e) * rcp_weight);
    // Prevent new local extrema, including bright rims on dark hair. Use a
    // common RGB offset in luminance mode to keep chroma differences stable.
    const float3 y = float3(.2126f,.7152f,.0722f);
    const float range = dot(mx - mn, y);
    const float amount = smoothstep(0.f,.25f,sharpness) *
                         (1.f - .65f*smoothstep(.35f,.86f,range));
    float3 delta = (result - e) * amount;
    if (luma) {
        const float shift = clamp(dot(delta,y), max3(mn.r-e.r,mn.g-e.g,mn.b-e.b),
                                                min3(mx.r-e.r,mx.g-e.g,mx.b-e.b));
        delta = float3(shift);
    }
    result = clamp(e + delta, mn, mx);
    return select(12.92f*result, 1.055f*pow(result,float3(1.f/2.4f))-.055f, result>.0031308f);
}

// ============================================================================================
// FXAA port of https://github.com/mattdesl/glsl-fxaa/blob/master/fxaa.glsl
/*
The MIT License (MIT)
Copyright (c) 2014 Matt DesLauriers

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM,
DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE
OR OTHER DEALINGS IN THE SOFTWARE.


*/
/**
Basic FXAA implementation based on the code on geeks3d.com with the
modification that the texture2DLod stuff was removed since it's
unsupported by WebGL.

--

From:
https://github.com/mitsuhiko/webgl-meincraft

Copyright (c) 2011 by Armin Ronacher.

Some rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

    * Redistributions of source code must retain the above copyright
      notice, this list of conditions and the following disclaimer.

    * Redistributions in binary form must reproduce the above
      copyright notice, this list of conditions and the following
      disclaimer in the documentation and/or other materials provided
      with the distribution.

    * The names of the contributors may not be used to endorse or
      promote products derived from this software without specific
      prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
*/

float3 sora_fxaa(texture2d<float> tex, sampler smp, float2 uv, float2 px) {
    const float3 luma = float3(.299f,.587f,.114f);
    float nw = dot(tex.sample(smp,uv-px,level(0)).rgb,luma);
    float ne = dot(tex.sample(smp,uv+float2(px.x,-px.y),level(0)).rgb,luma);
    float sw = dot(tex.sample(smp,uv+float2(-px.x,px.y),level(0)).rgb,luma);
    float se = dot(tex.sample(smp,uv+px,level(0)).rgb,luma);
    float m = dot(tex.sample(smp,uv,level(0)).rgb,luma);
    float2 dir = float2(sw+se-nw-ne,nw+sw-ne-se);
    float reduce = max((nw+ne+sw+se)/32.f,1.f/128.f);
    dir = clamp(dir/(min(abs(dir.x),abs(dir.y))+reduce),-8.f,8.f)*px;
    float3 a = .5f*(tex.sample(smp,uv-dir/6.f,level(0)).rgb+tex.sample(smp,uv+dir/6.f,level(0)).rgb);
    float3 b = .5f*a+.25f*(tex.sample(smp,uv-dir*.5f,level(0)).rgb+tex.sample(smp,uv+dir*.5f,level(0)).rgb);
    float y = dot(b,luma);
    return (y<min(m,min(min(nw,ne),min(sw,se))) || y>max(m,max(max(nw,ne),max(sw,se)))) ? a : b;
}
