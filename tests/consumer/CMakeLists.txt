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

# Exact core test covers explicit seed's standard MT19937 state boundaries.
add_executable(sdk_random_sequence_contract random_sequence_contract_test.cpp)
target_link_libraries(sdk_random_sequence_contract PRIVATE EGE::EGE)
add_test(NAME sdk-random-sequence-contract COMMAND sdk_random_sequence_contract)
set_tests_properties(sdk-random-sequence-contract PROPERTIES ENVIRONMENT "EGE_HEADLESS=1")
