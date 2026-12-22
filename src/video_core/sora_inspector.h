// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <atomic>
#include <memory>
#include <mutex>
#include <unordered_map>
#include <vector>
#include <span>
#include "common/common_types.h"

namespace SoraInspector {
struct Entry {
    unsigned width, height, format, mode;
    std::vector<u8> tiles;
};
using Rules = std::unordered_map<u64, unsigned>;
inline Rules rules;
inline std::mutex mutex;
inline u64 last_title{};
inline size_t bytes{}, preview_bytes{};
struct Preview { unsigned width, height; std::vector<u8> rgba; };
inline std::unordered_map<u64, std::shared_ptr<const Preview>> previews;

inline std::unordered_map<u64, std::shared_ptr<const Entry>> entries;
inline std::atomic_bool enabled{}, recording{};

inline void SavePreview(u64 id, unsigned w, unsigned h, const u8* pixels) {
    if (!id || !recording) return;
    std::lock_guard lock(mutex);
    const size_t size = size_t(w) * h * 4;
    if (!entries.contains(id) || previews.contains(id) || preview_bytes + size > 32*1024*1024) return;
    previews.emplace(id, std::make_shared<Preview>(Preview{w,h,{pixels,pixels+size}}));
    preview_bytes += size;
}

// Called before starting the renderer thread. Keep the last recording
// available for inspection when the user returns to the library.
inline void Begin(u64 title, bool capture, Rules overrides) {
    std::lock_guard lock(mutex);
    rules = std::move(overrides);
    enabled = capture || !rules.empty();
    recording = capture;
    if (capture) {
        last_title = title;
        bytes = 0;
        entries.clear();
        previews.clear();
        preview_bytes = 0;
    }
}

inline unsigned Observe(u64 id, unsigned w, unsigned h, unsigned fmt, unsigned mode,
                        std::span<const u8> data) {
    if (auto it = rules.find(id); it != rules.end()) mode = it->second;
    if (recording) {
        std::lock_guard lock(mutex);
        if (entries.size() < 512 && bytes + data.size() <= 32 * 1024 * 1024 &&
            !entries.contains(id)) {
            entries.emplace(id, std::make_shared<Entry>(Entry{w,h,fmt,mode,{data.begin(),data.end()}}));
            bytes += data.size();
        }
    }
    return mode;
}
} // namespace SoraInspector
