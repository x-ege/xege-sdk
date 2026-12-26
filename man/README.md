# EGE（Easy Graphics Engine）历史手册索引

> **原作者**：misakamm
> HTML 手册保留历史版本教学内容；26.12 原生安装与支持矩阵见 [新版安装说明](../doc/Installation-26.12.md)，历史版本资料统一见 [历史文档索引](../doc/Historical-docs.md)。不把旧编译器路径、Wine 或 Win32 API 当作当前通用要求。

| 相关网站 | 网址 |
| --- | --- |
| 官网 | <https://xege.org> |
| 源码 (GitHub) | <https://github.com/x-ege/xege> |
| SDK 仓库 | <https://github.com/x-ege/xege-sdk> |
| 安装器 | <https://github.com/x-ege/ege-installer> |
| 教程与介绍 | [EGE 教程 & 介绍](https://blog.csdn.net/qq_39151563/article/details/100154767)（by [依稀](https://blog.csdn.net/qq_39151563?type=blog)） |
| 在线文档 | <https://xege.org/manual> |

## 预编译库下载

| 站点名称 | 下载链接 |
| --- | --- |
| GitHub Releases | <https://github.com/x-ege/xege-sdk/releases> |
| EGE Installer | <https://github.com/x-ege/ege-installer/releases> |
| 百度网盘 | <https://pan.baidu.com/s/1qWxAgeK> |

## 版本与工具链分流

- 26.12：Windows x86/x64 使用 MSVC v142 14.29.30133+ 或准确匹配的 64 位 MinGW-w64；macOS 11+ arm64/x86_64、Linux x86_64 使用原生工具链。Linux Cairo/Xlib backend 运行于 X11/XWayland。
- VS2010、VS2017、Dev-C++、32 位 MinGW 及旧的 Wine 交叉编译教程属于历史路径，保持 [25.11 旧版 SDK](https://github.com/x-ege/xege-sdk/releases/tag/v25.11.0) 及对应说明。不同版本头文件和库不得混装。
- 不将原生非 Windows 兼容类型 (HWND、HDC 等) 当作 Win32 API。

## IDE 插件

| IDE | 插件 | 安装方式 |
|-----|------|----------|
| **CLion** | [XEGE Creator](https://plugins.jetbrains.com/plugin/28785-xege-creator) | Settings → Plugins → Marketplace 搜索 "XEGE Creator" |
| **VS Code** | [EGE](https://marketplace.visualstudio.com/items?itemName=wysaid.ege) | 扩展面板搜索 "ege" |

## 自己编译 EGE 源代码

### 获取源码

```bash
git clone https://github.com/x-ege/xege --recursive
```

### 编译源码

EGE 项目是一个 CMake 项目，使用标准的 CMake 构建方式即可编译。

以下是历史 Windows 示例步骤；原生三平台请优先按新版 CMake 安装说明配置：

1. 下载安装 [CMake](https://cmake.org)
2. 推荐安装 Visual Studio 2022 或以上版本以获得最好的体验
3. 启动 `cmake-gui.exe`，选择源码目录和编译目录，点击 `Configure` → `Generate` → `Open Project`，然后在 Visual Studio 中编译即可

## 历史库教程和文档目录（保留旧版内容，非 26.12 完整 API 规范）

* [基本说明](https://xege.org/manual/intro/index.htm)
* [图形库安装说明](https://xege.org/manual/setup/index.htm)
* [使用预览](https://xege.org/manual/preview/index.htm)
* [入门基础示例和教程](https://xege.org/manual/tutorial/index.htm)
* [库函数目录](https://xege.org/manual/api/index.htm)
* [示例程序](https://xege.org/manual/demo/index.htm)
* [网友小程序](https://xege.org/manual/netfriendsdemo/index.htm)
* [关于本图形库](https://xege.org/manual/about/index.htm)
