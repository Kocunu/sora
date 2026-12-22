// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace SoraCache {
using Bytes = std::vector<uint8_t>;
using Image = std::shared_ptr<const Bytes>;

// Configure between games. The key must identify the source, layout and filter revision.
void Configure(std::string root, uint64_t title, unsigned diskMiB, unsigned ramMiB);
Image Find(uint64_t key, size_t expectedBytes);
void Store(uint64_t key, Bytes bytes);
// Capture Generation before dispatching GPU work to discard stale completions.
uint64_t Generation();
void Store(uint64_t key, Bytes bytes, uint64_t generation);
uint64_t Hits();
uint64_t Misses();
uint64_t MemoryUsed();
void Clear(uint64_t title);
} // namespace SoraCache
