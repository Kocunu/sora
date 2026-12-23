// SPDX-License-Identifier: GPL-3.0-or-later
#import "FujiBridge.h"
#import <IOKit/hid/IOHIDManager.h>
#include <unordered_map>

namespace {
// DualSense Edge full reports include the report ID. The Bluetooth header
// has one extra byte. See SDL's SDL_hidapi_ps5.c in externals/sdl2.
// Compact Bluetooth reports have no independent paddle bits.
constexpr int PaddleBits(uint32_t id, const uint8_t* bytes, CFIndex length) {
    if (id == 0x31 && length == 78 && bytes[0] == id) return bytes[11] >> 6;
    if (id == 0x01 && length == 64 && bytes[0] == id) return bytes[10] >> 6;
    return -1;
}

struct EdgeState {
    int down = 0;
    int pressed = 0;
    bool ready = false;
    void update(int bits) {
        if (bits < 0) {
            *this = {};
            return;
        }
        // Seed on connect so a button held during pairing cannot toggle speed.
        if (ready) pressed |= bits & ~down;
        down = bits;
        ready = true;
    }
};

// Main run loop only. No seizure, output reports, pairing or profile changes.
struct EdgeMonitor {
    std::unordered_map<const void*, EdgeState> pads;
    IOHIDManagerRef manager = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);

    EdgeMonitor() {
        if (!manager) return;
        IOHIDManagerSetDeviceMatching(manager, (__bridge CFDictionaryRef)@{
            @"VendorID": @0x054c, @"ProductID": @0x0df2,
            @"PrimaryUsagePage": @1, @"PrimaryUsage": @5
        });
        IOHIDManagerRegisterInputReportCallback(manager, [](void* context, IOReturn result,
            void* sender, IOHIDReportType type, uint32_t id, uint8_t* data, CFIndex size) {
            if (type != kIOHIDReportTypeInput || (id != 1 && id != 0x31)) return;
            auto& pad = static_cast<EdgeMonitor*>(context)->pads[sender];
            pad.update(result == kIOReturnSuccess && data ? PaddleBits(id, data, size) : -1);
        }, this);
        IOHIDManagerRegisterDeviceRemovalCallback(manager, [](void* context, IOReturn, void*,
                                                               IOHIDDeviceRef device) {
            static_cast<EdgeMonitor*>(context)->pads.erase(device);
        }, this);
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), kCFRunLoopCommonModes);
        if (IOHIDManagerOpen(manager, kIOHIDOptionsTypeNone) != kIOReturnSuccess) {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), kCFRunLoopCommonModes);
            CFRelease(manager);
            manager = nullptr;
        }
    }

    ~EdgeMonitor() {
        if (manager) {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), kCFRunLoopCommonModes);
            IOHIDManagerClose(manager, kIOHIDOptionsTypeNone);
            CFRelease(manager);
        }
    }
};
}

NSInteger SoraReadEdgePaddles(BOOL consume) {
    NSCAssert(NSThread.isMainThread, @"Read paddles on the main thread");
    static EdgeMonitor monitor;
    NSInteger result = 0;
    for (auto& [device, state] : monitor.pads) {
        if (state.ready) result |= 0x100 | state.down | (state.pressed << 2);
        if (consume) state.pressed = 0;
    }
    return result;
}
