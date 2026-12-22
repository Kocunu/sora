// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <atomic>
#include <mutex>

namespace SoraGraphics {
inline std::atomic_uint texture_mode{0};
inline std::atomic_bool fonts{false}, adaptive{false}, persist_textures{false};
inline std::atomic_uint texture_scale{0}, texture_sharpness{0};

// Publish the two screens together. Only the render thread owns Metal resources.
struct Screen {
    float brightness{}, contrast{1}, gamma{1}, saturation{1};
    float warmth{}, vibrance{}, sharpness{};
    bool cas{}, fxaa{}, sharpen_first{}, luma{};
    bool ColorEnabled() const {
        return brightness || contrast != 1 || gamma != 1 || saturation != 1 || warmth || vibrance;
    }
};
struct Options {
    Screen top, bottom;
    float split{};
    bool bypass_fast{};
};
inline Options current;
inline std::mutex guard;
inline Options Snapshot() {
    std::lock_guard lock{guard};
    return current;
}
inline void Publish(const Options& value) {
    std::lock_guard lock{guard};
    current = value;
}
}
