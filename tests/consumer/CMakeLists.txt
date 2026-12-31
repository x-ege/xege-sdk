cmake_minimum_required(VERSION 3.13)
if(CMAKE_HOST_APPLE AND NOT DEFINED CMAKE_OSX_DEPLOYMENT_TARGET)
    set(CMAKE_OSX_DEPLOYMENT_TARGET "11.0")
endif()
project(sdk_consumer LANGUAGES CXX)
set(EGE_SDK_ROOT "${CMAKE_CURRENT_LIST_DIR}/../.." CACHE PATH "Extracted EGE SDK root")
include("${EGE_SDK_ROOT}/cmake/EgeSDK.cmake")
add_executable(sdk_smoke main.cpp)
target_link_libraries(sdk_smoke PRIVATE EGE::EGE)
enable_testing()
add_test(NAME sdk-pixel-smoke COMMAND sdk_smoke)
set_tests_properties(sdk-pixel-smoke PROPERTIES ENVIRONMENT "EGE_HEADLESS=1")

add_executable(sdk_random_contract random.cpp)
target_link_libraries(sdk_random_contract PRIVATE EGE::EGE)
add_test(NAME sdk-random-contract COMMAND sdk_random_contract)
set_tests_properties(sdk-random-contract PROPERTIES ENVIRONMENT "EGE_HEADLESS=1")

# Exact core public-API regressions, linked against the packaged prebuilt
# library rather than the core source tree.
add_executable(sdk_wide_format_contract wide_format_contract_test.cpp)
target_link_libraries(sdk_wide_format_contract PRIVATE EGE::EGE)
if(MSVC)
    target_compile_options(sdk_wide_format_contract PRIVATE /source-charset:utf-8)
endif()
add_test(NAME sdk-wide-format-contract COMMAND sdk_wide_format_contract)
set_tests_properties(sdk-wide-format-contract PROPERTIES ENVIRONMENT "EGE_HEADLESS=1")

if(APPLE OR (CMAKE_SYSTEM_NAME STREQUAL "Linux"))
    foreach(contract IN ITEMS stroke_tile fill_index)
        add_executable(sdk_${contract}_contract "${contract}_contract_test.cpp")
        target_link_libraries(sdk_${contract}_contract PRIVATE EGE::EGE)
        add_test(NAME sdk-${contract}-contract COMMAND sdk_${contract}_contract)
        set_tests_properties(sdk-${contract}-contract PROPERTIES ENVIRONMENT "EGE_HEADLESS=1")
    endforeach()
endif()

# Independent MSVC applications choose different execution encodings. A
# propagated /utf-8 or /source-charset option would conflict with at least one.
if(MSVC)
    # Both the actual default ACP and an explicit CP936 source setting must
    # compile public headers without a propagated UTF-8 flag. This is a
    # compile-only check; it does not open a camera or a window.
    foreach(encoding IN ITEMS default cp936)
        add_library(sdk_public_headers_${encoding} OBJECT msvc_public_headers_test.cpp msvc_public_headers_zh_test.cpp)
        target_link_libraries(sdk_public_headers_${encoding} PRIVATE EGE::EGE)
        if(encoding STREQUAL "cp936")
            target_compile_options(sdk_public_headers_${encoding} PRIVATE /source-charset:.936)
        endif()
    endforeach()

    foreach(encoding IN ITEMS utf8 cp1252 ansi)
        add_executable(sdk_charset_${encoding} msvc_charset_contract_test.cpp)
        target_link_libraries(sdk_charset_${encoding} PRIVATE EGE::EGE)
        if(encoding STREQUAL "utf8")
            target_compile_options(sdk_charset_${encoding} PRIVATE /utf-8)
            target_compile_definitions(sdk_charset_${encoding} PRIVATE EGE_TEST_UTF8)
        elseif(encoding STREQUAL "cp1252")
            target_compile_options(sdk_charset_${encoding} PRIVATE
                /source-charset:utf-8 /execution-charset:.1252)
            target_compile_definitions(sdk_charset_${encoding} PRIVATE EGE_TEST_CP1252)
        else()
            target_compile_options(sdk_charset_${encoding} PRIVATE /source-charset:utf-8)
        endif()
        add_test(NAME sdk-charset-${encoding} COMMAND sdk_charset_${encoding})
        set_tests_properties(sdk-charset-${encoding} PROPERTIES ENVIRONMENT "EGE_HEADLESS=1")
    endforeach()
endif()

# Exact core test preserves the historical Windows reseed stream across state boundaries.
add_executable(sdk_random_sequence_contract random_sequence_contract_test.cpp)
target_link_libraries(sdk_random_sequence_contract PRIVATE EGE::EGE)
add_test(NAME sdk-random-sequence-contract COMMAND sdk_random_sequence_contract)
set_tests_properties(sdk-random-sequence-contract PROPERTIES ENVIRONMENT "EGE_HEADLESS=1")

# The bevel regression is a separate invocation of the exact native contract.
if(APPLE OR (CMAKE_SYSTEM_NAME STREQUAL "Linux"))
    add_test(NAME sdk-stroke-degenerate-bevel-crop
        COMMAND sdk_stroke_tile_contract --degenerate-bevel-crop)
    set_tests_properties(sdk-stroke-degenerate-bevel-crop PROPERTIES ENVIRONMENT "EGE_HEADLESS=1")
endif()

# Public ellipse-family contract, exact source from the imported core revision.
add_executable(sdk_ellipse_contract ellipse_contract_test.cpp)
target_link_libraries(sdk_ellipse_contract PRIVATE EGE::EGE)
add_test(NAME sdk-ellipse-contract COMMAND sdk_ellipse_contract)
set_tests_properties(sdk-ellipse-contract PROPERTIES ENVIRONMENT "EGE_HEADLESS=1")

# Opt in on a real Windows/macOS desktop or Linux X11/Xvfb session. Failure
# to observe a desktop is a failed check, not a claimed GUI pass.
option(EGE_SDK_ENABLE_WINDOW_TESTS "Run actual native window/callback reinitialization contract" OFF)
if(EGE_SDK_ENABLE_WINDOW_TESTS)
    if(APPLE)
        enable_language(OBJCXX)
        add_executable(sdk_public_reinitialize_window
            public_reinitialize_window.cpp public_reinitialize_window_appkit.mm)
        set_source_files_properties(public_reinitialize_window_appkit.mm PROPERTIES COMPILE_FLAGS "-fobjc-arc")
    elseif(WIN32 OR (CMAKE_SYSTEM_NAME STREQUAL "Linux"))
        add_executable(sdk_public_reinitialize_window public_reinitialize_window.cpp)
    else()
        message(FATAL_ERROR "Native SDK GUI test requires Windows, macOS or Linux")
    endif()
    target_link_libraries(sdk_public_reinitialize_window PRIVATE EGE::EGE)
    add_test(NAME sdk-public-reinitialize-window COMMAND sdk_public_reinitialize_window)
    set_tests_properties(sdk-public-reinitialize-window PROPERTIES RUN_SERIAL TRUE TIMEOUT 20)
endif()

# Observe actual presented pixels via a separate X11 connection.
if(EGE_SDK_ENABLE_WINDOW_TESTS AND CMAKE_SYSTEM_NAME STREQUAL "Linux")
    find_package(PkgConfig REQUIRED)
    pkg_check_modules(SDK_X11 REQUIRED IMPORTED_TARGET x11)
    add_executable(sdk_linux_public_ellipse_window linux_public_ellipse_window.cpp)
    target_compile_features(sdk_linux_public_ellipse_window PRIVATE cxx_std_17)
    target_link_libraries(sdk_linux_public_ellipse_window PRIVATE EGE::EGE PkgConfig::SDK_X11)
    target_compile_definitions(sdk_linux_public_ellipse_window PRIVATE
        EGE_TEST_ARTIFACT_DIR="${CMAKE_CURRENT_BINARY_DIR}/ellipse-evidence")
    add_test(NAME sdk-linux-public-ellipse-window COMMAND sdk_linux_public_ellipse_window)
    set_tests_properties(sdk-linux-public-ellipse-window PROPERTIES RUN_SERIAL TRUE TIMEOUT 20)
endif()
