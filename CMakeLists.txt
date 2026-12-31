cmake_minimum_required(VERSION 3.13)

# Platform selection follows the CMake target. Never silently force a Windows
# cross compiler on macOS or Linux. An explicit Windows toolchain may still
# select a Windows MinGW archive.
if(CMAKE_HOST_APPLE AND NOT DEFINED CMAKE_OSX_DEPLOYMENT_TARGET)
    set(CMAKE_OSX_DEPLOYMENT_TARGET "11.0" CACHE STRING "Minimum macOS deployment target")
endif()
project(ege-demos LANGUAGES CXX)
include(cmake/EgeSDK.cmake)

file(GLOB DEMO_SRCS
    LIST_DIRECTORIES false
    CONFIGURE_DEPENDS
    "${CMAKE_CURRENT_SOURCE_DIR}/demo/*.cpp")

message(STATUS "DEMO_SRCS: ${DEMO_SRCS}")

add_custom_target(demos)

# These flags belonged to the historical SDK-owned demo targets. Preserve
# that scope; EGE::EGE must not impose them on independent consumers.
function(_ege_configure_msvc_demo target source_charset)
    if(MSVC)
        target_compile_options(${target} PRIVATE
            "/source-charset:${source_charset}"
            /MP
            "$<$<CONFIG:Debug>:/DDEBUG>"
            "$<$<CONFIG:Release>:/DNDEBUG>"
            "$<$<CONFIG:RelWithDebInfo>:/DNDEBUG>"
            "$<$<CONFIG:MinSizeRel>:/DNDEBUG>"
            "$<IF:$<CONFIG:Debug>,/MDd,/MD>")
    endif()
endfunction()

foreach(DEMO_SRC ${DEMO_SRCS})
    message(STATUS "DEMO_SRC: ${DEMO_SRC}")
    get_filename_component(DEMO_NAME ${DEMO_SRC} NAME_WE)
    if(DEMO_NAME STREQUAL "graph_star" AND NOT WIN32)
        continue()
    endif()
    add_executable(${DEMO_NAME} ${DEMO_SRC})
    target_link_libraries(${DEMO_NAME} PRIVATE EGE::EGE)
    # UTF-8 sources, historical Windows ANSI narrow-string execution encoding.
    _ege_configure_msvc_demo(${DEMO_NAME} utf-8)
    if(MSVC)
        # These imported examples explicitly select EGE_CODEPAGE_UTF8 and
        # pass narrow literals after that selection. Keep their encodings
        # aligned without modifying the verified core demo payload.
        if(DEMO_NAME STREQUAL "test_setviewport" OR DEMO_NAME STREQUAL "graph_mouseball")
            target_compile_options(${DEMO_NAME} PRIVATE /execution-charset:utf-8)
        endif()
    endif()
    if(WIN32 AND DEMO_NAME STREQUAL "game_cube_runner")
        target_compile_definitions(${DEMO_NAME} PRIVATE NOMINMAX)
    endif()
    if(DEMO_NAME MATCHES "^camera_")
        target_compile_definitions(${DEMO_NAME} PRIVATE EGE_ENABLE_CAMERA_CAPTURE=1)
        if(APPLE)
            target_link_options(${DEMO_NAME} PRIVATE
                "-sectcreate" "__TEXT" "__info_plist"
                "${CMAKE_CURRENT_SOURCE_DIR}/demo/macos-camera-info.plist")
        endif()
    endif()
    add_dependencies(demos ${DEMO_NAME})
endforeach()

if(WIN32 AND TARGET graph_rotateimage)
    target_sources(graph_rotateimage PRIVATE demo/egelogo.rc)
endif()

# Historical GMP fractal examples use direct Win32 SetWindowTextA and WinMain.
# Keep them for Windows when GMP is installed; they are not portable APIs.
option(EGE_BUILD_LEGACY_GMP_DEMOS "Build optional Win32-only GMP demos with a compatible static GMP toolchain" OFF)
if(WIN32 AND EGE_BUILD_LEGACY_GMP_DEMOS)
    message(STATUS "Finding GMP Library")
    include(CheckCXXSourceCompiles)
    set(CMAKE_REQUIRED_LIBRARIES gmpxx gmp)
    check_cxx_source_compiles("
    #include <gmpxx.h>
    int main() {
        mpz_class a;
        return 0;
    }
    " GMP_AVAILABLE)
    unset(CMAKE_REQUIRED_LIBRARIES)

    if(GMP_AVAILABLE)
        message(STATUS "GMP found")
        file(
            GLOB GMP_DEMO_SRCS
            LIST_DIRECTORIES false
            CONFIGURE_DEPENDS
            "${CMAKE_CURRENT_SOURCE_DIR}/demo/gmp-demo/*.cpp"
        )

        foreach(GMP_DEMO_SRC ${GMP_DEMO_SRCS})
            message(STATUS "GMP_DEMO_SRC: ${GMP_DEMO_SRC}")
            get_filename_component(DEMO_NAME ${GMP_DEMO_SRC} NAME_WE)
            add_executable(${DEMO_NAME} ${GMP_DEMO_SRC})
            target_link_libraries(${DEMO_NAME} PRIVATE gmpxx gmp EGE::EGE)
            # These three legacy demo sources retain their original GBK
            # bytes; decode them privately without changing execution ACP.
            _ege_configure_msvc_demo(${DEMO_NAME} .936)
            add_dependencies(demos ${DEMO_NAME})
        endforeach()
    else()
        message(STATUS "GMP not found")
    endif()
else()
    message(STATUS "Skipping optional legacy Win32-only GMP demos (EGE_BUILD_LEGACY_GMP_DEMOS must be enabled explicitly)")
endif()
