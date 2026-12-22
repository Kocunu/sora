# Architecture

The native target lives in src/azahar_fuji_mac. SwiftUI owns navigation, library and settings. AppKit handles window and keyboard events. FujiBridge.mm translates snapshots and queues work on the emulation thread. FujiGameController handles Apple input alongside the SDL path.

The C++ core owns guest execution, ARM64 Dynarmic, service calls and state serialization. Video backends are Metal, Vulkan via MoltenVK and software. Native audio uses CoreAudio with Cubeb available. SoraStates.swift manages slots and metadata. Permanent files live on the emulated SD volume and have an independent backup workflow.

tools/sora contains local build and test entry points. The smoke executable links the native bridge without opening the SwiftUI shell.
