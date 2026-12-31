# EGE 历史资料与版本导航

此索引保留历史内容和原作者贡献，不移动旧文档路径，避免已发布教程或书签失效。新原生版本的安装条件、实际 API 签名及验收不能从旧文章推导。

## 当前 27.01

- [安装、工具链与迁移](Installation-27.01.md)
- [版本公告](Release-notes.md)；[CHANGELOG](../CHANGELOG.md)
- [当前精确 API 头文件](../include/ege.h)
- [SDK README](../README.md)，对应源归档、许可、toolchain/provenance 信息
- [正式发布列表](https://github.com/x-ege/xege-sdk/releases)：仅公开发行的版本化资产作为正式下载入口。

## 独立旧版渠道

- [26.12 RC1 历史预览](https://github.com/x-ege/xege-sdk/releases/tag/preview-26.12.0-rc.1)；[原始安装说明](https://github.com/x-ege/xege-sdk/blob/preview-26.12.0-rc.1/doc/Installation-26.12.md)。
- [25.11.0 SDK](https://github.com/x-ege/xege-sdk/releases/tag/v25.11.0)
- [25.11.1 官方 Windows 安装器](https://github.com/x-ege/ege-installer/releases/tag/v25.11.1)
- [25.11 发布公告（历史）](Release-25.11.md)
- [25.11 MSVC 静态库整合说明（历史）](MSVC-Library-Consolidation.md)

旧 VS2010、VS2017、Dev-C++、32 位 MinGW 及旧交叉编译/Wine 路径须按对应版本的兼容条件使用。27.01 要求原生后端和准确匹配的工具链/ABI，不把旧库重新标为新版本。

## 原作者历史 HTML 手册与示例

- [手册索引](../man/index.htm) 和 [手册说明](../man/README.md)
- [历史安装步骤](../man/setup/index.htm)：含旧 VC/Win32 工具链、旧 IDE 路径和截图，非 27.01 的安装规范。
- [入门教程](../man/tutorial/index.htm)：逐个学习 C++ 图形例程；注意 Win32 专属 API、字体及平台限制。
- [API 学习索引](../man/api.md)：仅教学参考，准确签名、类型、重载和平台限制以当前 SDK header 为准。
- [网友小程序](../man/netfriendsdemo/index.htm)：保留历史贡献，不承诺三平台原生运行。
