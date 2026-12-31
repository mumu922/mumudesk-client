# MuMuDesk

<p align="center">
  <img src="res/mumudesk.svg" alt="MuMuDesk logo" width="160">
</p>

<p align="center">
  <strong>Windows x86_64 远程控制与桌面观看客户端</strong><br>
  Rust + Flutter · 远程控制与只读桌面观看共用同一个 MuMuDesk 客户端
</p>

<p align="center">
  <a href="https://github.com/mumu922/mumudesk-client/releases"><img alt="GitHub Releases" src="https://img.shields.io/github/v/release/mumu922/mumudesk-client?display_name=tag&sort=semver"></a>
  <a href="LICENCE"><img alt="AGPL-3.0 License" src="https://img.shields.io/badge/license-AGPL--3.0-blue.svg"></a>
  <a href="https://github.com/mumu922/mumudesk-client/issues"><img alt="GitHub Issues" src="https://img.shields.io/github/issues/mumu922/mumudesk-client"></a>
</p>

> 远程控制和桌面观看属于同一个产品，共享版本号、安装包、便携包和更新通道。

## 功能

- Windows 远程桌面、键鼠输入和动态画面
- 桌面观看模式，进入只读会话后锁定本地输入
- 剪贴板文本与图片、Windows 文件传输
- 固定密码与一次性密码、Windows 服务和托盘
- 连接状态浮条，支持收起、贴边隐藏和恢复
- Rust + Flutter 客户端与可选的 Web Gateway

## 下载

请从 [Releases](https://github.com/mumu922/mumudesk-client/releases) 下载 Windows x86_64 安装包：

- `MuMuDesk-*-windows-x86_64-install.msi`：安装版
- `MuMuDesk-*-windows-x86_64-portable.exe`：便携版
- `SHA256SUMS.txt`：SHA-256 校验清单

更新通道按 Release 标签选择：正式版为 `vX.Y.Z`，RC 测试版为 `vX.Y.Z-rcN`，Beta 为 `vX.Y.Z-betaN`。在设置中选择对应通道后检查更新。

PowerShell 校验示例

```powershell
Get-FileHash .\MuMuDesk-*-windows-x86_64-install.msi -Algorithm SHA256
Get-FileHash .\MuMuDesk-*-windows-x86_64-portable.exe -Algorithm SHA256
```

## 安装版与便携版

| 版本 | 适合场景 | 行为 |
| --- | --- | --- |
| MSI 安装版 | 长期使用 | 注册 MuMuDesk Windows 服务，提供开始菜单和桌面快捷方式，支持安装、升级、回滚和卸载 |
| Portable 便携版 | 临时使用或无安装目录权限 | 单文件启动，不执行 MSI 安装事务，配置和日志保存在当前 Windows 用户目录 |

两种包都要求 Windows x86_64。当前包没有代码签名证书，Windows SmartScreen 可能显示未识别发布者提示。请从本仓库的 Release 下载并核对哈希。

## 快速开始

1. 下载对应包并核对 SHA-256。
2. 在被控端启动 MuMuDesk，记录设备 ID 和一次性密码。
3. 在主控端输入设备 ID，选择「进入桌面」或「桌面观看」。
4. 连接后可将状态浮条收起为 44×44 图标。拖到屏幕边缘后会自动隐藏，点击或悬停可恢复。

## 从源码构建

```powershell
git clone --recurse-submodules https://github.com/mumu922/mumudesk-client.git
cd mumudesk-client
python build.py --portable --flutter --skip-portable-pack --hwcodec --vram
```

完整依赖和固定版本以 [Windows 工作流](.github/workflows/mumudesk-windows.yml) 为准。仅安装 Rust 或 Flutter 不能替代 Windows SDK、MSVC、LLVM、vcpkg、FFmpeg 和项目固定的 Flutter engine。

## 文档与许可

- [更新日志](CHANGELOG.md)
- [文档目录](docs/README.md)
- [安全政策](docs/SECURITY.md)

本项目按 [GNU AGPL-3.0](LICENCE) 发布。分发二进制时请同时提供对应的完整修改源码和构建说明。
