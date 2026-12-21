# Native UIKit frontend. The core and its plugins use the same Mupen64Plus ABI
# as the desktop builds, but ship as signed, flat iOS frameworks.
cmake_minimum_required(VERSION 3.25)
enable_language(OBJCXX)
include(FetchContent)
find_package(ZLIB REQUIRED)
find_program(RMG_GNU_MAKE make REQUIRED)

set(THIRD_PARTY "${CMAKE_SOURCE_DIR}/Source/3rdParty")
set(M64P "${THIRD_PARTY}/mupen64plus-core")
set(MINIZIP "${M64P}/subprojects/minizip")
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(SDL_SHARED ON CACHE BOOL "" FORCE)
set(SDL_STATIC OFF CACHE BOOL "" FORCE)
set(SDL_FRAMEWORK ON CACHE BOOL "" FORCE)
set(SDL_TEST_LIBRARY OFF CACHE BOOL "" FORCE)
set(SDL_INSTALL OFF CACHE BOOL "" FORCE)
set(PNG_SHARED OFF CACHE BOOL "" FORCE)
set(PNG_STATIC ON CACHE BOOL "" FORCE)
set(PNG_TESTS OFF CACHE BOOL "" FORCE)
set(PNG_TOOLS OFF CACHE BOOL "" FORCE)
set(NO_SERVER ON CACHE BOOL "" FORCE)
set(NO_TESTS ON CACHE BOOL "" FORCE)
FetchContent_Declare(sdl3 GIT_REPOSITORY https://github.com/libsdl-org/SDL.git
    GIT_TAG release-3.2.28 GIT_SHALLOW TRUE)
FetchContent_Declare(libpng GIT_REPOSITORY https://github.com/pnggroup/libpng.git
    GIT_TAG v1.6.55 GIT_SHALLOW TRUE)
FetchContent_MakeAvailable(sdl3 libpng)

add_subdirectory("${THIRD_PARTY}/libjuice" "${CMAKE_CURRENT_BINARY_DIR}/libjuice" EXCLUDE_FROM_ALL)
add_subdirectory("${THIRD_PARTY}/lzma" "${CMAKE_CURRENT_BINARY_DIR}/lzma")
add_subdirectory(../n02 n02)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "Build GekkoNet as a static library" FORCE)
set(BUILD_DOCS OFF CACHE BOOL "Disable GekkoNet docs" FORCE)
set(NO_ASIO_BUILD OFF CACHE BOOL "Build GekkoNet with ASIO networking" FORCE)
add_subdirectory("${CMAKE_SOURCE_DIR}/GekkoNet-main/GekkoLib" "${CMAKE_CURRENT_BINARY_DIR}/GekkoNet")

add_library(rmg_ios_minizip STATIC "${MINIZIP}/ioapi.c" "${MINIZIP}/unzip.c" "${MINIZIP}/zip.c")
target_compile_definitions(rmg_ios_minizip PRIVATE NOCRYPT NOUNCRYPT)
target_include_directories(rmg_ios_minizip PUBLIC "${MINIZIP}")
target_link_libraries(rmg_ios_minizip PUBLIC ZLIB::ZLIB)

add_library(rmg_ios_sdlnet STATIC "${THIRD_PARTY}/SDL_net/src/SDL_net.c")
target_include_directories(rmg_ios_sdlnet PRIVATE "${THIRD_PARTY}/SDL_net/include")
target_link_libraries(rmg_ios_sdlnet PRIVATE SDL3::SDL3)

add_compile_definitions(RMGK_IOS)
set(RMGK_IOS_MINIZIP_TARGET rmg_ios_minizip)
add_subdirectory(../RMG-Core core-frontend)

function(rmg_ios_make_plugin name source source_suffix)
    set(directory "${CMAKE_CURRENT_BINARY_DIR}/${name}")
    file(MAKE_DIRECTORY "${directory}")
    file(RELATIVE_PATH sources "${directory}" "${source}/${source_suffix}")
    file(RELATIVE_PATH subprojects "${directory}" "${source}/subprojects")
    set(binary "${directory}/${name}.dylib")
    set(link_flags "-dynamiclib -Wl,-install_name,@rpath/${name}.framework/${name}")
    if (name STREQUAL "libmupen64plus")
        string(APPEND link_flags " -framework CoreFoundation")
    endif()
    add_custom_target("${name}-binary"
        COMMAND "${RMG_GNU_MAKE}" -j2 -f "${source}/projects/unix/Makefile" all
            SRCDIR=${sources} SUBDIR=${subprojects} APIDIR=${M64P}/src/api
            UNAME=Darwin HOST_CPU=aarch64 NO_ASM=1 IOS=1
            "CC=${CMAKE_C_COMPILER}" "CXX=${CMAKE_CXX_COMPILER}"
            "TARGET_ARCH=-arch arm64 -isysroot ${RMG_IOS_SDK_PATH} ${RMG_IOS_MIN_FLAG}"
            "TARGET=${binary}" POSTFIX= OPTFLAGS=-O2 "LDFLAGS=${link_flags}"
            ${ARGN}
        BYPRODUCTS "${binary}"
        WORKING_DIRECTORY "${directory}"
        VERBATIM)
    set("${name}_BINARY" "${binary}" PARENT_SCOPE)
endfunction()

string(TOLOWER "${CMAKE_OSX_SYSROOT}" rmg_ios_sysroot)
if (rmg_ios_sysroot MATCHES "simulator")
    set(RMG_IOS_SDK iphonesimulator)
    set(RMG_IOS_MIN_FLAG "-mios-simulator-version-min=${CMAKE_OSX_DEPLOYMENT_TARGET}")
else()
    set(RMG_IOS_SDK iphoneos)
    set(RMG_IOS_MIN_FLAG "-miphoneos-version-min=${CMAKE_OSX_DEPLOYMENT_TARGET}")
endif()
execute_process(COMMAND xcrun --sdk "${RMG_IOS_SDK}" --show-sdk-path
    OUTPUT_VARIABLE RMG_IOS_SDK_PATH OUTPUT_STRIP_TRAILING_WHITESPACE
    COMMAND_ERROR_IS_FATAL ANY)
get_target_property(png_includes png_static BINARY_DIR)

rmg_ios_make_plugin(libmupen64plus "${M64P}" src
    OSD=0 NEW_DYNAREC=0 KEYBINDINGS=0 ACCURATE_FPU=1 VULKAN=0 NETPLAY=1
    USE_GLES=1 "GLES_LIB=-framework OpenGLES" PKG_CONFIG=false
    "SDL_CFLAGS=-DUSE_SDL3 -I${sdl3_SOURCE_DIR}/include"
    "SDL_LDLIBS=-F$<TARGET_BUNDLE_DIR:SDL3-shared>/.. -framework SDL3"
    "SDLNET_CFLAGS=-DUSE_SDL3NET -I${THIRD_PARTY}/SDL_net/include"
    "SDLNET_LDLIBS=$<TARGET_FILE:rmg_ios_sdlnet>"
    "LIBPNG_CFLAGS=-I${libpng_SOURCE_DIR} -I${png_includes}"
    "LIBPNG_LDLIBS=$<TARGET_FILE:png_static> -lz")
add_dependencies(libmupen64plus-binary rmg_ios_sdlnet SDL3-shared png_static)
rmg_ios_make_plugin(mupen64plus-rsp-hle "${THIRD_PARTY}/mupen64plus-rsp-hle" src)
rmg_ios_make_plugin(mupen64plus-rsp-cxd4 "${THIRD_PARTY}/mupen64plus-rsp-cxd4" .)

set(MUPENPLUSAPI ON CACHE BOOL "" FORCE)
set(MUPENPLUSAPI_GLIDENUI OFF CACHE BOOL "" FORCE)
set(USE_IPO OFF CACHE BOOL "" FORCE)
set(NOHQ ON)
set(NO_OSD ON CACHE BOOL "" FORCE)
add_subdirectory("${THIRD_PARTY}/mupen64plus-video-GLideN64/src" "${CMAKE_CURRENT_BINARY_DIR}/gliden64")

function(rmg_ios_framework target)
    set_target_properties("${target}" PROPERTIES
        FRAMEWORK YES
        MACOSX_FRAMEWORK_IDENTIFIER "com.rmgk.${target}"
        XCODE_ATTRIBUTE_SKIP_INSTALL YES)
endfunction()
rmg_ios_framework(mupen64plus-video-GLideN64)

add_library(RMG-Input SHARED Input.cpp)
add_library(RMG-Audio SHARED Audio.cpp)
foreach(target RMG-Input RMG-Audio)
    rmg_ios_framework("${target}")
    target_include_directories("${target}" PRIVATE "${M64P}/src/api")
    target_link_libraries("${target}" PRIVATE SDL3::SDL3)
    target_compile_features("${target}" PRIVATE cxx_std_17)
endforeach()

set(resources
    "${M64P}/data/mupen64plus.ini"
    "${THIRD_PARTY}/SDL_GameControllerDB/gamecontrollerdb.txt"
    "${THIRD_PARTY}/mupen64plus-video-GLideN64/ini/GLideN64.custom.ini")
set_source_files_properties(${resources} PROPERTIES MACOSX_PACKAGE_LOCATION Resources/Data)
set(ios_assets "${CMAKE_CURRENT_SOURCE_DIR}/Assets.xcassets")
set_source_files_properties("${ios_assets}" PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
add_executable(RMG-K-iOS MACOSX_BUNDLE MobileApp.mm MobileVideo.mm MobileLobby.mm PickerCompatibility.mm MobileReplay.cpp MobileReplayViews.mm MobileSpectate.cpp KailleraServers.mm KailleraDirectory.cpp KailleraRooms.cpp KailleraRoomViews.mm PeerTraversal.cpp LobbyManifest.cpp LobbySync.cpp ${resources} "${ios_assets}")
target_compile_features(RMG-K-iOS PRIVATE cxx_std_20)
target_compile_options(RMG-K-iOS PRIVATE -fobjc-arc)
target_include_directories(RMG-K-iOS PRIVATE "${CMAKE_SOURCE_DIR}/Source")
target_link_libraries(RMG-K-iOS PRIVATE RMG-Core SDL3::SDL3 ZLIB::ZLIB
    "-framework UIKit" "-framework UniformTypeIdentifiers" "-framework OpenGLES" "-framework QuartzCore")
set_target_properties(RMG-K-iOS PROPERTIES
    OBJCXX_STANDARD 20
    OBJCXX_STANDARD_REQUIRED YES
    MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/Info.plist.in"
    MACOSX_BUNDLE_GUI_IDENTIFIER com.rmgk.emulator.ios
    MACOSX_BUNDLE_BUNDLE_VERSION "${RMG_BUNDLE_VERSION}"
    MACOSX_BUNDLE_SHORT_VERSION_STRING "${RMG_BUNDLE_VERSION}"
    XCODE_GENERATE_SCHEME YES
    XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "1,2"
    XCODE_ATTRIBUTE_ASSETCATALOG_COMPILER_APPICON_NAME AppIcon
    XCODE_ATTRIBUTE_LD_RUNPATH_SEARCH_PATHS "$(inherited) @executable_path/Frameworks"
    XCODE_EMBED_FRAMEWORKS "SDL3-shared;RMG-Input;RMG-Audio;mupen64plus-video-GLideN64"
    XCODE_EMBED_FRAMEWORKS_REMOVE_HEADERS_ON_COPY YES
    XCODE_EMBED_FRAMEWORKS_CODE_SIGN_ON_COPY YES)
add_dependencies(RMG-K-iOS RMG-Audio RMG-Input mupen64plus-video-GLideN64
    libmupen64plus-binary mupen64plus-rsp-hle-binary mupen64plus-rsp-cxd4-binary)

# Make projects produce ordinary dylibs. Turn them into iOS frameworks before
# Xcode's final app signing step; simulator builds can skip code signing.
foreach(name libmupen64plus mupen64plus-rsp-hle mupen64plus-rsp-cxd4)
    add_custom_command(TARGET RMG-K-iOS POST_BUILD
        COMMAND /bin/bash "${CMAKE_CURRENT_SOURCE_DIR}/EmbedFramework.sh"
            "${${name}_BINARY}" "${name}"
        VERBATIM)
endforeach()
