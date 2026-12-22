// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <algorithm>
#include <cstddef>
#include <cstdint>

// Content-based texture filter selection. Heuristic and stateless: when the evidence is weak the
// answer is Original, since a missed enhancement is less visible than a wrong one.
namespace SoraClassify {

enum : unsigned {
    Original = 0,
    Anime4K = 1,
    Bicubic = 2,
    XBRZ = 4,
    Spline36 = 9,
    Auto = 10,
    GlyphMask = 11,
};

namespace Detail {

// Values of Pica::TexturingRegs::TextureFormat, shared by VideoCore::PixelFormat.
enum : unsigned {
    RGBA8 = 0,
    RGB5A1 = 2,
    RGBA4 = 4,
    IA8 = 5,
    RG8 = 6,
    I8 = 7,
    A8 = 8,
    IA4 = 9,
    I4 = 10,
    A4 = 11,
    ETC1 = 12,
    ETC1A4 = 13,
};

constexpr unsigned MinSize = 8;
constexpr unsigned MaxSize = 1024; // PICA texture limit
constexpr unsigned MaxGrid = 64;   // At most 64 * 64 sample points, three texels each
constexpr unsigned MaxColors = 65; // Counting stops here: "more than 64"

struct Stats {
    unsigned samples{}, pairs{};
    unsigned clear{}, solid{};            // Alpha <= 8, alpha >= 247
    unsigned flat{}, soft{}, hard{};      // Neighbor difference <= 2, <= 24, > 48
    unsigned alpha_edges{};               // Neighbor alpha difference > 96
    unsigned colors{};                    // Distinct premultiplied colors, up to MaxColors
    unsigned tint_range{};                // Largest per-channel range among visible texels
};

template<class Read>
inline Stats Analyze(Read read, unsigned width, unsigned height) {
    struct Texel {
        int c[4];
    };
    // Premultiplied, so RGB hidden under transparent texels cannot influence the result.
    const auto load = [](const std::uint8_t* p) {
        const int a = p[3];
        return Texel{{(p[0] * a + 127) / 255, (p[1] * a + 127) / 255, (p[2] * a + 127) / 255, a}};
    };

    Stats s;
    std::uint32_t palette[MaxColors]{};
    int low[3]{255, 255, 255};
    int high[3]{};
    const unsigned columns = std::min(width, MaxGrid);
    const unsigned rows = std::min(height, MaxGrid);

    for (unsigned row = 0; row < rows; ++row) {
        for (unsigned column = 0; column < columns; ++column) {
            // One deterministic pseudo-random texel per grid cell. A regular stride would alias
            // with the power-of-two tiles that are common in these textures.
            std::uint32_t hash = (row * MaxGrid + column + 1) * 0x9E3779B1u;
            hash ^= hash >> 15;
            const unsigned x0 = column * width / columns;
            const unsigned y0 = row * height / rows;
            const unsigned x = x0 + (hash & 0xFFFF) % ((column + 1) * width / columns - x0);
            const unsigned y = y0 + (hash >> 16) % ((row + 1) * height / rows - y0);

            const auto pixel = read(x, y);
            const auto* p = &pixel[0];
            const Texel t = load(p);
            ++s.samples;
            s.clear += t.c[3] <= 8;
            s.solid += t.c[3] >= 247;

            if (t.c[3] >= 32) {
                for (int i = 0; i < 3; ++i) {
                    low[i] = std::min<int>(low[i], p[i]);
                    high[i] = std::max<int>(high[i], p[i]);
                }
            }

            if (s.colors < MaxColors) {
                const std::uint32_t key =
                    static_cast<std::uint32_t>(t.c[0]) | static_cast<std::uint32_t>(t.c[1]) << 8 |
                    static_cast<std::uint32_t>(t.c[2]) << 16 |
                    static_cast<std::uint32_t>(t.c[3]) << 24;
                if (std::find(palette, palette + s.colors, key) == palette + s.colors) {
                    palette[s.colors++] = key;
                }
            }

            const auto compare = [&](const std::uint8_t* q) {
                const Texel n = load(q);
                int difference = 0;
                for (int i = 0; i < 4; ++i) {
                    difference = std::max(difference, std::max(t.c[i] - n.c[i], n.c[i] - t.c[i]));
                }
                ++s.pairs;
                s.flat += difference <= 2;
                s.soft += difference > 2 && difference <= 24;
                s.hard += difference > 48;
                s.alpha_edges += t.c[3] - n.c[3] > 96 || n.c[3] - t.c[3] > 96;
            };
            if (x + 1 < width) {
                const auto right = read(x + 1, y);
                compare(&right[0]);
            }
            if (y + 1 < height) {
                const auto below = read(x, y + 1);
                compare(&below[0]);
            }
        }
    }

    for (int i = 0; i < 3; ++i) {
        if (high[i] > low[i]) {
            s.tint_range = std::max(s.tint_range, static_cast<unsigned>(high[i] - low[i]));
        }
    }
    return s;
}

constexpr bool AtLeast(unsigned part, unsigned whole, unsigned percent) {
    return part * 100 >= whole * percent;
}

// Single-tint coverage with an empty background, mostly solid ink and dense stroke edges.
inline bool IsGlyph(const Stats& s, unsigned format) {
    const bool mask_format = format == A8 || format == A4 || format == IA8 || format == IA4;
    if (!mask_format && format != RGBA8 && format != RGBA4 && format != RGB5A1) {
        return false;
    }
    const unsigned ink = s.samples - s.clear;
    return s.tint_range <= 8 && AtLeast(s.clear, s.samples, 30) && AtLeast(ink, s.samples, 3) &&
           AtLeast(s.solid, ink, 30) &&
           // General color formats also carry plain white icons, so they need stronger evidence.
           AtLeast(s.alpha_edges, s.pairs, mask_format ? 6 : 10);
}

inline unsigned SelectAuto(const Stats& s, unsigned format, unsigned min_size, unsigned max_size) {
    if (s.colors <= 1) {
        return Original;
    }

    const bool smooth = AtLeast(s.flat + s.soft, s.pairs, 95) && !AtLeast(s.hard, s.pairs, 2) &&
                        (AtLeast(s.soft, s.pairs, 10) || s.colors == MaxColors);
    if (smooth) {
        return Bicubic;
    }
    // Remaining masks and intensity maps are often lookup data: leave them alone.
    if (format == A8 || format == A4 || format == I8 || format == I4) {
        return Original;
    }

    // Noise, dithering and dense patterns gain nothing from reconstruction.
    if (AtLeast(s.hard, s.pairs, 35)) {
        return Original;
    }

    // Pixel art: few exact colors in flat runs with abrupt steps. ETC1 blocks cannot show this.
    const unsigned changes = s.pairs - s.flat;
    const bool compressed = format == ETC1 || format == ETC1A4;
    if (!compressed && max_size <= 256 && s.colors < MaxColors && AtLeast(s.flat, s.pairs, 50) &&
        AtLeast(s.hard, s.pairs, 2) && AtLeast(s.hard, changes, 50)) {
        return XBRZ;
    }

    if (min_size < 32) {
        return Original;
    }

    // Line art: large flat or gently shaded areas separated by a moderate amount of clear edges.
    if (min_size >= 64 && AtLeast(s.flat, s.pairs, 35) && AtLeast(s.flat + s.soft, s.pairs, 75) &&
        AtLeast(s.hard, s.pairs, 3) && !AtLeast(s.hard, s.pairs, 20)) {
        return Anime4K;
    }

    // Spline36 has negative lobes that ring around cutouts, so transparency gets bicubic.
    return AtLeast(s.clear, s.samples, 5) ? Bicubic : Spline36;
}

} // namespace Detail

// Sample the guest tiles directly, without CPU decoding the whole texture.
template<class Read>
inline unsigned Select(Read read, unsigned width, unsigned height, unsigned format,
                       unsigned filter, bool fontEnabled) {
    using namespace Detail;
    if (filter != Auto && !fontEnabled) {
        return filter;
    }
    const unsigned fallback = filter == Auto ? static_cast<unsigned>(Original) : filter;
    const unsigned min_size = std::min(width, height);
    const unsigned max_size = std::max(width, height);
    // RG8 holds vectors such as normals; values above ETC1A4 are depth or invalid.
    if (min_size < MinSize || max_size > MaxSize || format > ETC1A4 || format == RG8) {
        return fallback;
    }

    const Stats stats = Analyze(read, width, height);
    // Antialiased 4-bit font sheets often contain very few fully opaque
    // texels. Require a large atlas with repeated high-contrast alpha edges.
    const bool coverage_atlas = (format == A4 || format == A8) && min_size >= 128 &&
        AtLeast(stats.clear, stats.samples, 20) && AtLeast(stats.samples - stats.clear, stats.samples, 3) &&
        AtLeast(stats.alpha_edges, stats.pairs, 3) && stats.colors >= 4;
    if (fontEnabled && (coverage_atlas || IsGlyph(stats, format))) {
        return GlyphMask;
    }
    return filter == Auto ? SelectAuto(stats, format, min_size, max_size) : fallback;
}

} // namespace SoraClassify
