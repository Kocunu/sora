// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <atomic>

namespace InputCommon {
// Frontends without a foreground-view concept retain the original behavior.
inline std::atomic_bool guest_input_enabled{true};
}
