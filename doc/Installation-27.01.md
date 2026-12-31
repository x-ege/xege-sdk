# XEGE 27.01 SDK：安装、编译和旧版兼容

本说明针对 27.01.0。请从 [SDK Releases](https://github.com/x-ege/xege-sdk/releases) 下载已公开的版本化资产，先核对 ZIP/7z、安装器与 SHA-256 清单，再解包或运行。核心 tag、草稿 Release 和候选 Actions 制品不能替代正式 SDK 下载。

## 支持矩阵

| 目标 | 工具链与最低要求 | 预编译库 |
|---|---|---|
| Windows x64 / x86 | MSVC v142 14.29.30133+（VS2019 16.11，MSVC 19.29+；推荐 VS2022/VS2026）。实际链接器不可低于 14.29.30133；使用对应 Debug/Release DLL CRT（/MDd、/MD） | `lib/msvc/{x86,x64}/{graphics.lib,graphicsd.lib}` |
| Windows x64 | 64 位 MinGW-w64；确认实际 GCC 版本、CRT 及线程/异常模型与构建记录相匹配，不同发行版的静态库不可随意互换；RedPanda/CLion/CodeBlocks 专用库均为 POSIX/MSVCRT/SEH | `lib/mingw64/libgraphics.a`（以随包 toolchain.json 的 MSYS2 版本与 ABI 为准）；`lib/redpanda`（GCC 11.4.0）、`lib/clion`（13.1.0）、`lib/codeblocks`（14.2.0），并须核对实际 CRT/线程/异常模型 |
| Linux → Windows x64 | 显式指定 Windows MinGW 交叉工具链（以随包 toolchain.json 的 Debian 版本与 ABI 为准）与相应库；产物仍是 Windows PE，而不是 Linux 原生程序 | `lib/mingw-w64-debian/libgraphics.a` |
| macOS | macOS 11+，AppleClang；arm64 和 x86_64 | `lib/macOS/libgraphics.a` (universal Mach-O) |
| Linux | x86_64，GCC/Clang，开发依赖 Cairo、Xlib、pkg-config、Threads；运行于 X11 或 XWayland | `lib/linux/x86_64/libgraphics.a` (ELF) |

Win32 专属 API、控件、相机硬件以及旧操作系统的支持不能仅依赖架构声明；以具体平台验收为准。其他 Linux 架构请用准确核心源码自行编译。

## Windows

推荐直接使用 CMake 或支持且匹配的 Windows 安装器。安装器只修改用户选择的 IDE，并在安装/升级前确认对应工具链与完整 SDK 资源。旧版本或自定义文件不满足安全卸载条件时不会强行删除；手工备份原工具链目录，再根据原版本说明操作。只有验证通过的工具链才列入安装器推荐项。

MSVC 多配置构建示例（Visual Studio 命令提示符，合适的 v142 或更新工具集）：

```powershell
cmake -S . -B build -A x64
cmake --build build --config Release --target graph_5star
.\build\Release\graph_5star.exe
```

32 位使用 `-A Win32`；Debug 使用 `--config Debug` 和 Debug 库。MinGW 使用对应已验证的 x64 工具链：

```bash
cmake -S . -B build-mingw -G Ninja -DCMAKE_BUILD_TYPE=Release -DEGE_MINGW_VARIANT=mingw64
cmake --build build-mingw --target graph_5star
./build-mingw/graph_5star.exe
```

其他 MinGW 发行版只有与实际包中 `lib/<variant>/toolchain.json` 记录的完整 GCC 版本、目标、CRT、线程和异常模型相同才使用相应路径，CMake 会失败关闭（不匹配则使用准确源码构建）。CLion 与 RedPanda 不能共用同一库路径。

## macOS

安装 Xcode Command Line Tools 和 CMake。原生 AppleClang 编译：

```bash
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=11.0
cmake --build build --target graph_5star
./build/graph_5star
```

需要 universal 应用时，配置时再加 `-DCMAKE_OSX_ARCHITECTURES='arm64;x86_64'`。不安装 Wine 或 Windows MinGW。相机应用应按 macOS 规则声明使用说明，首次授权需要实际用户操作。

## Linux

以 Ubuntu/Debian 为例：

```bash
sudo apt install build-essential cmake pkg-config libcairo2-dev libx11-dev
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build --target graph_5star
./build/graph_5star
```

在 X11 桌面或支持 XWayland 的 Wayland 会话中运行。不需要 Wine；纯 Wayland 无 XWayland 不是此后端支持范围。Linux 静态 SDK 仍链接系统的 Cairo/X11 等动态依赖。相机设备权限由系统提供。

## 已有自己的项目

```cmake
cmake_minimum_required(VERSION 3.13)
project(my_app LANGUAGES CXX)
include(/absolute/path/to/sdk/cmake/EgeSDK.cmake)
add_executable(my_app main.cpp)
target_link_libraries(my_app PRIVATE EGE::EGE)
```

CMake 按目标平台选择库。`EGE::EGE` 不向应用传递编译器字符集选项。Windows 窄字符串接口默认使用系统 ANSI 代码页；自带 MSVC 示例默认使用 `/source-charset:utf-8` 保留旧执行字符集行为；显式选用 UTF-8 代码页的 `test_setviewport`、`graph_mouseball` 示例另设 UTF-8 执行字符集。自行使用 `/utf-8` 或其他 UTF-8 执行字符集设置的应用，应在相关窄字符串调用前执行 `ege::setcodepage(EGE_CODEPAGE_UTF8)`。无 BOM 的 UTF-8 源文件在非 UTF-8 Windows 上使用 MSVC 时，应对自己的目标显式设置 `/source-charset:utf-8`，宽字符串也需要正确解码源码。不宜依赖非中文 Windows 的 ANSI 代码页表示中文，跨平台文本可使用 `L"中文"` 等宽字符串重载或显式匹配 UTF-8。CLion/VS Code 使用明确支持 27.01 原生模式的插件版本；旧插件可能仍生成 Wine 或 MinGW 交叉配置。旧 Win32 GMP 分形示例默认不构建，有兼容 GMP 工具链的 Windows 使用者可显式开启 `-DEGE_BUILD_LEGACY_GMP_DEMOS=ON`。

自带 MSVC 示例保留历史 `/MP`、Debug `/DDEBUG /MDd` 及 Release 类配置 `/DNDEBUG /MD`，GMP 源码使用 GBK；这些参数不会由 `EGE::EGE` 传递给独立应用。自定义 MSVC 项目应选择与库匹配的 DLL CRT，且 Debug 一致定义 `DEBUG`、Release 不定义 `DEBUG`（例如 `button` 公共头按宏决定布局）；`DEBUG=0` 仍是已定义，不等同于未定义。GMP 示例与 25.11 自动探测行为不同，当前须显式开启。

## 保留独立的 25.11 旧版渠道

- [25.11.0 原始 SDK](https://github.com/x-ege/xege-sdk/releases/tag/v25.11.0) 与 [25.11.1 原始安装器](https://github.com/x-ege/ege-installer/releases/tag/v25.11.1)。
- VS2010、VS2017、未达 v142 14.29.30133 的较早 VS2019、Dev-C++、32 位 MinGW 和原历史跨平台方案请按原版本说明操作；旧工具链功能有限，尤其相机功能需要额外工具链条件。
- 不从 27.01 倒拷库给 25.11，也不将 25.11 的二进制拷入/改名为 27.01。保持头文件及库整个版本匹配，已有旧版项目升级前先备份。

## 验证和许可

先对照可信下载渠道提供的 SHA-256 清单核对压缩包，确认一致后再解压。解压后运行 `python3 scripts/sdk_artifacts.py verify` 检查版本、所有静态库架构和来源/文件哈希。请保留 `artifact-provenance.json`、`source-commit.txt`、`source-submodules.txt` 和随包许可证及第三方声明。EGE 核心仓库的 GNU LGPL-2.1 原始许可证与第三方声明随包分发，参见 LICENSE、THIRD_PARTY_NOTICES.md、licenses/。对应源码包含于 source/xege-27.01.0-source.tar.gz；分发及静态链接应用应遵循适用的对应源码/重新链接要求和原许可证文本。
