// Copyright 2018-2026 Citra Emulator Project / Azahar Emulator Project
// Licensed under GPLv3 or any later version
// Refer to the LICENSE.txt file included.

#pragma once

#include <atomic>
#include <cstddef>
#include <memory>
#include <string>
#include "audio_core/sink.h"

namespace AudioCore {

class CubebSink final : public Sink {
public:
    // A lower bound in frames. The backend may require a larger hardware buffer.
    static inline std::atomic<unsigned> requested_min_frames{512};
    explicit CubebSink(std::string_view device_id);
    ~CubebSink() override;

    unsigned int GetNativeSampleRate() const override;

    void SetCallback(std::function<void(s16*, std::size_t)> cb) override;

    void SetPaused(bool paused) override;

private:
    struct Impl;
    std::unique_ptr<Impl> impl;
};

std::vector<std::string> ListCubebSinkDevices();

} // namespace AudioCore
