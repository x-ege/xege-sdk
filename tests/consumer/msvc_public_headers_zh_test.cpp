#include <ege.zh_CN.h>
#include <ege/sys_edit.h>
#include <ege/camera_capture.h>
#include <type_traits>

static_assert(std::is_member_function_pointer<decltype(&ege::sys_edit::create)>::value,
              "sys_edit declarations must parse in the consumer's source code page");
static_assert(std::is_same<decltype(ege::CameraCapture::ResolutionInfo::width), int>::value,
              "camera resolution must retain the width member");
static_assert(std::is_same<decltype(ege::CameraCapture::ResolutionInfo::height), int>::value,
              "camera resolution must retain the height member");
