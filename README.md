# 沐木远控

![沐木远控 icon](res/mumudesk.svg)

沐木远控 1.0.0 是基于 [RustDesk 1.5.5](https://github.com/rustdesk/rustdesk/tree/1.5.5) 的 Windows x86_64 远程桌面客户端，使用 Rust + Flutter。上游基线提交为 `c8fcee54fa301850cbe22190e0c2dc38ba4f67bf`，保留上游远控、固定/一次性密码、托盘、Windows 服务、文件传输和剪贴板功能。原始介绍见 [README.upstream.md](README.upstream.md)。

## 下载与使用

从本仓库 [Releases](https://github.com/mumu922/mumudesk-client/releases) 下载：

> 说明：界面与产品显示名称已改为「沐木远控」；为保证已有安装、配置目录、Windows 服务与 CI 打包兼容，可执行文件与安装包内部文件名仍沿用 `MuMuDesk`（`MuMuDesk.exe`、`%APPDATA%\MuMuDesk`、`MuMuDesk-1.0.0-*.exe`）。

- `MuMuDesk-1.0.0-windows-x86_64-install.exe`：双击打开安装界面，安装 Windows 服务、开始菜单及登录托盘启动项。
- `MuMuDesk-1.0.0-windows-x86_64-portable.exe`：免安装运行。无人值守、登录屏和开机可连接需求请安装服务。
- `SHA256SUMS.txt`：下载文件的 SHA-256 校验值。

首版没有代码签名证书，Windows 可能显示 SmartScreen 提示。安装/便携包共用上游单文件封装，由文件名和启动参数选择安装模式；CI 分别检查便携启动和全新静默安装行为。

默认界面为简体中文，固定连接下列部署，设置页不提供官方服务器选择，也不接受通过重命名程序或 `custom.txt` 覆盖服务器：

| 项目 | 地址 |
| --- | --- |
| ID / 中转服务器 | `124.220.192.148` |
| 服务端端口 | TCP `21115–21119`，UDP `21116` |
| 账号 API | `https://desk.521015.xyz` |
| 服务器公钥 | `EmriYtsTPIL2TTKHtjG+AuClg+U9QaNZ2+whDezyfFA=` |

部署所有者明确允许上述**公钥**公开；这里只嵌入公钥，绝不包含服务器私钥或账号凭据。配置集中在 [`src/mumudesk.rs`](src/mumudesk.rs)。

在设置的安全页修改本机 ID，使用 TCP `RegisterPk` 携带原 ID 和设备 UUID。自定义 ID 为 6–16 位、英文字母开头，后续允许英文字母、数字、下划线和连字符。占用、格式错误、操作过频及连接失败均显示中文错误。登录后个人地址簿通过 `POST /api/ab/get`、`POST /api/ab` 同步，在线状态通过 ID 服务器的在线查询协议获取。

## 构建与 CI

```powershell
git clone --recurse-submodules https://github.com/mumu922/mumudesk-client.git
cd mumudesk-client
```

推荐使用本仓库 `.github/workflows/mumudesk-windows.yml`：推送 `main` 自动构建并发布逐提交预发布版本；推送 `v*` tag 发布正式版本，也可以在 Actions 手动运行。每个 Release 对应该次提交的源码与构建记录。

工作流固定 Windows 2022 x64、Rust 1.75、Flutter 3.24.5、LLVM 15.0.6、vcpkg 提交；从当前源码生成 Flutter/Rust bridge，校验自定义 Flutter engine 和显示驱动下载哈希，再执行：

```powershell
python build.py --portable --flutter --skip-portable-pack --hwcodec --vram
```

完整依赖安装、Flutter SDK 补丁、打包参数以工作流为准；仅安装 Rust 和 Flutter 不能代替所有这些依赖。上游构建参考见 [README.upstream.md](README.upstream.md)。

CI 执行 Rust/Flutter 回归测试，并在干净 Windows runner 中检查便携启动、安装、Windows 服务运行和自动启动配置、快捷方式、本机 ID 初始化。证据作为 `mumudesk-windows-evidence` artifact 保存。ID 初始化不等同于服务端确认上线；跨机控制、账号同步和真实重启需要部署环境联调，状态见 [验收记录](docs/mumudesk-validation.md)。

## 隐私说明

远程桌面、文件及剪贴板内容沿用 RustDesk 的加密连接，经点对点连接或配置的自建中转服务器传输。账号登录、访问令牌、地址簿与设备上报使用上述自建 API；设备注册、在线查询和连接协商使用上述 ID 服务器。API 与中转由部署所有者运营。本项目没有另行添加分析平台，不能将上游网站的隐私条款当作此自建服务的承诺。

账号令牌由客户端沿用上游本地配置机制管理，不写入源码、构建日志或 Release。Windows SYSTEM 服务与交互用户的账号配置相互独立；设备上报接口鉴权的兼容要求见 [API 契约](docs/server-api-contract.md)。

## 开源许可与来源

本项目是 RustDesk 的修改版本，按 **GNU AGPL-3.0** 发布，保留 [LICENCE](LICENCE)、原版权和第三方声明。沐木远控品牌与客户端部署配置不代表 RustDesk 官方背书。

分发二进制时必须同时提供对应完整修改源码与构建说明，并遵守 AGPL 的其他要求；不提供闭源分发版本。每个 Release 链接其精确源码提交，子模块提交由 Git 固定，可递归检出。
