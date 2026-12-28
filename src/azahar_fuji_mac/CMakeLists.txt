# Copyright 2026 Citra Emulator Project / Azahar Emulator Project
# Licensed under GPLv2 or any later version
# Refer to the misc/licenses/gplv2.txt file included.

set(SORA_MACOS_MIN "15.0")
if(CMAKE_OSX_DEPLOYMENT_TARGET VERSION_GREATER SORA_MACOS_MIN)
    set(SORA_MACOS_MIN "${CMAKE_OSX_DEPLOYMENT_TARGET}")
endif()

# The top-level desktop target defaults to 13.4. Packaged libraries can require newer macOS.
foreach(lib IN ITEMS "${OPENSSL_SSL_LIBRARY}" "${OPENSSL_CRYPTO_LIBRARY}" "${MOLTENVK_LIBRARY}")
    if(EXISTS "${lib}" AND lib MATCHES "[.]dylib$")
        execute_process(COMMAND xcrun vtool -arch arm64 -show-build "${lib}"
                        OUTPUT_VARIABLE build_info ERROR_QUIET)
        if(build_info MATCHES "minos +([0-9.]+)")
            if(CMAKE_MATCH_1 VERSION_GREATER SORA_MACOS_MIN)
                set(SORA_MACOS_MIN "${CMAKE_MATCH_1}")
            endif()
        endif()
    endif()
endforeach()

set(FUJI_BRIDGE_MM_SRCS
    SoraTools.mm
    SoraEdge.mm
    FujiApplets.mm
    FujiBridge.mm
    FujiEmuWindow.mm
    FujiGameController.mm
    FujiLibraryScanner.mm
)

set_source_files_properties(${FUJI_BRIDGE_MM_SRCS} PROPERTIES
    COMPILE_FLAGS "-fobjc-arc"
    SKIP_PRECOMPILE_HEADERS ON
)

add_library(fuji_bridge STATIC EXCLUDE_FROM_ALL
    FujiApplets.h
    FujiBridge.h
    FujiBridgeInternal.h
    FujiEmuWindow.h
    FujiGameController.h
    ${FUJI_BRIDGE_MM_SRCS}
)

target_link_libraries(fuji_bridge PRIVATE
    citra_common
    citra_core
    video_core
    audio_core
    input_common
    Boost::boost
    Threads::Threads
    fmt
    ${PLATFORM_LIBRARIES}
)

if (ENABLE_SDL2)
    target_link_libraries(fuji_bridge PRIVATE SDL2::SDL2)
    target_compile_definitions(fuji_bridge PRIVATE HAVE_SDL2)
endif()

add_library(fuji_swift STATIC EXCLUDE_FROM_ALL
    Swift/AppletSheetsView.swift
    Swift/SoraLaunch.swift
    Swift/AzaharFujiApp.swift
    Swift/ControllerSettingsView.swift
    Swift/GameInspectorSheet.swift
    Swift/GameSessionStore.swift
    Swift/GameViewportView.swift
    Swift/LibraryView.swift
    Swift/LocalizationStore.swift
    Swift/MetalGameView.swift
    Swift/SettingsStore.swift
    Swift/SettingsView.swift
    Swift/ViewState.swift
    Swift/SoraPacksView.swift
    Swift/SoraContentView.swift
    Swift/SoraStates.swift
    Swift/SoraToolsView.swift
    Swift/SoraCommands.swift
    Swift/SoraSaveRecovery.swift
    Swift/SoraMigrationView.swift
    Swift/SoraGraphicsView.swift
    Swift/SoraPresetFiles.swift
    Swift/SoraDesign.swift
    Swift/SoraBasicGraphics.swift
    Swift/SoraGallery.swift
    Swift/SoraEnhancements.swift
    Swift/SoraShaderPreview.swift
    Swift/SoraCacheStatus.swift
    Swift/SoraTextureInspector.swift
)

set_target_properties(fuji_swift PROPERTIES
    INTERPROCEDURAL_OPTIMIZATION OFF
    Swift_LANGUAGE_VERSION 6
    Swift_MODULE_NAME "AzaharFuji"
)

target_compile_options(fuji_swift PRIVATE
    "$<$<COMPILE_LANGUAGE:Swift>:SHELL:-target ${CMAKE_SYSTEM_PROCESSOR}-apple-macosx${SORA_MACOS_MIN}>"
    "$<$<COMPILE_LANGUAGE:Swift>:SHELL:-import-objc-header \"${CMAKE_CURRENT_SOURCE_DIR}/FujiBridge.h\">"
    "$<$<COMPILE_LANGUAGE:Swift>:-I${CMAKE_CURRENT_SOURCE_DIR}>"
)

set(NATIVE_APP_ICON "${PROJECT_SOURCE_DIR}/dist/apple/sora.icns")
set_source_files_properties("${NATIVE_APP_ICON}" PROPERTIES
    MACOSX_PACKAGE_LOCATION "Resources"
)

add_executable(azahar_fuji_native MACOSX_BUNDLE
    FujiEntryPlaceholder.cpp
    "${NATIVE_APP_ICON}"
)

set(sora_shader_dir "${PROJECT_SOURCE_DIR}/src/video_core/host_shaders")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
             "${sora_shader_dir}/sora_aa.metal" "${sora_shader_dir}/sora_post.metal")
file(READ "${sora_shader_dir}/sora_aa.metal" sora_aa)
file(READ "${sora_shader_dir}/sora_post.metal" sora_post)
set(preview_source "${CMAKE_CURRENT_BINARY_DIR}/SoraPreview.txt")
file(GENERATE OUTPUT "${preview_source}" CONTENT "#include <metal_stdlib>\nusing namespace metal;\n${sora_aa}\n${sora_post}")
set_source_files_properties("${preview_source}" PROPERTIES MACOSX_PACKAGE_LOCATION "Resources")
target_sources(azahar_fuji_native PRIVATE "${preview_source}")
set(sora_notices
    "${PROJECT_SOURCE_DIR}/LICENSE"
    "${PROJECT_SOURCE_DIR}/THIRD_PARTY_NOTICES.md"
    "${PROJECT_SOURCE_DIR}/misc/licenses/gplv2.txt")
function(sora_license path name)
    if(EXISTS "${path}")
        configure_file("${path}" "${CMAKE_CURRENT_BINARY_DIR}/${name}.txt" COPYONLY)
        list(APPEND sora_notices "${CMAKE_CURRENT_BINARY_DIR}/${name}.txt")
        set(sora_notices "${sora_notices}" PARENT_SCOPE)
    endif()
endfunction()
sora_license("${CMAKE_BINARY_DIR}/externals/MoltenVK/LICENSE" MoltenVK)
sora_license("${PROJECT_SOURCE_DIR}/docs/SCALEFX.md" ScaleFX)
sora_license("${PROJECT_SOURCE_DIR}/docs/XBRZ.md" xBRZ)
sora_license("${PROJECT_SOURCE_DIR}/src/video_core/host_shaders/sora_aa.metal" CAS-FXAA)
sora_license("${PROJECT_SOURCE_DIR}/src/video_core/host_shaders/metal_filter.metal" Anime4K)
sora_license("${PROJECT_SOURCE_DIR}/src/video_core/host_shaders/sora_neural.metal" Anime4K-CNN)
if(OPENSSL_ROOT_DIR)
    sora_license("${OPENSSL_ROOT_DIR}/LICENSE.txt" OpenSSL)
endif()
set_source_files_properties(${sora_notices} PROPERTIES MACOSX_PACKAGE_LOCATION "Resources/Licenses")
target_sources(azahar_fuji_native PRIVATE ${sora_notices})

foreach(lang en de)
    set(file "${CMAKE_CURRENT_SOURCE_DIR}/${lang}.lproj/Sora.strings")
    set_source_files_properties("${file}" PROPERTIES MACOSX_PACKAGE_LOCATION "Resources/${lang}.lproj")
    target_sources(azahar_fuji_native PRIVATE "${file}")
endforeach()

include(GenerateBuildInfo)
set(SRC_DIR "${PROJECT_SOURCE_DIR}")
generate_build_info()

set_target_properties(azahar_fuji_native PROPERTIES
    OUTPUT_NAME "SORA"
    MACOSX_BUNDLE TRUE
    MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/Info.plist.in"
    MACOSX_BUNDLE_BUNDLE_NAME "SORA"
    MACOSX_BUNDLE_GUI_IDENTIFIER "com.kocunu.sora"
    MACOSX_BUNDLE_BUNDLE_VERSION "16"
    MACOSX_BUNDLE_SHORT_VERSION_STRING "0.5.2"
    MACOSX_BUNDLE_LONG_VERSION_STRING "0.5.2"
    MACOSX_BUNDLE_INFO_STRING "SORA 0.5.2"
    MACOSX_BUNDLE_COPYRIGHT "Copyright © Azahar Fuji / Azahar / Citra Contributors (GPLv3+)"
    MACOSX_BUNDLE_ICON_FILE "sora.icns"
    INTERPROCEDURAL_OPTIMIZATION OFF
    SKIP_PRECOMPILE_HEADERS ON
    LINKER_LANGUAGE CXX
    BUILD_WITH_INSTALL_RPATH ON
    INSTALL_RPATH "@executable_path/../Frameworks"
)

target_compile_options(azahar_fuji_native PRIVATE
    "$<$<COMPILE_LANGUAGE:C,CXX,OBJC,OBJCXX>:-mmacosx-version-min=${SORA_MACOS_MIN}>"
)
target_link_options(azahar_fuji_native PRIVATE "-mmacosx-version-min=${SORA_MACOS_MIN}")

execute_process(
    COMMAND xcrun --show-sdk-path
    OUTPUT_VARIABLE _azahar_macos_sdk_path
    OUTPUT_STRIP_TRAILING_WHITESPACE
)
if (_azahar_macos_sdk_path AND EXISTS "${_azahar_macos_sdk_path}/usr/lib/swift")
    target_link_directories(azahar_fuji_native PRIVATE "${_azahar_macos_sdk_path}/usr/lib/swift")
endif()
if (EXISTS "/usr/lib/swift")
    target_link_directories(azahar_fuji_native PRIVATE "/usr/lib/swift")
endif()

target_link_libraries(azahar_fuji_native PRIVATE
    "-Wl,-force_load,$<TARGET_FILE:fuji_swift>"
    fuji_swift
    fuji_bridge
    "-framework AppKit"
    "-framework SwiftUI"
    "-framework QuartzCore"
    "-framework UniformTypeIdentifiers"
    "-framework Metal"
    "-framework MetalKit"
    "-framework GameController"
    "-framework IOKit"
    "-framework CoreHaptics"
)

set(_native_extra_lib_dirs "")
if (MOLTENVK_LIBRARY)
    get_filename_component(_mvk_dir "${MOLTENVK_LIBRARY}" DIRECTORY)
    list(APPEND _native_extra_lib_dirs "${_mvk_dir}")
endif()

add_custom_command(TARGET azahar_fuji_native POST_BUILD
    COMMAND ${CMAKE_COMMAND}
        "-DAPP_BUNDLE=$<TARGET_BUNDLE_DIR:azahar_fuji_native>"
        "-DDEST_BUNDLE=${CMAKE_BINARY_DIR}/bundle/SORA.app"
        "-DEXEC_NAME=SORA"
        "-DMOLTENVK_LIBRARY=${MOLTENVK_LIBRARY}"
        "-DEXTRA_LIB_DIRS=${_native_extra_lib_dirs}"
        -P "${CMAKE_CURRENT_SOURCE_DIR}/BundleNativeApp.cmake"
    COMMENT "Bundling dynamic libraries and signing SORA.app"
    VERBATIM
)
