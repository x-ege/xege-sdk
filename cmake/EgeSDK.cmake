# Import XEGE from a verified SDK tree. Include after project(... LANGUAGES CXX).
if(TARGET EGE::EGE)
    return()
endif()
get_filename_component(_ege_sdk_dir "${CMAKE_CURRENT_LIST_DIR}/.." ABSOLUTE)
add_library(ege-sdk INTERFACE)
add_library(EGE::EGE ALIAS ege-sdk)
target_include_directories(ege-sdk INTERFACE "${_ege_sdk_dir}/include")
target_compile_features(ege-sdk INTERFACE cxx_std_17)

function(_ege_sdk_require path)
    if(NOT EXISTS "${path}")
        message(FATAL_ERROR "Missing XEGE SDK artifact: ${path}. Import the verified 27.01.0 native SDK before building.")
    endif()
endfunction()

if(WIN32)
    if(MSVC)
        # The current prebuilt libraries are built with the final VS2019 v142
        # compiler/linker (14.29). Microsoft requires a linker at least as
        # recent as the newest input binary; earlier v141 and v142 cannot be
        # treated as verified compatible just because the VS IDE is installed.
        if(MSVC_VERSION LESS 1929)
            message(FATAL_ERROR "XEGE 27.01 prebuilt MSVC SDK requires v142 14.29+ (VS2019 16.11 / MSVC 19.29 or newer); use the separately published 25.11 SDK for older toolchains.")
        endif()
        function(_ege_sdk_check_msvc_version version)
            if(version VERSION_LESS "14.29" OR
               (version MATCHES "^[0-9]+\\.[0-9]+\\.[0-9]+"
                AND version VERSION_LESS "14.29.30133"))
                message(FATAL_ERROR "XEGE 27.01 requires MSVC linker/toolset 14.29.30133 or newer.")
            endif()
        endfunction()
        if(CMAKE_VS_PLATFORM_TOOLSET_VERSION)
            _ege_sdk_check_msvc_version("${CMAKE_VS_PLATFORM_TOOLSET_VERSION}")
        endif()
        # Modern CMake exposes actual linker metadata. Older versions or
        # abbreviated values require checking the selected Microsoft link.exe.
        set(_ege_link_version "")
        if(CMAKE_CXX_COMPILER_LINKER_ID STREQUAL "MSVC" AND
           CMAKE_CXX_COMPILER_LINKER_VERSION MATCHES "^[0-9]+\\.[0-9]+\\.[0-9]+")
            set(_ege_link_version "${CMAKE_CXX_COMPILER_LINKER_VERSION}")
        elseif(CMAKE_LINKER MATCHES "[Ll][Ii][Nn][Kk]\\.[Ee][Xx][Ee]$")
            execute_process(COMMAND "${CMAKE_LINKER}" /?
                OUTPUT_VARIABLE _ege_link_help ERROR_VARIABLE _ege_link_error)
            string(REGEX MATCH "[0-9]+\\.[0-9]+\\.[0-9]+(\\.[0-9]+)?"
                _ege_link_version "${_ege_link_help}\n${_ege_link_error}")
        endif()
        if(NOT _ege_link_version)
            message(FATAL_ERROR "Cannot verify actual Microsoft linker version: XEGE 27.01 requires linker 14.29.30133 or newer.")
        endif()
        _ege_sdk_check_msvc_version("${_ege_link_version}")
        if(CMAKE_SIZEOF_VOID_P EQUAL 8)
            set(_ege_arch x64)
        elseif(CMAKE_SIZEOF_VOID_P EQUAL 4)
            set(_ege_arch x86)
        else()
            message(FATAL_ERROR "Unsupported MSVC architecture")
        endif()
        if(CMAKE_GENERATOR_PLATFORM MATCHES "^[Aa][Rr][Mm]" OR
           CMAKE_VS_PLATFORM_NAME MATCHES "^[Aa][Rr][Mm]" OR
           CMAKE_CXX_COMPILER_ARCHITECTURE_ID MATCHES "^[Aa][Rr][Mm]")
            message(FATAL_ERROR "No Windows ARM static library in this SDK")
        endif()
        set(_ege_libdir "${_ege_sdk_dir}/lib/msvc/${_ege_arch}")
        _ege_sdk_require("${_ege_libdir}/graphics.lib")
        _ege_sdk_require("${_ege_libdir}/graphicsd.lib")
        # ege.h uses #pragma comment(lib, ...) based on _DEBUG.
        target_link_directories(ege-sdk INTERFACE "${_ege_libdir}")
        target_link_libraries(ege-sdk INTERFACE "$<$<CONFIG:Debug>:graphicsd>" "$<$<NOT:$<CONFIG:Debug>>:graphics>")
        # Source and execution encodings are chosen by the consumer.
        target_compile_options(ege-sdk INTERFACE /D__STDC_LIMIT_MACROS /D_USE_MATH_DEFINES)
        if(MSVC_VERSION GREATER_EQUAL 1914)
            target_compile_options(ege-sdk INTERFACE /Zc:__cplusplus)
        endif()
        # The SDK is compiled for the DLL CRT; don't change consumer runtime
        # flags silently. CMake defaults to /MD and /MDd.
    elseif(MINGW)
        if(NOT CMAKE_SIZEOF_VOID_P EQUAL 8)
            message(FATAL_ERROR "This SDK has no verified 32-bit MinGW library. Build from source.")
        endif()
        set(EGE_MINGW_VARIANT "mingw64" CACHE STRING "Windows MinGW library variant (mingw64, redpanda, clion, codeblocks, mingw-w64-debian)")
        set_property(CACHE EGE_MINGW_VARIANT PROPERTY STRINGS mingw64 redpanda clion codeblocks mingw-w64-debian)
        if(NOT EGE_MINGW_VARIANT MATCHES "^(mingw64|redpanda|clion|codeblocks|mingw-w64-debian)$")
            message(FATAL_ERROR "Unsupported EGE_MINGW_VARIANT: ${EGE_MINGW_VARIANT}")
        endif()
        # Cross-compiled Windows libraries are only verified using the explicit
        # Linux/MinGW toolchain; macOS host and target are normally native.
        if(CMAKE_CROSSCOMPILING AND CMAKE_HOST_APPLE)
            message(FATAL_ERROR "macOS-hosted Windows MinGW prebuilt lane is retired; use native AppleClang or an independently built Windows SDK.")
        elseif(CMAKE_CROSSCOMPILING AND CMAKE_HOST_SYSTEM_NAME STREQUAL "Linux" AND NOT EGE_MINGW_VARIANT STREQUAL "mingw-w64-debian")
            message(FATAL_ERROR "Linux-to-Windows cross-build requires explicit matching mingw-w64-debian variant.")
        endif()
        # Verify the actual compiler profile before selecting a prebuilt C++
        # archive. A similar IDE name or GCC major is not an ABI assertion.
        set(_ege_profile_dir "${_ege_sdk_dir}/lib/${EGE_MINGW_VARIANT}")
        foreach(_field compiler-version compiler-target thread-model crt exception-model)
            _ege_sdk_require("${_ege_profile_dir}/${_field}.txt")
            file(READ "${_ege_profile_dir}/${_field}.txt" _expected_${_field})
            string(STRIP "${_expected_${_field}}" _expected_${_field})
        endforeach()
        execute_process(COMMAND "${CMAKE_CXX_COMPILER}" -dumpfullversion -dumpversion
            OUTPUT_VARIABLE _actual_version OUTPUT_STRIP_TRAILING_WHITESPACE RESULT_VARIABLE _version_status)
        execute_process(COMMAND "${CMAKE_CXX_COMPILER}" -dumpmachine
            OUTPUT_VARIABLE _actual_target OUTPUT_STRIP_TRAILING_WHITESPACE RESULT_VARIABLE _target_status)
        execute_process(COMMAND "${CMAKE_COMMAND}" -E env LC_ALL=C "${CMAKE_CXX_COMPILER}" -v
            ERROR_VARIABLE _actual_verbose OUTPUT_VARIABLE _actual_verbose_out RESULT_VARIABLE _verbose_status)
        string(REGEX MATCH "Thread model:[ \t]*([^\r\n]+)" _thread_match "${_actual_verbose}\n${_actual_verbose_out}")
        string(STRIP "${CMAKE_MATCH_1}" _actual_thread)
        string(TOLOWER "${_actual_thread}" _actual_thread)
        string(TOLOWER "${_actual_target}" _actual_target)
        # Probe built-in and MinGW runtime header macros, not host OS identity.
        set(_probe "${CMAKE_CURRENT_BINARY_DIR}/CMakeFiles/ege-mingw-profile.cpp")
        file(WRITE "${_probe}" "#include <_mingw.h>\n")
        execute_process(COMMAND "${CMAKE_CXX_COMPILER}" -dM -E -x c++ "${_probe}"
            OUTPUT_VARIABLE _actual_macros RESULT_VARIABLE _macro_status)
        set(_actual_crt msvcrt)
        if(_actual_macros MATCHES "(^|\n)#define[ \t]+_UCRT([ \t]|\r|\n)")
            set(_actual_crt ucrt)
        endif()
        set(_actual_exception unknown)
        if(_actual_macros MATCHES "(^|\n)#define[ \t]+__SEH__([ \t]|\r|\n)")
            set(_actual_exception seh)
        elseif(_actual_macros MATCHES "(^|\n)#define[ \t]+__USING_SJLJ_EXCEPTIONS__([ \t]|\r|\n)")
            set(_actual_exception sjlj)
        elseif(_actual_macros MATCHES "(^|\n)#define[ \t]+__USING_DW2_EXCEPTIONS__([ \t]|\r|\n)")
            set(_actual_exception dwarf)
        endif()
        if(NOT _version_status EQUAL 0 OR NOT _target_status EQUAL 0 OR
           NOT _verbose_status EQUAL 0 OR NOT _macro_status EQUAL 0 OR
           NOT "${_actual_version}" STREQUAL "${_expected_compiler-version}" OR
           NOT "${_actual_target}" STREQUAL "${_expected_compiler-target}" OR
           NOT "${_actual_thread}" STREQUAL "${_expected_thread-model}" OR
           NOT "${_actual_crt}" STREQUAL "${_expected_crt}" OR
           NOT "${_actual_exception}" STREQUAL "${_expected_exception-model}")
            message(FATAL_ERROR "XEGE MinGW profile mismatch for ${EGE_MINGW_VARIANT}: expected ${_expected_compiler-version}/${_expected_compiler-target}/${_expected_thread-model}/${_expected_crt}/${_expected_exception-model}; actual ${_actual_version}/${_actual_target}/${_actual_thread}/${_actual_crt}/${_actual_exception}. Select the exact matching variant or build XEGE from source.")
        endif()
        set(_ege_archive "${_ege_sdk_dir}/lib/${EGE_MINGW_VARIANT}/libgraphics.a")
        _ege_sdk_require("${_ege_archive}")
        target_link_libraries(ege-sdk INTERFACE "${_ege_archive}")
        target_compile_definitions(ege-sdk INTERFACE _FORTIFY_SOURCE=0)
        target_link_options(ege-sdk INTERFACE -mwindows -static -static-libgcc -static-libstdc++)
    else()
        message(FATAL_ERROR "Unsupported Windows compiler: ${CMAKE_CXX_COMPILER_ID}")
    endif()
    target_link_libraries(ege-sdk INTERFACE gdiplus gdi32 imm32 msimg32 ole32 oleaut32 winmm uuid mf mfplat mfreadwrite mfuuid shlwapi propsys)
elseif(APPLE)
    set(_ege_archive "${_ege_sdk_dir}/lib/macOS/libgraphics.a")
    _ege_sdk_require("${_ege_archive}")
    if(CMAKE_OSX_DEPLOYMENT_TARGET VERSION_LESS "11.0" AND NOT "${CMAKE_OSX_DEPLOYMENT_TARGET}" STREQUAL "")
        message(FATAL_ERROR "XEGE requires macOS 11.0 or later")
    endif()
    target_link_libraries(ege-sdk INTERFACE "${_ege_archive}")
    foreach(_framework AppKit CoreGraphics CoreText ImageIO Foundation AVFoundation CoreVideo CoreMedia Accelerate AVFAudio AudioToolbox)
        find_library(EGE_SDK_${_framework}_FRAMEWORK NAMES ${_framework})
        if(NOT EGE_SDK_${_framework}_FRAMEWORK)
            message(FATAL_ERROR "Required macOS framework ${_framework} was not found")
        endif()
        target_link_libraries(ege-sdk INTERFACE "${EGE_SDK_${_framework}_FRAMEWORK}")
    endforeach()
elseif(CMAKE_SYSTEM_NAME STREQUAL "Linux")
    if(CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86_64|amd64|AMD64)$")
        set(_ege_arch x86_64)
    else()
        message(FATAL_ERROR "No prebuilt Linux SDK for ${CMAKE_SYSTEM_PROCESSOR}; build XEGE from source.")
    endif()
    set(_ege_archive "${_ege_sdk_dir}/lib/linux/${_ege_arch}/libgraphics.a")
    _ege_sdk_require("${_ege_archive}")
    find_package(PkgConfig REQUIRED)
    pkg_check_modules(EGE_SDK_CAIRO REQUIRED IMPORTED_TARGET GLOBAL cairo)
    pkg_check_modules(EGE_SDK_X11 REQUIRED IMPORTED_TARGET GLOBAL x11)
    find_package(Threads REQUIRED)
    target_link_libraries(ege-sdk INTERFACE "${_ege_archive}" PkgConfig::EGE_SDK_CAIRO PkgConfig::EGE_SDK_X11 Threads::Threads)
else()
    message(FATAL_ERROR "Unsupported XEGE SDK platform: ${CMAKE_SYSTEM_NAME}")
endif()
