# 沐木远控交接

更新于 2026-12-22 06:56 UTC。当前代码产品版本为 `1.1.10`，协议版本为 `1.5.1`。本文件只把代码、专项测试和真机结果分开记录。

## 已真实通过（限定范围）

| 项目 | 范围与证据 |
| --- | --- |
| P0-1 协议/产品版本隔离 | 代码与本机编译范围。`Cargo.toml` 保持协议基准 `1.5.1`，产品版本由 `MUMUDESK_PRODUCT_VERSION`/`PRODUCT_VERSION` 提供。PeerInfo 继续发送协议版本，UI、更新器、Windows 版本资源使用产品版本。游戏模式不再按产品版本硬拦截，错误回执带 `side/feature/code/reason/fallback`。 |
| P0-2 首帧 watchdog | Rust 单测范围。`client::io_loop::tests::first_frame_watchdog_is_only_for_direct_desktop_video` 通过。仅直连默认桌面且未出首帧时触发，文件、终端、端口映射和中转会话不被 8 秒 watchdog 杀死。自动中转重试不写入永久 `peer_relay`。 |
| P0-3 独立聊天/语音窗口 | 代码与 Dart analyzer 范围。子窗口不创建第二个 FFI 桌面 session，消息和语音命令转发到原已认证会话，原生标题栏可拖动/最小化/关闭。未完成真机消息、语音和 HiDPI 验收。 |
| P0-4 方向计量回执 | 本地后端单测范围。`python -B -m unittest discover -s web/backend/tests -v` 23/23。`tx_bytes` 与 `rx_bytes` 分别保留，账单为方向求和，计数回退返回 `status=anomaly, settlement=pending`。未部署生产。 |
| Web 回归 | 本机专项。`npm test --prefix web/remote` 52/52。不是生产双端验收。 |
| Windows Release 构建 | 本机构建。Rust Release 和 Flutter Windows Release 成功，MSBuild 0 警告/0 错误。Rust 保留项目既有 15 条 warning。 |
| WiX MSI 包 | 本机打包专项。未使用 IExpress/SED。管理员提取退出码 0，提取 122 个文件。包含 `MuMuDesk.exe`、`librustdesk.dll`、`desktop_multi_window_plugin.dll`、虚拟显示 DLL、ViGEmBus、USB/IP、OpenSSH 和打印驱动资源。MSI 未发现打包机绝对路径、IExpress 或 `.sed` 字符串。 |

## v1.1.10 资产（已创建 GitHub Release）

- 资产目录：`C:\Users\Administrator\Downloads\MuMuDesk-1.1.10-stage`
- 安装包：`MuMuDesk-1.1.10-windows-x86_64-install.msi`
- 便携包：`MuMuDesk-1.1.10-windows-x86_64-portable.exe`
- 校验清单：`SHA256SUMS.txt`
- SHA-256：MSI `a6ae25a7eadbf27490dbe9ceeebf813ed494005b4cd5e94aef074864326d29af`，便携包 `5618bfcdde520a20a1344b61ca7ca4a8f5635818258309ad7ab53c91289ffa48`。
- 包内文件计数：应用目录 121 个，MSI 管理员提取 122 个。
- GitHub Release：`https://github.com/mumu922/mumudesk-client/releases/tag/v1.1.10`
- 代码提交：`9c8e2eb72a587f1dda8653728a69d575655382c6`
- 最新文档提交：`53704a872c0afde66facc725a79d628b7c26f6fe`

## 未通过

| 项目 | 根因和下一步 |
| --- | --- |
| 生产 Web 首帧、键鼠、剪贴板 | 未取得同一生产会话截图和回执，不能宣称可用。需要在线被控端、生产浏览器和日志取证。 |
| 贡献节点与积分 | 未通过。没有可登记的自有公网 hbbr 数据面，不能伪造非零流量或积分。方向计量接口只完成本地专项。 |
| 真机安装/覆盖升级/卸载/回滚 | 未通过。只完成 MSI 管理员提取，未在干净真机完成完整生命周期。 |
| 聊天、语音、文件独立窗口真机体验 | 未通过。代码已改，尚无双端消息、语音、文件截图。 |
| 热切换、4661ms、自适应质量、手柄、文件落盘、权限撤销、无人值守、UAC 安全桌面和浮条 | 未验证，不能以本机测试代替真机证据。 |

## 生产状态

本轮未修改生产服务器。四台中转目录和阿里上海配置未触碰。没有生产部署截图、贡献回执或 Web 首帧证据。

## 回归范围

本轮修改覆盖版本隔离、游戏能力回执、首帧 watchdog、中转临时重试、独立聊天/语音窗口、Web 方向计量回执、Web 版本常量和更新器资产选择。未把任何本机专项写成真机通过。
