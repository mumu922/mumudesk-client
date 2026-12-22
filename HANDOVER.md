# 沐木远控交接

更新于 2026-12-22。当前代码提交为 `3072295d3`，产品版本为 `1.1.11`，协议版本为 `1.5.1`。本轮没有创建新的正式 Release，也没有修改生产服务器。未取得 JI 双机动态验收前，不能把本机专项或代码检查写成正式可用。

## 已真实通过（限定范围）

| 项目 | 范围与证据 |
| --- | --- |
| 产品/协议版本隔离 | 代码范围。`Cargo.toml` 仍为协议 `1.5.1`。新增根文件 `MUMUDESK_VERSION` 作为产品版本单一来源，构建脚本、`--version`、Windows 资源、Flutter 版本、Web 缓存和更新器资产名使用产品版本。`--protocol-version` 输出协议版本。 |
| 隐私模式门控 | 代码范围。Windows Magnifier 隐私能力只由运行时捕获器探测决定，不再用产品或协议版本硬门控。 |
| 首帧 Watchdog | Rust 单测范围。默认桌面视频会话才计时，直连使用 8 秒，中转使用 12 秒。文件、终端等无视频会话不受影响。自动中转重试使用会话内 `ephemeral_relay`，不会写入 `force-always-relay=Y`。测试 `first_frame_watchdog_is_only_for_default_desktop_video` 通过。 |
| 独立聊天/语音窗口 | 代码与 Flutter analyzer 范围。聊天/语音子窗不创建第二个 FFI 桌面会话，拥有标题栏，可关闭、拖动和最小化。关闭语音窗会转发挂断。静音改为独立 `mumudesk-voice-mute` 状态，只丢本地麦克风上行，不切断桌面音频。无真机截图。 |
| 计量回执防假结算 | 本地后端单测范围。`tx_bytes`、`rx_bytes` 分方向保留，单边回执返回 `recorded_unsettled` 和 `settlement=pending`，计数回退返回 `anomaly`。23/23 后端测试通过，未部署生产。 |
| Web 回归 | 本机专项。`npm test --prefix web/remote` 52/52。不是生产双端验收。 |
| Windows/Rust 回归 | 本机构建与定向测试。`cargo check --features flutter,hwcodec,vram` 成功，更新器资产测试 2/2，首帧测试 1/1。Flutter analyzer 无 error，仅保留既有 warning/info。 |
| 1.1.11 Release 候选包 | 本机打包专项。WiX MSI 和便携包已生成于 `C:\Users\Administrator\Downloads\MuMuDesk-1.1.11-stage`。应用目录 121 个文件，MSI 管理员提取 122 个文件，ViGEmBus、USB/IP、虚拟显示、OpenSSH、打印驱动和核心 DLL 均在包内。未使用 IExpress/SED。SHA-256：安装包 `ca1140883c358d4cbf1b39acd90db7a8f72a4ab349e7f4920937cfe0b68725c7`，便携包 `b71370d74a01dc86aa3138829d9768bc3fb970d203ec15376ebf9a812bc386c8`。 |
| 构建路径扫描 | 本机包专项。`verify-no-build-paths.ps1` 对应用目录、便携包外层、MSI 管理员提取目录均返回 `PASS`，其中 `app.so` 的 Flutter 本地 `file:///C:/Users/...` URI 已用 `scripts/sanitize-flutter-paths.py` 清理。SHA256 清单位于候选包目录，尚未发布 Release。 |

## 代码已改但未真实验证

| 项目 | 当前状态 |
| --- | --- |
| 产品版本 v1.1.11 | 代码、构建配置和更新器资产名已递增。Rust Release 与 Flutter Windows Release 构建均成功，MSBuild 0 警告/0 错误。候选包已生成，但未创建正式 Release。 |
| 聊天/语音独立窗 | 关闭、静音和 HiDPI 逻辑已改。未取得真实双端消息、通话、窗口拖动/最小化截图。 |
| 游戏模式能力 | HDR 默认只作预览回执，不再写死支持。游戏设置错误仍需真实远端查询、修改、应用证据。 |
| 计量接口 | 单元测试覆盖方向字段和异常状态。双方真实中继计量、积分账本和生产回执未验证。 |
| 更新器 | 安装版资产名已切换为 MSI，便携版保持 EXE。未完成真实覆盖升级、失败回滚和自动重启生命周期测试。 |

## 未通过或未验证

| 项目 | 根因和下一步 |
| --- | --- |
| 生产 Web 首帧、键鼠、剪贴板 | 没有同一生产会话的真实截图和回执。本轮不宣称通过。需要在线被控端、生产浏览器和逐段日志。 |
| 贡献节点、真实流量、积分结算 | 没有可登记的自有公网 hbbr 数据面，不能用官方中转、127.0.0.1 或 Tailscale 地址冒充贡献节点。 |
| MSI/便携版真机生命周期 | 未完成干净 Windows 安装、覆盖升级、自动重启、失败回滚、卸载和便携版直接运行。 |
| 聊天、语音、文件窗口真机体验 | 未取得双端截图，不能以 analyzer 或组件测试替代。 |
| 热切换、4661ms、自适应质量、手柄、文件落盘、权限撤销、无人值守、UAC 安全桌面、被控浮条 | 未取得 JI 真机动态证据。 |
| 生产部署 | 本轮未连接或修改生产服务器，四台中转目录未触碰，阿里上海未加入。 |
| 正式 Release | 按产品口径，JI 双机动态验收完成前不发布新版。现有 v1.1.10 Release 仍是上一轮资产。 |

## 回归范围

本轮改动覆盖产品版本单一来源、协议/产品输出分离、首帧直连/中转超时、临时中转标记、独立窗口关闭和语音静音、HDR 预览回执、方向计量未结算状态、构建路径扫描工具。未修改 `libs/hbb_common` 子模块，未触碰生产配置，不把任何本机或合成结果写成真机通过。
