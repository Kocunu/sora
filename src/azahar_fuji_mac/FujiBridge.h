// Copyright 2026 Citra Emulator Project / Azahar Emulator Project
// Licensed under GPLv2 or any later version
// Refer to the misc/licenses/gplv2.txt file included.

#pragma once
#import "SoraTools.h"

#import <Foundation/Foundation.h>
#import <QuartzCore/CAMetalLayer.h>

NS_ASSUME_NONNULL_BEGIN

/// Set once during process startup, before initializing the core.
FOUNDATION_EXPORT void SoraConfigureSession(NSURL* root, BOOL freshShaders);

/// DualSense Edge. Bits 0-1 held, 2-3 latched presses, bit 8 full report received.
FOUNDATION_EXPORT NSInteger SoraReadEdgePaddles(BOOL consume);

/// Posted on the main queue when emulation terminates on its own (guest shutdown or runtime error).
/// `userInfo[@"error"]` contains an `NSString *` description if terminated due to an error.
FOUNDATION_EXPORT NSNotificationName const FujiEmulationDidStopNotification;

/// Posted on the main queue whenever a native GameController connects, disconnects, or updates
/// its battery / capability status.
FOUNDATION_EXPORT NSNotificationName const FujiControllerDidChangeNotification;

/// Posted on the main queue whenever macOS audio output devices or the system default change.
FOUNDATION_EXPORT NSNotificationName const FujiAudioDevicesDidChangeNotification;

/// Error domain and structured codes for native screenshot capture failures.
FOUNDATION_EXPORT NSErrorDomain const FujiScreenshotErrorDomain;

typedef NS_ENUM(NSInteger, FujiScreenshotErrorCode) {
    FujiScreenshotErrorCodeNoRunningGame = 1,
    FujiScreenshotErrorCodePaused = 2,
    FujiScreenshotErrorCodeNotReady = 3,
    FujiScreenshotErrorCodeUnsupportedInSoftwareRenderer = 4,
    FujiScreenshotErrorCodeAlreadyInProgress = 5,
    FujiScreenshotErrorCodeBitmapBufferFailed = 6,
    FujiScreenshotErrorCodeWriteFailed = 7,
};

/// Immutable ROM/application metadata extracted Qt-freely via Loader / SMDH / Service::AM.
@interface FujiGameMetadata : NSObject

@property (nonatomic, copy, readonly) NSString *path;
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, copy, readonly) NSString *longTitle;
@property (nonatomic, copy, readonly) NSString *publisher;
@property (nonatomic, copy, readonly) NSString *region;
@property (nonatomic, copy, readonly) NSString *fileType;
@property (nonatomic, readonly) uint64_t titleID;
@property (nonatomic, readonly) uint64_t extdataID;
@property (nonatomic, readonly) uint64_t fileSize;
/// 48x48x4 RGBA8888 bitmap (9216 bytes), or nil if no valid SMDH icon is present.
@property (nonatomic, strong, readonly, nullable) NSData *iconRGBA;
@property (nonatomic, readonly) BOOL isInstalled;
@property (nonatomic, readonly) BOOL isApplication;

@end

/// Resolved per-game directories and Metal disk shader cache statistics.
@interface FujiGamePathsInfo : NSObject

@property (nonatomic, copy, readonly) NSString *saveDataPath;
@property (nonatomic, readonly) BOOL saveDataExists;
@property (nonatomic, copy, readonly) NSString *extdataPath;
@property (nonatomic, readonly) BOOL extdataExists;
@property (nonatomic, copy, readonly) NSString *modsPath;
@property (nonatomic, readonly) BOOL modsExists;
@property (nonatomic, copy, readonly) NSString *customTexturesPath;
@property (nonatomic, readonly) BOOL customTexturesExists;
@property (nonatomic, copy, readonly) NSString *shaderCacheDirectory;
@property (nonatomic, readonly) uint64_t shaderCacheBytes;
@property (nonatomic, readonly) NSUInteger shaderCacheFileCount;

@end

/// Optional per-game setting overrides (`nil` = inherit global value).
@interface FujiPerGameOverrides : NSObject <NSCopying>

@property (nonatomic, strong, nullable) NSNumber *graphicsAPI;
@property (nonatomic, strong, nullable) NSNumber *resolutionFactor;
@property (nonatomic, strong, nullable) NSNumber *enableMetalFXUpscaling;
@property (nonatomic, strong, nullable) NSNumber *enableMetalFXFrameInterpolation;
@property (nonatomic, strong, nullable) NSNumber *anisotropicFiltering;
@property (nonatomic, strong, nullable) NSNumber *metalAsyncShaderCompilation;
@property (nonatomic, strong, nullable) NSNumber *vulkanAsyncShaderCompilation;
@property (nonatomic, strong, nullable) NSNumber *useDiskShaderCache;
@property (nonatomic, strong, nullable) NSNumber *useVSync;
@property (nonatomic, strong, nullable) NSNumber *layoutOption;
@property (nonatomic, strong, nullable) NSNumber *swapScreen;
@property (nonatomic, strong, nullable) NSNumber *isNew3DS;
@property (nonatomic, strong, nullable) NSNumber *regionValue;
@property (nonatomic, strong, nullable) NSNumber *useFrameLimit;
@property (nonatomic, strong, nullable) NSNumber *frameLimitPercent;
@property (nonatomic, strong, nullable) NSNumber *useCustomTextures;
@property (nonatomic, strong, nullable) NSNumber *integerScaling;
@property (nonatomic, strong, nullable) NSNumber *rotateScreens;
@property (nonatomic, strong, nullable) NSNumber *screenGap;
@property (nonatomic, strong, nullable) NSNumber *screenRatio;
@property (nonatomic, strong, nullable) NSNumber *smallScreenPosition;
@property (nonatomic, strong, nullable) NSNumber *hardwareShaders;
@property (nonatomic, strong, nullable) NSNumber *shaderJIT;
@property (nonatomic, strong, nullable) NSNumber *accurateMultiply;
@property (nonatomic, strong, nullable) NSNumber *smoothScaling;
@property (nonatomic, strong, nullable) NSNumber *preloadTextures;
@property (nonatomic, strong, nullable) NSNumber *asyncTextures;
@property (nonatomic, strong, nullable) NSNumber *dumpTextures;
@property (nonatomic, strong, nullable) NSNumber *skipRightEye;
@property (nonatomic, strong, nullable) NSNumber *cpuClock;
@property (nonatomic, strong, nullable) NSNumber *cpuJIT;
@property (nonatomic, strong, nullable) NSNumber *volumeScale;
@property (nonatomic, strong, nullable) NSNumber *stretchAudio;
@property (nonatomic, strong, nullable) NSNumber *stereoMode;
@property (nonatomic, strong, nullable) NSNumber *stereoDepth;
@property (nonatomic, strong, nullable) NSNumber *swapEyes;
@property (nonatomic, strong, nullable) NSNumber *textureFilter;
@property (nonatomic, strong, nullable) NSNumber *textureSampling;


@property (nonatomic, readonly) BOOL hasAnyOverride;

@end

/// Snapshot of user-configurable core, renderer, audio, input, and system settings.
@interface FujiSettingsSnapshot : NSObject <NSCopying>

/// 0 = Metal, 1 = Vulkan, 2 = Software.
@property (nonatomic) uint32_t graphicsAPI;
@property (nonatomic) uint32_t resolutionFactor;
@property (nonatomic) BOOL enableMetalFXUpscaling;
@property (nonatomic) BOOL enableMetalFXFrameInterpolation;
@property (nonatomic) uint32_t anisotropicFiltering;
@property (nonatomic) BOOL metalAsyncShaderCompilation;
@property (nonatomic) BOOL vulkanAsyncShaderCompilation;
@property (nonatomic) BOOL useDiskShaderCache;
@property (nonatomic) BOOL useVSync;
@property (nonatomic) uint32_t layoutOption;
@property (nonatomic) BOOL swapScreen;

@property (nonatomic) float volume;
@property (nonatomic) BOOL enableAudioStretching;
/// 0 = Auto (Native CoreAudio), 1 = Cubeb fallback.
@property (nonatomic) uint32_t audioOutputBackend;
/// "Auto" to track the macOS default output device, or an explicit device name.
@property (nonatomic, copy) NSString *audioOutputDevice;

@property (nonatomic) BOOL isNew3DS;
@property (nonatomic) int32_t regionValue;
@property (nonatomic) NSInteger initClock;
@property (nonatomic) uint64_t initTime;
@property (nonatomic) int64_t initTimeOffset;
@property (nonatomic) BOOL useFrameLimit;
@property (nonatomic) double frameLimitPercent;

@property (nonatomic) BOOL preferGamepadInput;
@property (nonatomic) BOOL enableControllerMotion;
@property (nonatomic) BOOL enableDualSenseTouchpad;
@property (nonatomic) BOOL enableControllerHaptics;

@end

/// Valid 3DS country table entry exposed from `Service::CFG`.
@interface FujiCountryEntry : NSObject

@property (nonatomic, readonly) uint8_t code;
@property (nonatomic, copy, readonly) NSString *englishName;

@end

/// Snapshot of persistent 3DS NAND/PTM profile data (strictly separate from `NSUserDefaults`).
@interface FujiSystemProfile : NSObject <NSCopying>

@property (nonatomic, copy) NSString *username;
@property (nonatomic) NSInteger birthMonth;
@property (nonatomic) NSInteger birthDay;
@property (nonatomic) NSInteger systemLanguage;
@property (nonatomic) NSInteger countryCode;
@property (nonatomic) NSInteger soundOutputMode;
@property (nonatomic) NSInteger playCoins;

@end

/// Software keyboard type matching `Frontend::KeyboardType`.
typedef NS_ENUM(NSInteger, FujiKeyboardType) {
    FujiKeyboardTypeNormal = 0,
    FujiKeyboardTypeQWERTY = 1,
    FujiKeyboardTypeNumPad = 2,
    FujiKeyboardTypeWestern = 3,
};

/// Software keyboard button layout matching `Frontend::ButtonConfig`.
typedef NS_ENUM(NSInteger, FujiKeyboardButtonConfig) {
    FujiKeyboardButtonConfigSingle = 0,
    FujiKeyboardButtonConfigDual = 1,
    FujiKeyboardButtonConfigTriple = 2,
    FujiKeyboardButtonConfigNone = 3,
};

/// Software keyboard validation codes matching `Frontend::ValidationError`.
typedef NS_ENUM(NSInteger, FujiKeyboardValidationError) {
    FujiKeyboardValidationErrorNone = 0,
    FujiKeyboardValidationErrorButtonOutOfRange = 1,
    FujiKeyboardValidationErrorMaxDigitsExceeded = 2,
    FujiKeyboardValidationErrorAtSignNotAllowed = 3,
    FujiKeyboardValidationErrorPercentNotAllowed = 4,
    FujiKeyboardValidationErrorBackslashNotAllowed = 5,
    FujiKeyboardValidationErrorProfanityNotAllowed = 6,
    FujiKeyboardValidationErrorCallbackFailed = 7,
    FujiKeyboardValidationErrorFixedLengthRequired = 8,
    FujiKeyboardValidationErrorMaxLengthExceeded = 9,
    FujiKeyboardValidationErrorBlankInputNotAllowed = 10,
    FujiKeyboardValidationErrorEmptyInputNotAllowed = 11,
    FujiKeyboardValidationErrorUnknown = 12,
};

/// Immutable configuration DTO for a native SoftwareKeyboard prompt.
@interface FujiKeyboardRequest : NSObject

@property (nonatomic, readonly) uint64_t requestId;
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, copy, readonly) NSString *hintText;
@property (nonatomic, readonly) uint16_t maxTextLength;
@property (nonatomic, readonly) uint16_t maxDigits;
@property (nonatomic, readonly) BOOL multiline;
@property (nonatomic, readonly) BOOL preventDigit;
@property (nonatomic, readonly) FujiKeyboardType keyboardType;
@property (nonatomic, readonly) FujiKeyboardButtonConfig buttonConfig;
@property (nonatomic, copy, readonly) NSString *cancelLabel;
@property (nonatomic, copy, readonly) NSString *forgotLabel;
@property (nonatomic, copy, readonly) NSString *okLabel;

@end

/// Immutable configuration DTO for a SoftwareKeyboard callback error dialog.
@interface FujiKeyboardErrorRequest : NSObject

@property (nonatomic, readonly) uint64_t requestId;
@property (nonatomic, copy, readonly) NSString *message;

@end

/// Immutable Mii item displayed in the native MiiSelector sheet.
@interface FujiMiiEntry : NSObject

@property (nonatomic, readonly) NSInteger index;
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSString *author;
@property (nonatomic, readonly) BOOL isStandard;

@end

/// Immutable configuration DTO for a native MiiSelector prompt.
@interface FujiMiiSelectorRequest : NSObject

@property (nonatomic, readonly) uint64_t requestId;
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, readonly) BOOL enableCancelButton;
@property (nonatomic, readonly) NSInteger initialIndex;
@property (nonatomic, copy, readonly) NSArray<FujiMiiEntry *> *miis;

@end

/// Structured representation of a single 3DS control's keyboard and gamepad bindings.
@interface FujiControlBinding : NSObject

@property (nonatomic, copy, readonly) NSString *controlID;
@property (nonatomic, copy, readonly) NSString *displayName;
@property (nonatomic, copy, readonly) NSString *keyDisplayName;
@property (nonatomic, copy, readonly) NSString *gamepadDisplayName;
@property (nonatomic, readonly) uint16_t macKeyCode;

@end

/// Pure Objective-C singleton bridging Azahar Fuji's C++ core and Metal renderer to SwiftUI/AppKit.
@interface FujiCoreController : NSObject

+ (instancetype)sharedController;

/// Performs one-time process initialization (`LC_ALL=C`, user paths, logging, audio/Metal
/// defaults, `InputCommon::Init()`, default applets, and mic permission callback).
- (void)initializeCore;

/// Updates the active UI language code (`"de"` or `"en"`) used for core error descriptions.
- (void)setUILanguageCode:(NSString *)languageCode;

/// Scans ROM directories and optionally installed SDMC titles sequentially on a serial background
/// queue. Refuses/defers scanning while emulation is active because `Loader::GetLoader` touches
/// `Core::System::GetInstance()`. Completion is always invoked on the main queue.
- (void)scanDirectories:(NSArray<NSString *> *)directories
       includeInstalled:(BOOL)includeInstalled
             completion:(void (^)(NSArray<FujiGameMetadata *> *games))completion;

/// Extracts metadata for a single ROM path (falls back to filename if unreadable or busy).
- (FujiGameMetadata *)metadataForROMPath:(NSString *)path;

/// Captures the next rendered Metal frame and writes it as PNG to `url`.
/// Completion is always invoked on the main queue.
- (void)captureScreenshotToURL:(NSURL *)url
                    completion:(void (^)(BOOL success, NSError * _Nullable error))completion;

/// Loads the ROM at `path` bound to `metalLayer` and starts the dedicated emulation thread.
- (BOOL)startGameAtPath:(NSString *)path
             metalLayer:(CAMetalLayer *)metalLayer
             pixelWidth:(uint32_t)pixelWidth
            pixelHeight:(uint32_t)pixelHeight
           backingScale:(float)backingScale
                  error:(NSError *_Nullable *_Nullable)error;

/// Pauses or resumes the emulation loop.
- (void)updateSpeedOverride:(BOOL)active NS_SWIFT_NAME(updateSpeedOverride(_:));
- (void)setPaused:(BOOL)paused;

/// Requests clean shutdown and joins the emulation thread before returning. Must complete before
/// closing/deallocating the backing `NSWindow` or `CAMetalLayer`.
- (void)stopGameSync;

/// Stops any active emulation and shuts down InputCommon and logging on app termination.
- (void)shutdownApp;

/// Updates the framebuffer layout in physical pixels and notifies Metal if backing scale changed.
- (void)updateDrawableSizeWithPixelWidth:(uint32_t)pixelWidth
                             pixelHeight:(uint32_t)pixelHeight
                            backingScale:(float)backingScale;

/// Detaches the active `CAMetalLayer` pointer from `EmuWindow` safely.
- (void)detachSurface;

/// Touchscreen events in top-left physical framebuffer pixels.
- (void)touchBeganAtPixelX:(uint32_t)x pixelY:(uint32_t)y;
- (void)touchMovedAtPixelX:(uint32_t)x pixelY:(uint32_t)y;
- (void)touchEnded;

/// Keyboard input forwarding using macOS `NSEvent.keyCode` virtual key codes.
- (void)keyDownWithKeyCode:(uint16_t)macKeyCode;
- (void)keyUpWithKeyCode:(uint16_t)macKeyCode;

/// Samples `Core::System::GetAndResetPerfStats()` into cached FPS / emulation speed fields.
- (void)pollPerfStats;

/// Returns the last sampled game FPS (true unique rendered frames/sec when available).
- (double)currentFPS;
- (double)requestedSpeed;
- (void)refreshScreenGeometry;
- (void)setGuestInputEnabled:(BOOL)enabled;
- (double)currentFrameMilliseconds;
- (NSArray<NSNumber*>* _Nonnull)soraCacheStats:(uint64_t)title NS_SWIFT_NAME(soraCacheStats(_:));
- (void)clearSoraCache:(uint64_t)title NS_SWIFT_NAME(clearSoraCache(_:));
- (NSArray<NSDictionary<NSString*,NSString*>*>* _Nonnull)soraTextures;
- (NSData* _Nullable)soraTexturePNG:(NSString* _Nonnull)identifier NS_SWIFT_NAME(soraTexturePNG(_:));
- (void)refreshSoraPost:(float)split NS_SWIFT_NAME(refreshSoraPost(_:));
- (NSInteger)activeRenderer;

/// Returns the last sampled displayed FPS (includes interpolated frames when active).
- (double)currentDisplayedFPS;

/// Returns YES while MetalFX frame interpolation is actively generating midpoint frames.
- (BOOL)isFrameInterpolationActive;

/// Returns the last sampled emulation speed percentage (100.0 = 100%).
- (double)currentEmulationSpeed;

- (NSArray<NSString *> *)installCIAPaths:(NSArray<NSString *> *)paths german:(BOOL)german
    NS_SWIFT_NAME(installCIA(_:german:));
- (NSArray<NSString *> *)installCIAPaths:(NSArray<NSString *> *)paths german:(BOOL)german
                          expectedTitle:(uint64_t)expected NS_SWIFT_NAME(installCIA(_:german:expectedTitle:));
- (BOOL)supportsStates;
- (BOOL)isRunning;
- (BOOL)isPaused;

/// Input profile selection preferring native `GameController.framework` with optional SDL2 fallback.
- (BOOL)hasConnectedGamepad;
- (nullable NSString *)connectedGamepadName;
- (BOOL)connectedGamepadIsNative;
- (float)connectedGamepadBatteryLevel;
/// -1 = unknown, 0 = discharging, 1 = charging, 2 = full.
- (NSInteger)connectedGamepadBatteryState;
- (BOOL)connectedGamepadSupportsMotion;
- (BOOL)connectedGamepadSupportsTouchpad;
- (BOOL)connectedGamepadSupportsHaptics;
- (void)testConnectedGamepadHaptics;
@property (nonatomic) BOOL preferGamepadInput;

/// Structured 3DS control bindings and interactive keyboard/gamepad remapping.
- (NSArray<FujiControlBinding *> *)controlBindings;
- (void)setKeyboardKeyCode:(uint16_t)macKeyCode forControlID:(NSString *)controlID;
- (void)beginGamepadInputCapture;
- (BOOL)pollGamepadCaptureForControlID:(NSString *)controlID;
- (void)cancelGamepadInputCapture;
- (void)resetControlBindingsToDefaults;
- (NSInteger)copyFujiPreferences;
- (void)reloadControlBindings;
- (BOOL)stateHeaderMatches:(uint64_t)title slot:(NSInteger)slot NS_SWIFT_NAME(stateHeaderMatches(_:slot:));
- (BOOL)requestState:(NSInteger)slot load:(BOOL)load NS_SWIFT_NAME(requestState(_:load:));

/// Live macOS audio output device enumeration and active CoreAudio status.
- (BOOL)isInstallingContent;
- (NSArray<NSString *> *)availableAudioInputDevices;
- (NSArray<NSString *> *)availableAudioOutputDevices;
- (NSString *)activeAudioBackendDisplayName;
- (NSString *)activeAudioDeviceSummary;

/// Reads, applies, persists (via `NSUserDefaults`), and resets core settings.
- (FujiSettingsSnapshot *)currentSettingsSnapshot;
- (void)applySettingsSnapshot:(FujiSettingsSnapshot *)snapshot;
- (FujiSettingsSnapshot *)resetSettingsToDefaults;

/// Persistent 3DS console profile (`Service::CFG` NAND savegame & `Service::PTM` play coins).
- (NSArray<FujiCountryEntry *> *)availableCountries;
- (BOOL)isCountryCode:(NSInteger)countryCode validForRegion:(NSInteger)regionValue;
- (FujiSystemProfile *)currentSystemProfile;
- (BOOL)applySystemProfile:(FujiSystemProfile *)profile
                     error:(NSError *_Nullable *_Nullable)error;

/// Returns the active Azahar user directory (`~/Library/Application Support/Azahar/`).
- (nullable NSString *)defaultUserDirectoryPath;

/// Resolves per-title save/extdata/mods/custom-textures directories and Metal shader cache stats.
- (FujiGamePathsInfo *)pathsInfoForTitleID:(uint64_t)titleID extdataID:(uint64_t)extdataID;

/// Creates `path` on disk if `createIfMissing` is YES and reveals it in Finder.
- (BOOL)ensureAndRevealDirectoryAtPath:(NSString *)path createIfMissing:(BOOL)createIfMissing;

/// Deletes all Metal disk shader cache files for `titleID` (refuses while that title is running).
- (NSUInteger)clearMetalShaderCacheForTitleID:(uint64_t)titleID;

/// Reads, persists, checks, and clears per-game setting overrides keyed by 16-hex `titleID`.
- (FujiPerGameOverrides *)perGameOverridesForTitleID:(uint64_t)titleID;
- (void)savePerGameOverrides:(FujiPerGameOverrides *)overrides forTitleID:(uint64_t)titleID;
- (void)resetPerGameOverridesForTitleID:(uint64_t)titleID;
- (BOOL)hasPerGameOverridesForTitleID:(uint64_t)titleID;

/// Native 3DS applet request handlers (always invoked on the main queue).
@property (nonatomic, copy, nullable) void (^softwareKeyboardRequestHandler)(FujiKeyboardRequest *request);
@property (nonatomic, copy, nullable) void (^softwareKeyboardErrorHandler)(FujiKeyboardErrorRequest *request);
@property (nonatomic, copy, nullable) void (^miiSelectorRequestHandler)(FujiMiiSelectorRequest *request);

/// Synchronously validates software keyboard text against the active `Frontend::SoftwareKeyboard`
/// filters and `accept_mode`, returning a structured validation error code.
- (FujiKeyboardValidationError)validateSoftwareKeyboardInputCode:(NSString *)text
                                                       requestId:(uint64_t)requestId;

/// Submits the completed software keyboard result and unblocks the emulation thread.
- (void)submitSoftwareKeyboardRequestId:(uint64_t)requestId
                                   text:(NSString *)text
                                 button:(uint8_t)button;

/// Dismisses the active software keyboard callback error dialog and unblocks the emulation thread.
- (void)dismissSoftwareKeyboardErrorRequestId:(uint64_t)requestId;

/// Submits the MiiSelector choice and unblocks the emulation thread.
- (void)submitMiiSelectorRequestId:(uint64_t)requestId
                         cancelled:(BOOL)cancelled
                     selectedIndex:(NSInteger)selectedIndex;

@end

NS_ASSUME_NONNULL_END
