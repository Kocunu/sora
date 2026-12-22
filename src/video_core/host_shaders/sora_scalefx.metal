// SPDX-License-Identifier: MIT
// ScaleFX 3x, native Metal adaptation of Sp00kyFox's five passes.
// Source revision, binding contract and porting notes in docs/SCALEFX.md.
/*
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
*/

// Compiled together with metal_blit.metal, which defines FilterVertexOut.
inline float4 sfx_texel(texture2d<float> tex, int2 pos) {
    const int2 last = int2(tex.get_width(), tex.get_height()) - 1;
    return tex.read(uint2(clamp(pos, int2(0), last)));
}

inline float sfx_distance(float3 a, float3 b) {
    const float r = 0.5f * (a.r + b.r);
    const float3 d = a - b;
    return sqrt(dot(float3(2.0f + r, 4.0f, 3.0f - r) * d, d)) / 3.0f;
}

fragment float4 sora_scalefx_pass0(FilterVertexOut in [[stage_in]],
                                   texture2d<float> src [[texture(0)]]) {
    const int2 p = int2(in.tex_coord * float2(src.get_width(), src.get_height()));
    const float3 center = sfx_texel(src, p).rgb;
    return float4(sfx_distance(center, sfx_texel(src, p + int2(-1, -1)).rgb),
                  sfx_distance(center, sfx_texel(src, p + int2( 0, -1)).rgb),
                  sfx_distance(center, sfx_texel(src, p + int2( 1, -1)).rgb),
                  sfx_distance(center, sfx_texel(src, p + int2( 1,  0)).rgb));
}

// Default threshold 0.5, filter AA enabled.
inline float sfx_strength(float d, float2 a, float2 b) {
    const float delta = a.x - a.y;
    const float2 score = min(a, b) + a;
    const float penalty = score.x > score.y ? delta : -delta;
    return max(1.0f - 2.0f * d, 0.0f) * saturate(1.0f - d + penalty) * (a.x * a.y);
}

fragment float4 sora_scalefx_pass1(FilterVertexOut in [[stage_in]],
                                   texture2d<float> metric [[texture(0)]]) {
    const int2 p = int2(in.tex_coord * float2(metric.get_width(), metric.get_height()));
    const float4 A = sfx_texel(metric, p + int2(-1, -1));
    const float4 B = sfx_texel(metric, p + int2( 0, -1));
    const float4 D = sfx_texel(metric, p + int2(-1,  0));
    const float4 E = sfx_texel(metric, p + int2( 0,  0));
    const float4 F = sfx_texel(metric, p + int2( 1,  0));
    const float4 G = sfx_texel(metric, p + int2(-1,  1));
    const float4 H = sfx_texel(metric, p + int2( 0,  1));
    const float4 I = sfx_texel(metric, p + int2( 1,  1));

    return float4(sfx_strength(D.z, float2(D.w, E.y), float2(A.w, D.y)),
                  sfx_strength(F.x, float2(E.w, E.y), float2(B.w, F.y)),
                  sfx_strength(H.z, float2(E.w, H.y), float2(H.w, I.y)),
                  sfx_strength(H.x, float2(D.w, H.y), float2(G.w, G.y)));
}

// Vote at a four-way junction, keeping strict comparisons for ties.
inline bool4 sfx_vote(float3 x, float3 y, float3 z, float3 w) {
    const float4 d = 2.0f * float4(x.y, y.y, z.y, w.y)
                    - (float4(x.x, y.x, z.x, w.x) + float4(x.z, y.z, z.z, w.z));
    const bool4 alone = (d.yzwx <= 0.0f) & (d.wxyz <= 0.0f);
    return (d > 0.0f) & (alone | (d + d.zwxy > d.yzwx + d.wxyz));
}

// Rotate the four junctions so the candidate is always the x component.
inline bool sfx_inject(bool4 vote, float4 strength) {
    return vote.x || (!vote.y && !vote.w && strength.x > 0.0f &&
                     (vote.z || strength.x + strength.z > strength.y + strength.w));
}

inline bool sfx_clear(float2 corner, float2 a, float2 b) {
    return corner.x >= max(min(a.x, a.y), min(b.x, b.y)) &&
           corner.y >= max(min(a.x, b.y), min(b.x, a.y));
}

fragment float4 sora_scalefx_pass2(FilterVertexOut in [[stage_in]],
                                   texture2d<float> strength [[texture(0)]],
                                   texture2d<float> metric [[texture(1)]]) {
    const int2 p = int2(in.tex_coord * float2(metric.get_width(), metric.get_height()));
    const float4 A = sfx_texel(metric, p + int2(-1, -1));
    const float4 B = sfx_texel(metric, p + int2( 0, -1));
    const float4 D = sfx_texel(metric, p + int2(-1,  0));
    const float4 E = sfx_texel(metric, p + int2( 0,  0));
    const float4 F = sfx_texel(metric, p + int2( 1,  0));
    const float4 G = sfx_texel(metric, p + int2(-1,  1));
    const float4 H = sfx_texel(metric, p + int2( 0,  1));
    const float4 I = sfx_texel(metric, p + int2( 1,  1));
    const float4 As = sfx_texel(strength, p + int2(-1, -1));
    const float4 Bs = sfx_texel(strength, p + int2( 0, -1));
    const float4 Cs = sfx_texel(strength, p + int2( 1, -1));
    const float4 Ds = sfx_texel(strength, p + int2(-1,  0));
    const float4 Es = sfx_texel(strength, p + int2( 0,  0));
    const float4 Fs = sfx_texel(strength, p + int2( 1,  0));
    const float4 Gs = sfx_texel(strength, p + int2(-1,  1));
    const float4 Hs = sfx_texel(strength, p + int2( 0,  1));
    const float4 Is = sfx_texel(strength, p + int2( 1,  1));

    const bool4 jx = sfx_vote(As.yzw, Bs.zwx, Es.wxy, Ds.xyz);
    const bool4 jy = sfx_vote(Bs.yzw, Cs.zwx, Fs.wxy, Es.xyz);
    const bool4 jz = sfx_vote(Es.yzw, Fs.zwx, Is.wxy, Hs.xyz);
    const bool4 jw = sfx_vote(Ds.yzw, Es.zwx, Hs.wxy, Gs.xyz);
    bool4 corners = bool4(sfx_inject(jx.zwxy, float4(Es.x, Ds.y, As.z, Bs.w)),
                          sfx_inject(jy.wxyz, float4(Es.y, Bs.z, Cs.w, Fs.x)),
                          sfx_inject(jz.xyzw, float4(Es.z, Fs.w, Is.x, Hs.y)),
                          sfx_inject(jw.yzwx, float4(Es.w, Hs.x, Gs.y, Ds.z)));
    corners = corners & (bool4(jx.z, jy.w, jz.x, jw.y) | !(corners.wxyz & corners.yzwx));
    const bool4 clearEdge = bool4(
        sfx_clear(float2(D.z, E.x), float2(D.w, E.y), float2(A.w, D.y)),
        sfx_clear(float2(F.x, E.z), float2(E.w, E.y), float2(B.w, F.y)),
        sfx_clear(float2(H.z, I.x), float2(E.w, H.y), float2(H.w, I.y)),
        sfx_clear(float2(H.x, G.z), float2(D.w, H.y), float2(G.w, G.y)));
    const float4 h = min(float4(D.w, E.w, E.w, D.w), float4(A.w, B.w, H.w, G.w));
    const float4 v = min(float4(E.y, E.y, H.y, H.y), float4(D.y, F.y, I.y, G.y));
    const bool4 orientation = h + float4(D.w, E.w, E.w, D.w) > v + float4(E.y, E.y, H.y, H.y);
    const uint4 bits = uint4(corners) | (uint4((h < v) & clearEdge) << 1u)
                     | (uint4((h > v) & clearEdge) << 2u) | (uint4(orientation) << 3u);
    return float4(bits) / 15.0f;
}

// Each channel describes a corner, clockwise from the top left.
inline uint4 sfx_edges(texture2d<float> tex, int2 p) {
    return uint4(round(sfx_texel(tex, p) * 15.0f));
}

fragment float4 sora_scalefx_pass3(FilterVertexOut in [[stage_in]],
                                   texture2d<float> edges [[texture(0)]]) {
    const int2 p = int2(in.tex_coord * float2(edges.get_width(), edges.get_height()));
    const uint4 E = sfx_edges(edges, p + int2( 0,  0));
    const bool4 Ec = (E & 1u) != 0u;
    const bool4 Eh = (E & 2u) != 0u;
    const bool4 Ev = (E & 4u) != 0u;
    const bool4 Eo = (E & 8u) != 0u;
    const uint4 D = sfx_edges(edges, p + int2(-1,  0));
    const bool4 Dc = (D & 1u) != 0u;
    const bool4 Dh = (D & 2u) != 0u;
    const bool4 Do = (D & 8u) != 0u;
    const uint4 D0 = sfx_edges(edges, p + int2(-2,  0));
    const bool4 D0c = (D0 & 1u) != 0u;
    const bool4 D0h = (D0 & 2u) != 0u;
    const uint4 D1 = sfx_edges(edges, p + int2(-3,  0));
    const bool4 D1h = (D1 & 2u) != 0u;
    const uint4 F = sfx_edges(edges, p + int2( 1,  0));
    const bool4 Fc = (F & 1u) != 0u;
    const bool4 Fh = (F & 2u) != 0u;
    const bool4 Fo = (F & 8u) != 0u;
    const uint4 F0 = sfx_edges(edges, p + int2( 2,  0));
    const bool4 F0c = (F0 & 1u) != 0u;
    const bool4 F0h = (F0 & 2u) != 0u;
    const uint4 F1 = sfx_edges(edges, p + int2( 3,  0));
    const bool4 F1h = (F1 & 2u) != 0u;
    const uint4 B = sfx_edges(edges, p + int2( 0, -1));
    const bool4 Bc = (B & 1u) != 0u;
    const bool4 Bv = (B & 4u) != 0u;
    const bool4 Bo = (B & 8u) != 0u;
    const uint4 B0 = sfx_edges(edges, p + int2( 0, -2));
    const bool4 B0c = (B0 & 1u) != 0u;
    const bool4 B0v = (B0 & 4u) != 0u;
    const uint4 B1 = sfx_edges(edges, p + int2( 0, -3));
    const bool4 B1v = (B1 & 4u) != 0u;
    const uint4 H = sfx_edges(edges, p + int2( 0,  1));
    const bool4 Hc = (H & 1u) != 0u;
    const bool4 Hv = (H & 4u) != 0u;
    const bool4 Ho = (H & 8u) != 0u;
    const uint4 H0 = sfx_edges(edges, p + int2( 0,  2));
    const bool4 H0c = (H0 & 1u) != 0u;
    const bool4 H0v = (H0 & 4u) != 0u;
    const uint4 H1 = sfx_edges(edges, p + int2( 0,  3));
    const bool4 H1v = (H1 & 4u) != 0u;

    // Default corner filtering is enabled.
    const bool lvl1x = Ec.x, lvl1y = Ec.y, lvl1z = Ec.z, lvl1w = Ec.w;

    // lvl2 mid (left, right / up, down)
    const bool2 lvl2x = bool2((Ec.x && Eh.y) && Dc.z, (Ec.y && Eh.x) && Fc.w);
    const bool2 lvl2y = bool2((Ec.y && Ev.z) && Bc.w, (Ec.z && Ev.y) && Hc.x);
    const bool2 lvl2z = bool2((Ec.w && Eh.z) && Dc.y, (Ec.z && Eh.w) && Fc.x);
    const bool2 lvl2w = bool2((Ec.x && Ev.w) && Bc.z, (Ec.w && Ev.x) && Hc.y);

    // lvl3 corners (hori, vert)
    const bool2 lvl3x = bool2(lvl2x.y && (Dh.y && Dh.x) && Fh.z, lvl2w.y && (Bv.w && Bv.x) && Hv.z);
    const bool2 lvl3y = bool2(lvl2x.x && (Fh.x && Fh.y) && Dh.w, lvl2y.y && (Bv.z && Bv.y) && Hv.w);
    const bool2 lvl3z = bool2(lvl2z.x && (Fh.w && Fh.z) && Dh.x, lvl2y.x && (Hv.y && Hv.z) && Bv.x);
    const bool2 lvl3w = bool2(lvl2z.y && (Dh.z && Dh.w) && Fh.y, lvl2w.x && (Hv.x && Hv.w) && Bv.y);

    // lvl4 corners (hori, vert)
    const bool2 lvl4x = bool2((Dc.x && Dh.y && Eh.x && Eh.y && Fh.x && Fh.y) && (D0c.z && D0h.w), (Bc.x && Bv.w && Ev.x && Ev.w && Hv.x && Hv.w) && (B0c.z && B0v.y));
    const bool2 lvl4y = bool2((Fc.y && Fh.x && Eh.y && Eh.x && Dh.y && Dh.x) && (F0c.w && F0h.z), (Bc.y && Bv.z && Ev.y && Ev.z && Hv.y && Hv.z) && (B0c.w && B0v.x));
    const bool2 lvl4z = bool2((Fc.z && Fh.w && Eh.z && Eh.w && Dh.z && Dh.w) && (F0c.x && F0h.y), (Hc.z && Hv.y && Ev.z && Ev.y && Bv.z && Bv.y) && (H0c.x && H0v.w));
    const bool2 lvl4w = bool2((Dc.w && Dh.z && Eh.w && Eh.z && Fh.w && Fh.z) && (D0c.y && D0h.x), (Hc.w && Hv.x && Ev.w && Ev.x && Bv.w && Bv.x) && (H0c.y && H0v.z));

    // lvl5 mid (left, right / up, down)
    const bool2 lvl5x = bool2(lvl4x.x && (F0h.x && F0h.y) && (D1h.z && D1h.w), lvl4y.x && (D0h.y && D0h.x) && (F1h.w && F1h.z));
    const bool2 lvl5y = bool2(lvl4y.y && (H0v.y && H0v.z) && (B1v.w && B1v.x), lvl4z.y && (B0v.z && B0v.y) && (H1v.x && H1v.w));
    const bool2 lvl5z = bool2(lvl4w.x && (F0h.w && F0h.z) && (D1h.y && D1h.x), lvl4z.x && (D0h.z && D0h.w) && (F1h.x && F1h.y));
    const bool2 lvl5w = bool2(lvl4x.y && (H0v.x && H0v.w) && (B1v.z && B1v.y), lvl4w.y && (B0v.w && B0v.x) && (H1v.y && H1v.z));

    // lvl6 corners (hori, vert)
    const bool2 lvl6x = bool2(lvl5x.y && (D1h.y && D1h.x), lvl5w.y && (B1v.w && B1v.x));
    const bool2 lvl6y = bool2(lvl5x.x && (F1h.x && F1h.y), lvl5y.y && (B1v.z && B1v.y));
    const bool2 lvl6z = bool2(lvl5z.x && (F1h.w && F1h.z), lvl5y.x && (H1v.y && H1v.z));
    const bool2 lvl6w = bool2(lvl5z.y && (D1h.z && D1h.w), lvl5w.x && (H1v.x && H1v.w));

    // subpixels - 0 = E, 1 = D, 2 = D0, 3 = F, 4 = F0, 5 = B, 6 = B0, 7 = H, 8 = H0

    float4 crn;
    crn.x = ((lvl1x && Eo.x) || (lvl3x.x && Eo.y) || (lvl4x.x && Do.x) || (lvl6x.x && Fo.y))
            ? 5 : (lvl1x || (lvl3x.y && !Eo.w) || (lvl4x.y && !Bo.x) || (lvl6x.y && !Ho.w))
            ? 1 : lvl3x.x ? 3 : lvl3x.y ? 7
            : lvl4x.x ? 2
            : lvl4x.y ? 6 : lvl6x.x ? 4 : lvl6x.y ? 8 : 0;
    crn.y = ((lvl1y && Eo.y) || (lvl3y.x && Eo.x) || (lvl4y.x && Fo.y) || (lvl6y.x && Do.x))
            ? 5 : (lvl1y || (lvl3y.y && !Eo.z) || (lvl4y.y && !Bo.y) || (lvl6y.y && !Ho.z))
            ? 3 : lvl3y.x ? 1 : lvl3y.y ? 7
            : lvl4y.x ? 4
            : lvl4y.y ? 6 : lvl6y.x ? 2 : lvl6y.y ? 8 : 0;
    crn.z = ((lvl1z && Eo.z) || (lvl3z.x && Eo.w) || (lvl4z.x && Fo.z) || (lvl6z.x && Do.w))
            ? 7 : (lvl1z || (lvl3z.y && !Eo.y) || (lvl4z.y && !Ho.z) || (lvl6z.y && !Bo.y))
            ? 3 : lvl3z.x ? 1 : lvl3z.y ? 5
            : lvl4z.x ? 4
            : lvl4z.y ? 8 : lvl6z.x ? 2 : lvl6z.y ? 6 : 0;
    crn.w = ((lvl1w && Eo.w) || (lvl3w.x && Eo.z) || (lvl4w.x && Do.w) || (lvl6w.x && Fo.z))
            ? 7 : (lvl1w || (lvl3w.y && !Eo.x) || (lvl4w.y && !Ho.w) || (lvl6w.y && !Bo.x))
            ? 1 : lvl3w.x ? 3 : lvl3w.y ? 5
            : lvl4w.x ? 2
            : lvl4w.y ? 8 : lvl6w.x ? 4 : lvl6w.y ? 6 : 0;

    float4 mid;
    mid.x = ((lvl2x.x &&  Eo.x) || (lvl2x.y &&  Eo.y) || (lvl5x.x &&  Do.x) || (lvl5x.y &&  Fo.y))
            ? 5 : lvl2x.x ? 1 : lvl2x.y ? 3 : lvl5x.x ? 2 : lvl5x.y ? 4 : (Ec.x && Dc.z && (Ec.y && Fc.w))
            ? ( Eo.x ?  Eo.y ? 5 : 3 : 1) : 0;
    mid.y = ((lvl2y.x && !Eo.y) || (lvl2y.y && !Eo.z) || (lvl5y.x && !Bo.y) || (lvl5y.y && !Ho.z))
            ? 3 : lvl2y.x ? 5 : lvl2y.y ? 7 : lvl5y.x ? 6 : lvl5y.y ? 8 : (Ec.y && Bc.w && (Ec.z && Hc.x))
            ? (!Eo.y ? !Eo.z ? 3 : 7 : 5) : 0;
    mid.z = ((lvl2z.x &&  Eo.w) || (lvl2z.y &&  Eo.z) || (lvl5z.x &&  Do.w) || (lvl5z.y &&  Fo.z))
            ? 7 : lvl2z.x ? 1 : lvl2z.y ? 3 : lvl5z.x ? 2 : lvl5z.y ? 4 : (Ec.z && Fc.x && (Ec.w && Dc.y))
            ? ( Eo.z ?  Eo.w ? 7 : 1 : 3) : 0;
    mid.w = ((lvl2w.x && !Eo.x) || (lvl2w.y && !Eo.w) || (lvl5w.x && !Bo.x) || (lvl5w.y && !Ho.w))
            ? 1 : lvl2w.x ? 5 : lvl2w.y ? 7 : lvl5w.x ? 6 : lvl5w.y ? 8 : (Ec.w && Hc.y && (Ec.x && Bc.z))
            ? (!Eo.w ? !Eo.x ? 1 : 5 : 7) : 0;
    return (crn + 9.0f * mid) / 80.0f;
}

fragment float4 sora_scalefx_pass4(FilterVertexOut in [[stage_in]],
                                   texture2d<float> choices [[texture(0)]],
                                   texture2d<float> original [[texture(1)]]) {
    const float2 coord = in.tex_coord * float2(choices.get_width(), choices.get_height());
    const int2 p = int2(floor(coord));
    const uint2 sub = uint2(3.0f * fract(coord));
    const uint4 packed = uint4(round(sfx_texel(choices, p) * 80.0f));
    const uint4 corner = packed % 9u;
    const uint4 middle = packed / 9u;
    const uint3 rows[3] = {uint3(corner.x, middle.x, corner.y),
                           uint3(middle.w, 0u, middle.y),
                           uint3(corner.w, middle.z, corner.z)};
    const int2 offsets[9] = {int2(0), int2(-1, 0), int2(-2, 0), int2(1, 0), int2(2, 0),
                             int2(0, -1), int2(0, -2), int2(0, 1), int2(0, 2)};
    return sfx_texel(original, p + offsets[rows[sub.y][sub.x]]);
}
