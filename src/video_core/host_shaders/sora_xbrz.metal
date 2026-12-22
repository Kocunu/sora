// SPDX-License-Identifier: GPL-3.0-only
// Integer scaling adapted from Zenju's xBRZ, Copyright (C) Zenju (zenju AT gmx DOT de).
// Metal implementation for SORA. See docs/XBRZ.md for provenance and differences.
// Compiled after metal_blit.metal to reuse FilterVertexOut.

// Row-major coverage masks for one southeast corner, expressed in 600ths.
// Channels: round corner, diagonal, shallow (transpose for steep), combined.
constant uint sora_xbrz_offsets[] = {0, 4, 13, 29, 54};
constant ushort4 sora_xbrz_masks[] = {
    // 2x
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0, 150),
    ushort4(  0,   0, 150, 150),    ushort4(126, 300, 450, 500),
    // 3x
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0, 150),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0,   0),    ushort4(  0,  75, 150, 450),
    ushort4(  0,   0, 150, 150),    ushort4(  0,  75, 450, 450),
    ushort4(270, 525, 600, 600),
    // 4x
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0, 150),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0, 450),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0, 150, 200),    ushort4( 54, 300, 450, 600),
    ushort4(  0,   0, 150, 150),    ushort4(  0,   0, 450, 450),
    ushort4( 54, 300, 600, 600),    ushort4(408, 600, 600, 600),
    // 5x
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0, 150),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0, 450),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0, 150),
    ushort4(  0,  75, 150, 600),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0, 150, 150),
    ushort4(  0,  75, 450, 400),    ushort4(138, 525, 600, 600),
    ushort4(  0,   0, 150, 150),    ushort4(  0,   0, 450, 450),
    ushort4(  0,  75, 600, 600),    ushort4(138, 525, 600, 600),
    ushort4(516, 600, 600, 600),
    // 6x
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0, 150),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0, 450),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0, 150),    ushort4(  0,   0,   0, 600),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0, 150, 450),    ushort4( 36, 300, 450, 600),
    ushort4(  0,   0,   0,   0),    ushort4(  0,   0,   0,   0),
    ushort4(  0,   0, 150, 150),    ushort4(  0,   0, 450, 450),
    ushort4(  0, 300, 600, 600),    ushort4(252, 600, 600, 600),
    ushort4(  0,   0, 150, 150),    ushort4(  0,   0, 450, 450),
    ushort4(  0,   0, 600, 600),    ushort4( 36, 300, 600, 600),
    ushort4(252, 600, 600, 600),    ushort4(582, 600, 600, 600),
};

static float sora_xbrz_dist(float4 a, float4 b) {
    const float3 rgb = a.rgb - b.rgb;
    const float y = dot(rgb, float3(0.2627f, 0.6780f, 0.0593f));
    const float cb = (rgb.b - y) * (0.5f / (1.0f - 0.0593f));
    const float cr = (rgb.r - y) * (0.5f / (1.0f - 0.2627f));
    return min(a.a, b.a) * length(float3(y, cb, cr)) + abs(a.a - b.a);
}

static bool sora_xbrz_equal(float4 a, float4 b) {
    return sora_xbrz_dist(a, b) < 30.0f / 255.0f;
}

static float4 sora_xbrz_read(texture2d<float> tex, int2 pos, int2 last) {
    return tex.read(uint2(clamp(pos, int2(0), last)), 0);
}

fragment float4 sora_xbrz_fs(FilterVertexOut in [[stage_in]], texture2d<float> src [[texture(0)]],
                             sampler samp [[sampler(0)]], constant FilterUniforms& uniforms [[buffer(0)]]) {
    const int2 size = int2(src.get_width(), src.get_height());
    const int2 last = size - 1;
    const float2 xy = in.tex_coord * float2(size);
    const int2 p = clamp(int2(floor(xy)), int2(0), last);
    const float4 e = src.read(uint2(p), 0);
    const uint n = uint(uniforms.scale);
    if (n < 2 || n > 6) {
        return e;
    }

    // Right, up, left, down in texture coordinates. Corner order matches
    // the reference's four rotations: SE, NE, NW, SW.
    constexpr int2 axis[4] = {int2(1, 0), int2(0, -1), int2(-1, 0), int2(0, 1)};
    float4 side[4], corner[4], farSide[4];
    bool flat = true;
    #pragma unroll
    for (uint k = 0; k < 4; ++k) {
        side[k] = sora_xbrz_read(src, p + axis[k], last);
        flat = flat && all(side[k] == e);
    }
    if (flat) {
        return e;
    }
    #pragma unroll
    for (uint k = 0; k < 4; ++k) {
        corner[k] = sora_xbrz_read(src, p + axis[k] + axis[(k + 3) & 3], last);
        farSide[k] = sora_xbrz_read(src, p + 2 * axis[k], last);
    }

    // Local kernel in each rotation: A B C / D E F / G H I.
    uint blend[4];
    #pragma unroll
    for (uint k = 0; k < 4; ++k) {
        const uint up = (k + 1) & 3, left = (k + 2) & 3, down = (k + 3) & 3;
        const float4 f = side[k], h = side[down], i = corner[k];
        blend[k] = 0;
        if (all(e == f) || all(e == h)) {
            continue;
        }
        const float4 rightI = sora_xbrz_read(src, p + 2 * axis[k] + axis[down], last);
        const float4 belowI = sora_xbrz_read(src, p + axis[k] + 2 * axis[down], last);
        const float across = sora_xbrz_dist(corner[down], e) + sora_xbrz_dist(e, corner[up])
                           + sora_xbrz_dist(farSide[down], i) + sora_xbrz_dist(i, farSide[k])
                           + 4.0f * sora_xbrz_dist(h, f);
        const float along = sora_xbrz_dist(side[left], h) + sora_xbrz_dist(h, belowI)
                          + sora_xbrz_dist(side[up], f) + sora_xbrz_dist(f, rightI)
                          + 4.0f * sora_xbrz_dist(e, i);
        if (across < along) {
            blend[k] = 3.6f * across < along ? 2 : 1;
        }
    }

    float4 result = e;
    const uint base = sora_xbrz_offsets[n - 2];
    uint2 q = min(uint2(fract(xy) * float(n)), uint2(n - 1));
    #pragma unroll
    for (uint k = 0; k < 4; ++k) {
        const uint2 cell = q;
        q = uint2(n - 1 - q.y, q.x);
        if (!blend[k]) {
            continue;
        }
        const uint up = (k + 1) & 3, left = (k + 2) & 3, down = (k + 3) & 3;
        const float4 b = side[up], c = corner[up], d = side[left], f = side[k];
        const float4 g = corner[down], h = side[down], i = corner[k];
        const bool line = blend[k] == 2 ||
            !((blend[up] && !sora_xbrz_equal(e, g)) ||
              (blend[down] && !sora_xbrz_equal(e, c)) ||
              (!sora_xbrz_equal(e, i) && sora_xbrz_equal(g, h) && sora_xbrz_equal(h, i) &&
               sora_xbrz_equal(i, f) && sora_xbrz_equal(f, c)));
        const ushort4 mask = sora_xbrz_masks[base + cell.y * n + cell.x];
        ushort weight = mask.x;
        if (line) {
            const float fg = sora_xbrz_dist(f, g), hc = sora_xbrz_dist(h, c);
            const bool shallow = 2.2f * fg <= hc && any(e != g) && any(d != g);
            const bool steep = 2.2f * hc <= fg && any(e != c) && any(b != c);
            weight = shallow ? (steep ? mask.w : mask.z)
                             : (steep ? sora_xbrz_masks[base + cell.x * n + cell.y].z : mask.y);
        }
        if (weight) {
            const float4 color = sora_xbrz_dist(e, f) <= sora_xbrz_dist(e, h) ? f : h;
            const float t = float(weight) / 600.0f;
            const float a = result.a * (1.0f - t), bAlpha = color.a * t;
            result = (a + bAlpha > 0.0f)
                ? float4((a * result.rgb + bAlpha * color.rgb) / (a + bAlpha), a + bAlpha)
                : float4(0.0f);
        }
    }
    return result;
}
