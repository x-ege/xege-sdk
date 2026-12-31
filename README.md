# EGE (Easy Graphics Engine) SDK

[![GitHub Release](https://img.shields.io/github/v/release/x-ege/xege-sdk)](https://github.com/x-ege/xege-sdk/releases)
[![License](https://img.shields.io/badge/License-LGPL--2.1-blue.svg)](LICENSE)

EGE (Easy Graphics Engine) 是面向 C/C++ 初学者的简易绘图库。27.01 SDK 使用 Windows GDI/GDI+、macOS CoreGraphics/AppKit 与 Linux Cairo/Xlib 原生后端。

**本仓库为 EGE 预编译 SDK 发布仓库**，包含头文件、预编译静态库和示例程序。源代码仓库请访问 [x-ege/xege](https://github.com/x-ege/xege)。

## 快速开始

```cpp
#include <graphics.h>

int main()
{
    initgraph(640, 480);

    setbkcolor(WHITE);
    cleardevice();

    setcolor(BLACK);
    setfont(36, 0, L"微软雅黑");
    outtextxy(200, 200, "Hello, EGE!");

    getch();
    closegraph();
    return 0;
}
```

## 下载安装

### 方式一：Windows 使用安装器（推荐）

从 [GitHub Releases](https://github.com/x-ege/xege-sdk/releases) 下载已正式发布并适合工具链的安装器。27.01.0 的正式标签来源须通过下文的导入及验收门槛；公开下载以 SDK Releases 中可用的版本化资产为准。不要将 Actions 制品或核心草稿 Release 当成正式 SDK 下载。Windows 安装器仅对明确支持的编译器配置安装；旧版文件/自定义文件不会被贸然卸载。

详细安装教程请参考 [EGE 安装使用教程](https://github.com/x-ege/ege-installer/blob/master/INSTALLATION.md)。

### 方式二：使用 IDE 插件（检查插件版本的原生支持）

| IDE | 插件 | 安装方式 |
|-----|------|---------|
| **[CLion](https://www.jetbrains.com/clion/)** | [XEGE Creator](https://plugins.jetbrains.com/plugin/28785-xege-creator) | Settings → Plugins → Marketplace 搜索 "XEGE Creator" |
| **[VS Code](https://code.visualstudio.com/)** | [EGE](https://marketplace.visualstudio.com/items?itemName=wysaid.ege) | 扩展面板搜索 "ege" |

### 方式三：手动安装

1. 下载与目标版本一致的 [SDK 压缩包](https://github.com/x-ege/xege-sdk/releases)；先核对压缩包的 SHA-256，确认一致后再解压。
2. macOS 11+ 使用 AppleClang；Linux x86_64 使用 GCC/Clang（Ubuntu 安装 `build-essential cmake pkg-config libcairo2-dev libx11-dev`）。Linux 使用 X11 或 XWayland 的窗口环境。
3. 解压 SDK 后，执行 `cmake -S . -B build -DCMAKE_BUILD_TYPE=Release` 和 `cmake --build build --target graph_5star`。运行生成的本机程序（Windows 默认多配置目录为 `build/Release/graph_5star.exe`，需 `--config Release`）。

已有自己的 CMake 项目可直接复用 SDK 模块，无需复制库到系统目录：

```cmake
cmake_minimum_required(VERSION 3.13)
project(my_app LANGUAGES CXX)
include(/path/to/xege-sdk/cmake/EgeSDK.cmake)
add_executable(my_app main.cpp)
target_link_libraries(my_app PRIVATE EGE::EGE)
```

**文本编码：** `EGE::EGE` 不替应用设置编译器字符集。Windows 的窄字符串接口默认按系统 ANSI 代码页解码，SDK 自带 MSVC 示例默认仅使用 `/source-charset:utf-8` 读取源码，保留默认执行字符集；已显式选用 UTF-8 代码页的 `test_setviewport`、`graph_mouseball` 示例另设 UTF-8 执行字符集。若应用选用 `/utf-8`（或其他生成 UTF-8 窄字符串的工具链设置），请在使用相关窄字符串接口前调用 `ege::setcodepage(EGE_CODEPAGE_UTF8)`。无 BOM 的 UTF-8 源文件在非 UTF-8 Windows 上使用 MSVC 时，应对自己的目标显式设置 `/source-charset:utf-8`，宽字符串也需要正确解码源码。Windows ANSI 代码页不一定能表示中文；跨平台 Unicode 文本优先使用 API 的宽字符串重载（如 `L"中文"`），或显式使用匹配的 UTF-8 编码和代码页。

**Windows MSVC 配置：** SDK 自带示例（包括显式开启的 GMP 示例）保留原有 `/MP`、Debug `/DDEBUG /MDd`、Release/RelWithDebInfo/MinSizeRel `/DNDEBUG /MD`（GMP 源码为 GBK）。`EGE::EGE` 不替独立应用设置这些选项。使用预编译 Debug 库的自定义项目应使有关翻译单元一致定义 `DEBUG`（`button` 等公共头使用该宏决定布局），Release 对应不定义 `DEBUG`；不要混用 `/UDEBUG` 或 `DEBUG=0` 规避布局约定，后者仍是已定义。选择对应 DLL CRT（`/MDd`、`/MD`）；自行配置、编译并链接项目时保持头文件、架构、库及运行时一致。

使用 macOS 时如需设置最低部署目标，在 `project()` 之前设置 `CMAKE_OSX_DEPLOYMENT_TARGET` 至少为 `11.0`。Linux 的 Cairo/X11 是系统动态依赖，SDK 自身为原生静态库。Windows MinGW 以 64 位为主，默认 `mingw64`，需对应具体发行版时可设置 `-DEGE_MINGW_VARIANT=redpanda`、`clion` 或 `codeblocks`。这三种专用 Windows MinGW 归档均对应 x86_64-w64-mingw32、POSIX/MSVCRT/SEH；具体环境见每个目录的 toolchain.json。本版本通用 mingw64 和 Linux→Windows 交叉库的实际 GCC/CRT/线程/异常模型，以各自随包的 toolchain.json 为准；不得默认认为当前最新工具链与此一致。需要从 Linux 交叉编译 **Windows** 时，必须显式配置 Windows toolchain 和 `-DEGE_MINGW_VARIANT=mingw-w64-debian`；不代表 Linux 原生构建。

## 支持的开发环境

| 编译器/IDE | 版本支持 | 备注 |
|------------|----------|------|
| [Visual Studio](https://visualstudio.microsoft.com/) | VS2019 16.11（v142 14.29.30133+）、VS2022、VS2026 | **推荐**，x86/x64 Debug/Release，工具集/链接器不得低于 14.29.30133 |
| [CLion](https://www.jetbrains.com/clion/) | 支持 | **推荐**，可配合 [XEGE Creator 插件](https://plugins.jetbrains.com/plugin/28785-xege-creator)使用 |
| [VS Code](https://code.visualstudio.com/) | 支持 | **推荐**，可配合 [EGE 插件](https://marketplace.visualstudio.com/items?itemName=wysaid.ege)使用 |
| [小熊猫 C++](http://royqh.net/redpandacpp/) | 依所附版本 | 检查 IDE 内置 EGE 和实际 MinGW 版本；不要混装 |
| [Code::Blocks](https://www.codeblocks.org/) | 依所附工具链 | 必须与对应预编译库的架构与编译器/运行时匹配 |
| MinGW-w64 | Windows x86_64 | 使用匹配的工具链静态库 |
| 老版本 Visual Studio | VS2010、VS2017 和较老 VS2019 等 | 请使用独立 [25.11 历史 SDK](https://github.com/x-ege/xege-sdk/releases/tag/v25.11.0)，不混装 |
| [Dev-C++](https://sourceforge.net/projects/orwelldevcpp/) | 历史版本 | 使用 25.11 历史 SDK；27.01 不搭载 Dev-C++ 旧库 |

**原生跨平台（27.01）**：macOS 11+（arm64/x86_64 universal，Mach-O）与 Linux x86_64（ELF）。不使用 Wine。当前 Linux SDK 仅 x86_64；其它架构请自行从源码编译。Win32 专属接口不是三平台通用 API；旧 GMP 分形 demo 使用 Win32 窗口 API，与 25.11 的自动探测不同，默认不编译；仅在 Windows 有兼容 GMP 时显式启用。旧插件可能仍指向 Wine 配置；请使用已确认原生支持的插件版本或直接 CMake。

## SDK 目录结构

```
xege-sdk/
├── include/              # 头文件
│   ├── ege.h
│   ├── ege.zh_CN.h       # 中文注释版
│   └── graphics.h
├── lib/                  # 预编译静态库
│   ├── msvc/             # MSVC v142 14.29.30133+（统一）
│   │   ├── x64/
│   │   └── x86/
│   ├── mingw64/          # MinGW 64 位
│   ├── redpanda/         # 小熊猫 C++（GCC 11.4.0）
│   ├── clion/            # CLion（GCC 13.1.0）
│   ├── codeblocks/       # Code::Blocks（GCC 14.2.0）
│   ├── mingw-w64-debian/ # 显式 Windows 交叉编译库
│   ├── macOS/            # macOS universal 原生库
│   └── linux/x86_64/     # Linux Cairo/Xlib 原生库
├── cmake/EgeSDK.cmake    # EGE::EGE 消费者目标
├── demo/                 # 示例程序源码
├── doc/                  # 文档
└── man/                  # API 手册
```

## 链接

| 资源 | 地址 |
|------|------|
| 官网 | <https://xege.org> |
| 源代码 | <https://github.com/x-ege/xege> |
| SDK 仓库 | <https://github.com/x-ege/xege-sdk> |
| 安装器 | <https://github.com/x-ege/ege-installer> |
| API 文档 | <https://xege.org/manual/api/> |
| 入门教程 | <https://xege.org/manual/tutorial/> |
| 百度网盘 | <https://pan.baidu.com/s/1qWxAgeK> |

## 版本更新说明

### 27.01.0

27.01.0 正式 SDK 只能从核心 `v27.01.0` 标签的成功发布工作流导入。确切 SHA-256、源提交、标签和运行 ID 以新包的 `artifact-provenance.json` 为准；`candidate_only: false` 代表已验证正式标签来源，不代表已公开发行。公开状态以 [SDK Releases](https://github.com/x-ege/xege-sdk/releases) 为准。原始 [26.12 RC1](https://github.com/x-ege/xege-sdk/releases/tag/preview-26.12.0-rc.1) 保留为历史预览，不重命名或替换既有资产。

更多 27.01 变更见 [CHANGELOG](CHANGELOG.md) 与 [安装和工具链指南](doc/Installation-27.01.md)。

### 独立旧版渠道：25.11（2025-11）

旧工具链用户保留 [原始 25.11.0 SDK](https://github.com/x-ege/xege-sdk/releases/tag/v25.11.0) 和 [官方旧安装器 v25.11.1](https://github.com/x-ege/ege-installer/releases/tag/v25.11.1)。原版本中的 VS2010、Dev-C++、32 位 MinGW 和非原生跨平台方案是历史兼容路线，不是 27.01 的组成部分。请使用对应版本完整头文件及静态库，勿混搭；不承诺所有旧工具链都可运行新版相机功能。

历史版本亮点（非 27.01 当前兼容承诺）：

**主要亮点：**

- 📸 **相机捕捉功能** - 新增 `ege::Camera` 类，支持摄像头画面采集（需 C++17）
- 📦 **图像库升级** - 使用 `stb_image` 支持更多格式（PNG/JPEG/BMP/GIF/TGA/PSD/HDR 等），移除 libpng/zlib 依赖
- 🎯 **输入增强** - 支持鼠标双击检测、扩展键（XBUTTON1/2）、快速按键检测（keypress/keyrelease/keyrepeat）
- ⚡ **性能提升** - 图像默认格式改为预乘 Alpha（PRGB32），显著提升渲染效率
- 🔧 **Debug/Release 库分离** - MSVC 提供独立的 `graphics.lib` 和 `graphicsd.lib`，自动选择
- 📦 **MSVC 库整合** - v142 14.29.30133+（VS2019 16.11 及以后）统一使用相同静态库，减少包体积约 50MB
- 🎮 **新增示例** - 五子棋（AI 对战）、排序可视化、函数绘制、A* 寻路、Boids 群集、生命游戏等

**完整更新记录：**

- [CHANGELOG.md](CHANGELOG.md) - 完整版本历史（25.11、24.04、20.08 等）
- [Release-25.11.md](doc/Release-25.11.md) - 详细发布公告
- [Release-notes.md](doc/Release-notes.md) - 在线版本说明

## 许可证和对应源码

EGE 核心仓库的 [GNU LGPL-2.1](LICENSE) 原始许可证与第三方组件的原有授权均随包分发；参见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 和 `licenses/`。本版本不改变原有代码/依赖授权。此前 `src/random.cpp` 的历史 AGPL 声明仍在来源记录和第三方声明中保留；本版本保留相应历史来源记录，不应据此推断历史发布或其他材料的授权问题已经解决，正式发布前仍须维护者复核。查看对应完整源码和准确子模块版本见 `source-commit.txt`、`source-submodules.txt` 及 [源代码仓库](https://github.com/x-ege/xege)；对应完整源码（含固定 ccap 子模块）随包 `source/xege-27.01.0-source.tar.gz`。分发或静态链接应用时，应遵守 LGPL 2.1 的相关义务（包括适用的对应源码/重新链接要求），以许可证全文为准。

## 发布构建（维护者）

### 候选构建（独立预演）

请从经过审核的核心固定 commit 导出的合并 ZIP，获得可信 CI 输出的 SHA-256 和完整源 commit；不再从 Jenkins `lastSuccessfulBuild` 拉取。

```bash
./update-libs.sh --archive /path/to/ege-27.01.0.zip --sha256 <64位SHA256> --source-commit <40位core-commit>
python3 scripts/sdk_artifacts.py verify
```

主干自动推送构建生成的 `<version>-dev-<7位SHA>` 仅在明确使用 `--allow-dev-candidate` 时接受，且必须与给定完整源 SHA 前缀和头文件版本一致；仅规范化 SDK 的版本文本、对应源码包文件名，源码包与各库字节保持完全不变，原始 ZIP 摘要和标记仍保留。正式发布需从正式标签的独立构建产物重新导入验证，不使用此选项。

导入会检查 archive hash、源 SHA、头文件版本及所有指定平台库的对象格式／架构，保存 `artifact-provenance.json` 与源 commit/submodule 文件。只在验证通过后替换 SDK payload；本地修改未提交则拒绝覆盖。候选导入提交审核后，在干净工作树运行 `./release.sh` 产出本地 ZIP、可选 7z 和 SHA256SUMS；正式标签来源的 SDK 不接受无参数的候选打包命令。Windows 安装器通过固定 commit 的 `./build-installer.sh` 或 GitHub Actions 手动构建，只打包 Windows 库并生成候选 artifact；不会自动创建 GitHub Release。安装器实际支持矩阵需单独验收。

### 正式来源构建（公开发行仍需独立批准）

正式发行包需要显式使用已成功完成的核心 `v27.01.0` 标签发布工作流运行 ID（不是 PR、主干或手动测试构建）。`gh` 需能读取 `github.com/x-ege/xege` 的运行记录及制品：

```bash
./update-libs.sh --archive /path/to/ege-27.01.0.zip --sha256 <64位SHA256> --source-commit <40位core-commit> --formal-run-id <核心标签运行ID>
# 审查变更与正式来源，提交 payload 后在干净工作树执行：
./release.sh --formal
```

正式导入会额外核实标签解析后的 commit、成功的发布工作流及草稿 Release 任务，并独立下载该次运行的合并 ZIP 比对哈希；不接受 dev 或 fallback 产物。正式打包再次对照该运行的原始 ZIP 验证 SDK 中的文件，随后写入非候选标记、标签和运行 ID。普通 `verify`、消费者及安装器的既有离线验证路径仍不需要 GitHub 连接。以上命令只产出本地制品，并不执行 tag、push 或公开发布；安装器签名与各渠道的发布、下载验收独立进行。正式导入与打包需要原始 Actions 运行制品仍可下载：到期时间以对应新核心运行的制品记录为准。应提前保留原始 ZIP 与 SHA-256 作为审计证据；本地副本不是正式模式的自动信任来源，制品不可用时正式模式会拒绝继续。

注意：SHA-256 必须来自可信固定源 commit 的构建记录，而非与文件同来源的任意不可信文本。导入不替代独立 GUI 验收。旧 VS2010、Dev-C++ 库不会被重新标记为新版本。历史 Win32 GMP 示例不在默认 demo 构建矩阵内（25.11 曾自动探测 GMP）；仅在 Windows 配备与当前编译/静态链接参数兼容的 GMP 后使用 `-DEGE_BUILD_LEGACY_GMP_DEMOS=ON` 显式启用。
