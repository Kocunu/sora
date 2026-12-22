// SPDX-License-Identifier: GPL-3.0-or-later
struct PostScreen {
    float4 rect;
    float4 color;
    float4 detail;
};
struct PostParams {
    PostScreen top, bottom;
    float4 extra, size;
};
vertex float4 sora_vertex(uint i [[vertex_id]]) {
    return float4(i == 1 ? 3.0 : -1.0, i == 2 ? 3.0 : -1.0, 0, 1);
}
bool sora_inside(float2 p, float4 r) { return all(p >= r.xy) && all(p < r.zw); }
fragment float4 sora_post(float4 pos [[position]], texture2d<float> tex [[texture(0)]],
                          sampler smp [[sampler(0)]], constant PostParams& u [[buffer(0)]]) {
    float2 px = u.size.xy;
    float2 uv = pos.xy * px;
    float4 original = tex.read(uint2(pos.xy));
    bool lower = sora_inside(pos.xy, u.bottom.rect);
    bool top = sora_inside(pos.xy, u.top.rect);
    PostScreen screen = lower ? u.bottom : u.top;
    if (!top && !lower) {
        if (!sora_inside(pos.xy, u.extra)) return original;
        screen = u.size.w > 0 ? u.bottom : u.top;
        screen.rect = u.extra;
    }
    float4 r = screen.rect;
    if (pos.x < mix(r.x, r.z, u.size.z)) return original;
    float3 c = original.rgb;
    // Keep filters from sampling the other display at a shared edge.
    if (screen.detail.w == 1 && sora_inside(pos.xy, r + float4(8,8,-8,-8)))
        c = sora_fxaa(tex, smp, uv, px);
    if ((screen.detail.w == 2 || screen.detail.w == 4) && sora_inside(pos.xy, r + float4(1,1,-1,-1)))
        c = sora_cas(tex, uint2(pos.xy), screen.detail.z, screen.detail.w == 4);
    if (screen.detail.w == 3) {
        // Inputs are display encoded UNorm. Apply relative gamma exactly once.
        c = (c - .5f) * screen.color.y + .5f + screen.color.x;
        c *= float3(1 + .20f*screen.detail.x, 1, 1 - .20f*screen.detail.x);
        float y = dot(c, float3(.2126f,.7152f,.0722f));
        float chroma = max3(c.r,c.g,c.b) - min3(c.r,c.g,c.b);
        c = mix(float3(y), c, screen.color.w * (1 + screen.detail.y * (1 - saturate(chroma))));
        if (screen.color.z != 1) c = pow(saturate(c), float3(1 / screen.color.z));
    }
    return float4(saturate(c), original.a);
}
