// SPDX-License-Identifier: GPL-3.0-or-later
// Source texture reconstruction. The vertex stage already handles signed blits.
// All coordinates refer to the current source mip view, before guest sampling.
static float4 sora_texel(texture2d<float> tex, int2 p) {
    int2 last = int2(tex.get_width(), tex.get_height()) - 1;
    return tex.read(uint2(clamp(p, int2(0), last)));
}

static float4 sora_associate(float4 c) {
    return float4(c.rgb * c.a, c.a);
}

static float4 sora_unassociate(float4 c, float3 hidden) {
    // Keep latent RGB for fully transparent texels (some TEVs ignore alpha).
    return float4(c.a > 0.00001f ? saturate(c.rgb / c.a) : hidden, saturate(c.a));
}

fragment float4 sora_nearest(FilterVertexOut in [[stage_in]], texture2d<float> tex [[texture(0)]]) {
    return sora_texel(tex, int2(in.tex_coord * float2(tex.get_width(), tex.get_height())));
}

// Spline36 kernel coefficients checked against zimg, WTFPL v2:
// https://github.com/sekrit-twc/zimg/blob/master/src/zimg/resize/filter.cpp
// Vector lanes compute the horizontal and vertical weights together.
static float2 sora_weight(float2 x, int radius) {
    x = abs(x);
    if (radius == 1) return 1.0f - x;
    if (radius == 2) { // Catmull-Rom
        float2 t = 2.0f - x;
        return select(1.0f + x*x*(1.5f*x - 2.5f), 0.5f*t*t*(1.0f - x), x >= 1.0f);
    }
    float2 u = x - 1.0f, v = x - 2.0f;
    float2 a = 209.0f + x * (-3.0f + x * (-453.0f + x * 247.0f));
    float2 b = u * (-156.0f + u * (270.0f - u * 114.0f));
    float2 c = v * (26.0f + v * (-45.0f + v * 19.0f));
    return select(select(a, b, x >= 1.0f), c, x >= 2.0f) / 209.0f;
}

template <int R, bool Glyph = false>
static float4 sora_reconstruct(texture2d<float> tex, float2 uv, float detail = 0.f) {
    float2 xy = uv * float2(tex.get_width(), tex.get_height()) - 0.5f;
    int2 base = int2(floor(xy));
    float2 f = fract(xy);
    float2 weights[2 * R];
    #pragma unroll
    for (int k = 0; k < 2 * R; ++k)
        weights[k] = sora_weight(f - float(k + 1 - R), R);

    float4 sum = 0.0f;
    float lo = 1.0f, hi = 0.0f;
    float3 hidden = 0.0f;
    #pragma unroll
    for (int j = 0; j < 2 * R; ++j) {
        float4 row = 0.0f;
        #pragma unroll
        for (int i = 0; i < 2 * R; ++i) {
            int2 d = int2(i, j) + (1 - R);
            float4 c = sora_texel(tex, base + d);
            row += weights[i].x * sora_associate(c);
            if (all(d >= 0) && all(d <= 1)) {
                lo = min(lo, c.a);
                hi = max(hi, c.a);
                if (all(d == int2(f + 0.5f))) hidden = c.rgb;
            }
        }
        sum += weights[j].y * row;
    }
    // Negative lobes must never create coverage outside the adjacent texels.
    float4 result = sora_unassociate(sum, hidden);
    result.a = clamp(result.a, lo, hi);
    if (Glyph) {
        // Treat alpha as glyph coverage. Steepen only high-contrast boundaries.
        // Leave the half-coverage contour, subtle strokes and flat interiors intact.
        float contrast = smoothstep(0.35f, 0.95f, hi - lo);
        float edge = smoothstep(0.14f, 0.86f, result.a);
        result.a = clamp(mix(result.a, edge, (0.55f + 0.40f*detail) * contrast), lo, hi);
    }
    return result;
}

fragment float4 sora_bilinear(FilterVertexOut in [[stage_in]], texture2d<float> tex [[texture(0)]]) {
    return sora_reconstruct<1>(tex, in.tex_coord);
}

fragment float4 sora_cubic(FilterVertexOut in [[stage_in]], texture2d<float> tex [[texture(0)]]) {
    return sora_reconstruct<2>(tex, in.tex_coord);
}

fragment float4 sora_spline36(FilterVertexOut in [[stage_in]], texture2d<float> tex [[texture(0)]]) {
    return sora_reconstruct<3>(tex, in.tex_coord);
}

fragment float4 sora_glyph(FilterVertexOut in [[stage_in]], texture2d<float> tex [[texture(0)]],
                           constant FilterUniforms& u [[buffer(0)]]) {
    return sora_reconstruct<2, true>(tex, in.tex_coord, u.scale);
}

// Local detail at the source mip resolution, before reconstruction. No UV
// resampling, no alpha changes and no color transport through a cutout.
fragment float4 sora_source_detail(FilterVertexOut in [[stage_in]],
                                   texture2d<float> tex [[texture(0)]],
                                   constant FilterUniforms& u [[buffer(0)]]) {
    int2 p = int2(in.tex_coord * float2(tex.get_width(),tex.get_height()));
    float4 c = sora_texel(tex,p);
    float4 a = sora_texel(tex,p-int2(0,1)), b = sora_texel(tex,p+int2(0,1));
    float4 d = sora_texel(tex,p-int2(1,0)), e = sora_texel(tex,p+int2(1,0));
    float coverage = min(c.a,min(min(a.a,b.a),min(d.a,e.a)));
    float3 lo = min(c.rgb,min(min(a.rgb,b.rgb),min(d.rgb,e.rgb)));
    float3 hi = max(c.rgb,max(max(a.rgb,b.rgb),max(d.rgb,e.rgb)));
    constexpr float3 weights = float3(.2126f,.7152f,.0722f);
    float span = dot(hi-lo,weights);
    float residual = dot(c.rgb-.25f*(a.rgb+b.rgb+d.rgb+e.rgb),weights);
    float gain = smoothstep(.5f,.98f,coverage) * smoothstep(.01f,.06f,span)
                 * (1.f-.8f*smoothstep(.32f,.85f,span));
    float correction = u.scale * gain * clamp(1.6f*residual,-.12f,.12f);
    return float4(clamp(c.rgb+correction,lo,hi),c.a);
}
