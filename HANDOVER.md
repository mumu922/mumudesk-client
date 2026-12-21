# 沐木远控交接

更新于 2026-12-22 04:37 UTC。当前代码版本 1.1.7。本文只记录本轮可复核结论，专项、本机构建和生产真机结果分开描述。

## 已真实通过

| 项目 | 范围与证据 |
| --- | --- |
| Web 首帧请求链路修复 | 代码范围。收到 `PeerInfo` 后主动发送 `switch_display` 与 `capture_displays`，修复首帧前被 `painted` 条件静默丢弃的问题。 |
| 首帧超时保护 | 代码范围。Windows 直连首帧 8 秒无数据自动请求中转重试一次，第二次失败结束连接并显示明确原因。Web 授权后 30 秒无可绘制首帧最多重试一次，成功提示 2.4 秒自动消失。 |
| 首帧诊断日志 | 代码范围。被控端记录视频订阅、采集器、首帧采集、编码器、首个编码包和发送连接数。主控记录收到首帧字节数、解码成功和绘制。日志可区分订阅、采集、编码、发送、接收和解码断点。 |
| Web 组件回归 | 本机专项。`npm test --prefix web/remote` 52/52。不是生产双端验收。 |
| Windows Release 构建 | 本机构建。Rust Release 与 Flutter Windows Release 成功，MSBuild 0 错误，Rust 保留既有 15 条 warning。 |
| WiX MSI 清单 | 本机打包专项。未使用 IExpress/SED。管理员提取日志退出 0，提取目录 121 个文件，包含 MuMuDesk.exe、librustdesk.dll、desktop_multi_window_plugin.dll、dylib_virtual_display.dll、ViGEmBus、USB/IP、OpenSSH、USB/IP 虚拟显示文件和 SDL3。 |
| MSI 路径安全 | 本机专项。MSI 二进制未发现打包机绝对路径、IExpress 或 `.sed` 字符串。 |

## Release 资产

- 版本：`v1.1.7`
- 本机资产目录：`C:\Users\Administrator\Downloads\MuMuDesk-1.1.7-stage`
- 安装包：`MuMuDesk-1.1.7-windows-x86_64-install.msi`
- 便携包：`MuMuDesk-1.1.7-windows-x86_64-portable.exe`
- 校验清单：`SHA256SUMS.txt`
- SHA-256：MSI `97779abd6bc29831a73e93eea0045727f9eaa3e2277cd7e9eab7f571b021bdfd`，便携包 `510888d94dfa31c72764dd984363ab6010fc32cd75202b4fffe1baea3170d61e`
- GitHub Release：[MuMuDesk v1.1.7](https://github.com/mumu922/mumudesk-client/releases/tag/v1.1.7)。安装包：[MSI](https://github.com/mumu922/mumudesk-client/releases/download/v1.1.7/MuMuDesk-1.1.7-windows-x86_64-install.msi)，便携包：[portable](https://github.com/mumu922/mumudesk-client/releases/download/v1.1.7/MuMuDesk-1.1.7-windows-x86_64-portable.exe)，校验：[SHA256SUMS.txt](https://github.com/mumu922/mumudesk-client/releases/download/v1.1.7/SHA256SUMS.txt)。代码提交 `4eaee6b24915d02dda5768a4a480dd0197fbbb55`。

## 未通过

| 项目 | 根因和下一步 |
| --- | --- |
| 生产 Web 首帧、键鼠、剪贴板 | 未通过。既有真机日志只证明 TCP 直连、鉴权、权限和 PeerInfo 成功，未收到 VideoFrame。新包加入阶段日志，需用户部署/复测后按日志判断唯一断点并取得同会话截图。 |
| 贡献节点与积分 | 未通过。没有可登记的自有公网 hbbr 数据面，不能伪造非零流量或积分。 |
| 生产静态部署 | 未交付。本轮未修改生产服务器。 |
| 真机安装、覆盖升级、卸载、回滚 | 未通过。完成 MSI 管理员提取，尚未在干净 Windows 真机完成完整安装生命周期。 |
| 热切换、4661ms、自适应质量、手柄、文件落盘、权限撤销、无人值守 | 未通过。按约定由真机双端复测，当前没有证据。 |

## 本机测不了

- 生产 Web 首帧、键鼠、剪贴板同一会话截图，需要在线被控端和生产浏览器会话。
- 贡献节点真实收益需要可达自有 hbbr 和消费者会话。
- 真机安装覆盖升级、失败回滚、卸载和浮条/UAC截图需要用户的 Windows 真机。

## 回归范围

本轮修改了 `src/client/io_loop.rs`、`src/client.rs`、`src/server/connection.rs`、`src/server/video_service.rs`、`src/ui_session_interface.rs`、`web/remote/src/page.js` 和首帧恢复测试文件，以及版本字段和更新器资产选择。未修改生产服务器、四台中转目录或阿里上海配置，未使用 GitHub Actions 做功能验收。

