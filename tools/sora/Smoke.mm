// SPDX-License-Identifier: GPL-3.0-or-later
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import "FujiBridge.h"
#include <sys/resource.h>

@interface FujiCoreController (Smoke)
- (FujiSettingsSnapshot*)defaultSmokeSettings;
- (void)applySettingsSnapshot:(FujiSettingsSnapshot*)settings persist:(BOOL)persist;
- (BOOL)unlimitedAtScale:(NSInteger)scale;
- (void)initializeCoreAtRoot:(NSURL*)root;
- (NSString*)installSingleCIAForTesting:(NSString*)path;
@end

// No NSApplication or NSWindow. Never use the desktop app's support directory.
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 2) return 2;
        NSString *base = NSProcessInfo.processInfo.environment[@"SORA_TEST_HOME"];
        if (!base || ![base isEqual:NSProcessInfo.processInfo.environment[@"HOME"]] ||
            ![base.lastPathComponent hasPrefix:@"sora-smoke-"]) return 3;
        FujiCoreController *core = [FujiCoreController sharedController];
        [core initializeCoreAtRoot:[NSURL fileURLWithPath:base isDirectory:YES]];
        NSString *file = [NSString stringWithUTF8String:argv[1]];
        if ([file.pathExtension.lowercaseString isEqual:@"cia"]) {
            NSString *first = [core installSingleCIAForTesting:file];
            NSString *second = [first hasSuffix:@" — Installed"] ? [core installSingleCIAForTesting:file] : @"";
            printf("Verified install=%d duplicate=%d encrypted=%d\n", [first hasSuffix:@" — Installed"],
                   [second containsString:@"Skipped:"], [first containsString:@"Encrypted"]);
            [core shutdownApp];
            return [second containsString:@"Skipped:"] ? 0 : 6;
        }
        auto settings = [core defaultSmokeSettings];
        NSString *renderer = NSProcessInfo.processInfo.environment[@"SORA_RENDERER"] ?: @"software";
        settings.graphicsAPI = [renderer isEqual:@"metal"] ? 0 : [renderer isEqual:@"vulkan"] ? 1 : 2;
        settings.volume = 0;
        NSDictionary *env = NSProcessInfo.processInfo.environment;
        const int scale = [env[@"SORA_BENCH_SCALE"] intValue];
        if (scale) {
            if ((scale < 1 || scale > 8) && scale != 10 && scale != 12) return 10;
            settings.resolutionFactor = scale;
            settings.enableMetalFXUpscaling = NO;
            settings.enableMetalFXFrameInterpolation = NO;
            settings.useFrameLimit = NO;
            settings.useVSync = YES;
            settings.enableAudioStretching = NO;
        }
        if (env[@"SORA_VSYNC"]) settings.useVSync = [env[@"SORA_VSYNC"] boolValue];
        if (env[@"SORA_STRETCH"]) settings.enableAudioStretching = [env[@"SORA_STRETCH"] boolValue];
        // Avoid macOS microphone permission prompts during background testing.
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        NSMutableDictionary *testOptions = [[defaults volatileDomainForName:NSArgumentDomain] mutableCopy];
        testOptions[@"sora.micMode"] = @1;
        testOptions[@"sora.forwardMultiplier"] = @([env[@"SORA_MULTIPLIER"] intValue]);
        testOptions[@"sora.stereo"] = @([env[@"SORA_STEREO"] intValue]);
        if (env[@"SORA_TEXTURE_TEST"]) {
            auto title = [core metadataForROMPath:file].titleID;
            if (!title) return 7;
            NSString *key = [NSString stringWithFormat:@"fuji.pergame.%016llX", title];
            testOptions[key] = @{@"useCustomTextures": @YES, @"asyncTextures": @NO};
            printf("Texture target %016llX\n", title);
        }
        [defaults setVolatileDomain:testOptions forName:NSArgumentDomain];
        [core applySettingsSnapshot:settings persist:NO];
        NSError *error = nil;
        auto path = [NSString stringWithUTF8String:argv[1]];
        CAMetalLayer *layer = [CAMetalLayer layer];
        layer.frame = CGRectMake(0, 0, 400, 480);
        layer.drawableSize = CGSizeMake(400, 480);
        if (![core startGameAtPath:path metalLayer:layer pixelWidth:400
                       pixelHeight:480 backingScale:1 error:&error]) {
            fprintf(stderr, "Load failed (%ld)\n", (long)error.code);
            [core shutdownApp];
            return 4;
        }
        auto pump = [](double seconds) {
            NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
            while (end.timeIntervalSinceNow > 0) {
                @autoreleasepool {
                    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
                }
            }
        };
        if (scale) {
            auto cpu = [] {
                rusage r{};
                getrusage(RUSAGE_SELF, &r);
                return r.ru_utime.tv_sec + r.ru_stime.tv_sec +
                       (r.ru_utime.tv_usec + r.ru_stime.tv_usec) * 1e-6;
            };
            auto capture = [&](NSString *name) {
                NSURL *out = [NSURL fileURLWithPath:[base stringByAppendingPathComponent:name]];
                __block bool done = false;
                [core captureScreenshotToURL:out completion:^(BOOL ok, NSError *) { done = ok; }];
                for (int i = 0; i < 80 && !done; ++i) pump(0.025);
                return done;
            };
            auto state = [&](bool load) {
                __block int result = 0;
                auto observer = [NSNotificationCenter.defaultCenter addObserverForName:@"SoraStateResult"
                    object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                        result = [note.userInfo[@"error"] length] ? -1 : 1;
                    }];
                if ([core requestState:2 load:load]) {
                    for (int i = 0; i < 400 && !result; ++i) pump(0.025);
                }
                [NSNotificationCenter.defaultCenter removeObserver:observer];
                return result == 1;
            };
            int status = 0;
            [core updateSpeedOverride:YES];
            pump(1.0);
            if (env[@"SORA_BENCH_LOAD"] && !state(true)) status = 11;
            NSString *sequence = env[@"SORA_BENCH_KEYS"] ?: @"";
            for (NSUInteger i = 0; !status && i < sequence.length; ++i) {
                const auto c = [sequence characterAtIndex:i];
                if (c == '.') { pump(0.3); continue; }
                if (c == '|') { capture([NSString stringWithFormat:@"step-%02lu.png", (unsigned long)i]); continue; }
                const int key = c == 'A' ? 0x07 : c == 'S' ? 0x24 : c == 'B' ? 0x06 : c == 'D' ? 0x28 : c == 'U' ? 0x22 : c == 'L' ? 0x26 : -1;
                if (key < 0) { status = 12; break; }
                [core keyDownWithKeyCode:key];
                pump(0.065);
                [core keyUpWithKeyCode:key];
                pump(0.25);
            }
            if (!status && env[@"SORA_BENCH_SAVE"] && !state(false)) status = 13;
            if (!status && !capture(@"before.png")) status = 14;
            if (!status && !env[@"SORA_BENCH_PREPARE"]) {
                pump(0.35);
                [core pollPerfStats];
                const auto active = [core activeRenderer];
                if (active != settings.graphicsAPI) status = 15;
                for (int i = 0; !status && i < 5; ++i) {
                    const double begin = CACurrentMediaTime(), used = cpu();
                    pump(0.65);
                    [core pollPerfStats];
                    const double dt = CACurrentMediaTime() - begin;
                    if (![core unlimitedAtScale:scale] || [core requestedSpeed] != 0 ||
                        [core currentEmulationSpeed] <= 0) { status = 16; break; }
                    printf("BENCH %.6f %.2f %.2f %.2f %.2f\n", dt, [core currentEmulationSpeed],
                           [core currentFPS], [core currentDisplayedFPS], (cpu() - used) * 100 / dt);
                    fflush(stdout);
                }
                if (!status && !capture(@"after.png")) status = 17;
            }
            [core stopGameSync];
            [core shutdownApp];
            return status;
        }
        bool running = false;
        for (int i = 0; i < 4; ++i) {
            pump(1);
            [core pollPerfStats];
            printf("%s %.1f FPS, %.1f%%\n", renderer.UTF8String, [core currentFPS], [core currentEmulationSpeed]);
            running |= [core currentFPS] > 0;
        }
        // Deliver key codes only to the isolated guest keyboard, never to macOS.
        if (env[@"SORA_SPEED_TEST"]) {
            [core updateSpeedOverride:YES];
            const double target = [core requestedSpeed];
            for (int i = 0; i < 3; ++i) {
                pump(1);
                [core pollPerfStats];
                printf("FF request %.0f vsync %d layer %d stretch %d game %.1f presented %.1f speed %.1f%%\n",
                       [core requestedSpeed], settings.useVSync, layer.displaySyncEnabled,
                       settings.enableAudioStretching, [core currentFPS], [core currentDisplayedFPS], [core currentEmulationSpeed]);
            }
            [core updateSpeedOverride:NO];
            pump(0.5);
            running &= [core requestedSpeed] == settings.frameLimitPercent &&
                       (target == 0 || [core currentEmulationSpeed] <= target * 1.15);
            printf("Restored request %.0f layer %d\n", [core requestedSpeed], layer.displaySyncEnabled);
        }
        if (NSProcessInfo.processInfo.environment[@"SORA_INPUT"]) {
            [core updateSpeedOverride:YES];
            for (int i = 0; i < 4; ++i) {
                [core keyDownWithKeyCode:0x07];
                pump(0.10);
                [core keyUpWithKeyCode:0x07];
                pump(0.45);
            }
            [core pollPerfStats];
            printf("Fast-forward requested %.0f achieved %.1f%%\n", [core requestedSpeed], [core currentEmulationSpeed]);
            [core updateSpeedOverride:NO];
            pump(4.0);
        }
        if (NSProcessInfo.processInfo.environment[@"SORA_CAPTURE"]) {
            NSURL *file = [NSURL fileURLWithPath:[base stringByAppendingPathComponent:@"frame.png"]];
            __block bool captured = false;
            [core captureScreenshotToURL:file completion:^(BOOL ok, NSError *failure) {
                captured = ok;
            }];
            for (int i = 0; i < 80 && !captured; ++i) pump(0.025);
            printf("Capture %s\n", captured ? "ok" : "failed");
            running &= captured;
        }
        if (NSProcessInfo.processInfo.environment[@"SORA_STATE_TEST"]) {
            __block int completed = 0;
            auto observer = [NSNotificationCenter.defaultCenter addObserverForName:@"SoraStateResult"
                object:nil queue:nil usingBlock:^(NSNotification *note) {
                    NSString *err = note.userInfo[@"error"];
                    if (err.length) fprintf(stderr, "%s\n", err.UTF8String);
                    completed = err.length ? -1 : 1;
                }];
            NSString *phase = NSProcessInfo.processInfo.environment[@"SORA_STATE_TEST"];
            const bool writing = [phase isEqual:@"write"];
            const bool reading = [phase isEqual:@"read"];
            const bool corrupt = [phase isEqual:@"corrupt"];
            if (reading) {
                // Force the sample before reload to be later than the saved guest time.
                pump(2.0);
                [core pollPerfStats];
            }
            for (int action = reading || corrupt ? 1 : 0; action < (writing ? 1 : 2); ++action) {
                completed = 0;
                if (![core requestState:2 load:action != 0]) { running = false; break; }
                for (int i = 0; i < 320 && !completed; ++i) pump(0.025);
                printf("State %s: %d\n", action ? "load" : "save", completed);
                if (completed != (corrupt ? -1 : 1)) { running = false; break; }
            }
            [NSNotificationCenter.defaultCenter removeObserver:observer];
            pump(0.6);
            [core pollPerfStats];
            running &= [core isRunning] && [core currentEmulationSpeed] > 0;
            printf("After operation: %.1f%%\n", [core currentEmulationSpeed]);
        }
        [core stopGameSync];
        if (NSString* next = env[@"SORA_SWITCH_GAME"]) {
            if ([core isRunning]) return 8;
            CAMetalLayer *second = [CAMetalLayer layer];
            second.frame = layer.frame;
            second.drawableSize = layer.drawableSize;
            if (![core startGameAtPath:next metalLayer:second pixelWidth:400
                           pixelHeight:480 backingScale:1 error:&error]) return 9;
            pump(3);
            [core pollPerfStats];
            running &= [core isRunning] && [core currentFPS] > 0;
            [core setPaused:YES];
            [core stopGameSync];
            running &= ![core isRunning];
            printf("Second game and paused shutdown %s\n", running ? "ok" : "failed");
        }
        [core shutdownApp];
        return running ? 0 : 5;
    }
}
