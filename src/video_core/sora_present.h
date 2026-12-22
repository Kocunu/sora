// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <atomic>
#include <cstdint>
#include "common/settings.h"

namespace SoraPresent {
// Enabled by the native frontend only. Count submissions, not panel refreshes.
inline std::atomic<bool> enabled{false};
inline std::atomic<std::uint64_t> submitted{0};
inline bool CanOmitPresentation() {
    if (!enabled.load(std::memory_order_relaxed)) return false;
    const auto limit = Settings::GetFrameLimit();
    return limit == 0 || limit > 100;
}
inline void Submitted() {
    if (enabled.load(std::memory_order_relaxed))
        submitted.fetch_add(1, std::memory_order_relaxed);
}
} // namespace SoraPresent
