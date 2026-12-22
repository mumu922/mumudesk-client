# 沐木远控交接

## v1.1.13-rc2 预发布候选（2026-12-22）

本轮代码继续基于 `e3a006965`，产品版本升为 `1.1.13-rc2`。当前代码提交为 `121d2e1b5`。已生成独立候选包并创建 GitHub 预发布，发布链支持 `X.Y.Z`、`-rcN`、`-betaN` 标签并自动判定预发布状态。新增一键反馈和诊断收集，后端接口与管理员反馈中心已接入。v1.1.13 稳定版仍未发布。

### 本轮代码专项已验证

GitHub 资产：

- [v1.1.13-rc2 预发布](https://github.com/mumu922/mumudesk-client/releases/tag/v1.1.13-rc2)
- [v1.1.13-rc1 预发布](https://github.com/mumu922/mumudesk-client/releases/tag/v1.1.13-rc1)
- [v1.1.12 稳定版补发](https://github.com/mumu922/mumudesk-client/releases/tag/v1.1.12)
- [v1.1.11 稳定版补发](https://github.com/mumu922/mumudesk-client/releases/tag/v1.1.11)

| 项目 | 范围与证据 |
| --- | --- |
| 客户端诊断反馈 | Rust/Flutter 代码与定向检查。收集最近 7 天日志，清理旧日志，限制单文件/总包大小，脱敏密码、令牌、授权字段，panic 自动保存 backtrace。设置页和关于页可预览、导出或上传。Flutter analyzer 通过。 |
| Web 诊断反馈 | Web 组件范围。记录信令、ICE/连接状态、首帧、FPS/码率/延迟、键鼠和剪贴板事件，剪贴板内容与凭据不进入 payload，支持预览导出、登录后上传和失败自动上报去重。`npm test --prefix web/remote` 55/55。 |
| 服务端反馈接口 | 后端专项范围。`POST /api/feedback`、管理员列表筛选和详情接口可用，支持设备/版本/通道/时间过滤，未登录 401、超限 413、普通用户不能读取管理列表。后端测试 24/24。 |
| 管理员反馈中心 | 前端代码范围。新增反馈中心列表、设备/版本/通道/北京时间筛选、详情脱敏 JSON 预览与复制。尚未部署生产。 |
| 版本发布链 | 构建脚本/工作流范围。严格接受 `X.Y.Z`、`X.Y.Z-rcN`、`X.Y.Z-betaN`，拒绝非法标签，构建期校验 MUMUDESK_VERSION、Flutter、portable、Windows 资源版本一致。tag 自动设置 prerelease，SHA256SUMS 覆盖发布目录全部文件，CI 已接入 WiX MSI 构建步骤。 |

### 仍未真实验证

| 项目 | 根因或下一步 |
| --- | --- |
| v1.1.13-rc2 Windows 候选包 | 本机候选包专项已完成。目录 `C:\Users\Administrator\Downloads\MuMuDesk-1.1.13-rc2-stage`，MSI 管理员提取退出码 0，提取文件 122 个。关键 DLL/驱动/资源均在包内，未发现打包机绝对路径、IExpress、`.sed` 或旧 staging 路径。SHA256 如下。 |
| 真机拖动性能 | 用户上一轮实测约 27 FPS、4941 kbps，未达到平均 55 FPS、1% Low 48、2 秒 6000 kbps。本轮反馈与发布链改动没有真机性能证据，不能宣称通过。 |
| 生产部署与 Web/贡献节点 | 本轮未修改生产服务器，没有真实首帧、键鼠、剪贴板、贡献流量或积分回执。 |
| 安装覆盖、回滚、卸载 | 仍需干净 Windows 和现有配置上的真实生命周期验收。 |

候选包校验值：

```text
0e019ac9f163eb4de55ae20d44294f30a07c2a20b1c07a57a035131c252edb4a  MuMuDesk-1.1.13-rc2-windows-x86_64-install.msi
5afe45c8b07f38b408c7f55d7507b375caaa9e3c0c3e20046fd1266aaa62223e  MuMuDesk-1.1.13-rc2-windows-x86_64-portable.exe
```

## v1.1.13-rc1 候选包（2026-12-22）

代码提交基线为 `66d197419`。本轮生成的是独立候选目录，并已创建 GitHub 预发布：

`C:\Users\Administrator\Downloads\MuMuDesk-1.1.13-rc1-stage`

构建时间为 `2026-12-22 20:24 Asia/Shanghai`，About/构建元数据使用提交短哈希 `66d1974`。候选目录包含：

- `MuMuDesk-1.1.13-rc1-windows-x86_64-install.msi`
- `MuMuDesk-1.1.13-rc1-windows-x86_64-portable.exe`
- `SHA256SUMS.txt`（同时提供无扩展名 `SHA256SUMS`）

校验值如下：

```text
937c23df1c92c264dd8f0e1c0bc11cb5b28e247b24c9568dfa0a8ecc9bc73bbd  MuMuDesk-1.1.13-rc1-windows-x86_64-install.msi
e8cbec41f201a817b5faac711895084cae95135e4a8b70981322759c7e45bd76  MuMuDesk-1.1.13-rc1-windows-x86_64-portable.exe
```

### 本轮已真实通过（限定范围）

| 项目 | 范围与证据 |
| --- | --- |
| 更新通道 | 代码范围。设置页默认正式版，支持正式版、RC、Beta 三条通道。更新器按通道选择 GitHub latest 或 prerelease，并在请求失败时返回明确错误。 |
| 版本标识 | 代码与构建产物范围。产品版本统一为 `1.1.13-rc1`。Windows 主程序和便携启动器 ProductVersion/FileVersion 均回读为 `1.1.13-rc1`。MSI 的 Windows Installer ProductVersion 使用兼容的数字版本 `1.1.13`，包文件名和应用资源保留 `-rc1`。 |
| FramePacer 与视频分段日志 | 代码与定向测试范围。使用绝对 deadline，并输出采集、编码、发送和客户端解码阶段字段。没有把这些专项结果当作真机 FPS 通过。 |
| 正规安装包 | 本机 MSI 包专项。WiX Toolset 7 生成，未使用 IExpress/SED。管理员提取退出码 0，提取文件 122 个。 |
| 包内组件 | MSI 提取范围。确认包含 `librustdesk.dll`、`desktop_multi_window_plugin.dll`、虚拟显示 DLL、ViGEmBus、USB/IP、usbipd-win、OpenSSH、打印驱动和 `usbmmidd_v2`。 |
| 路径与打包污染检查 | 包专项范围。MSI 和便携包未发现打包机绝对路径、IExpress、`.sed` 或旧 staging 路径。 |
| 候选包目录隔离 | 文件交付范围。使用全新 `MuMuDesk-1.1.13-rc1-stage`，没有覆盖 `1.1.12` 目录。 |

### 仍未真实验证

| 项目 | 根因或下一步 |
| --- | --- |
| 真机拖动 FPS、1% Low、2 秒码率 | 用户实测的 `1.1.12` 仍为约 27 FPS、4941 kbps、H.265，未达到 55 FPS/6000 kbps。本轮只增加了逐段日志和策略修复，未取得新的真机日志，因此不判通过。 |
| 更新覆盖、保留配置、自动重启、失败回滚、卸载 | 当前只完成候选包生成和 MSI 管理员提取。干净 Windows 安装生命周期与现有配置覆盖仍需真机验证。 |
| 生产 Web、贡献节点、积分、热切换及双机功能 | 本轮未修改生产，也没有新的真实双机证据。 |
| 正式 Release | v1.1.13 尚未创建。v1.1.11 和 v1.1.12 已补发稳定版，rc1/rc2 已创建预发布。 |


更新于 2026-12-22。历史 v1.1.12 代码提交为 `2e4c17fbad62bbb9b7308c2bab90085591e70da8`，当前代码提交见顶部。v1.1.12 已补发 GitHub 稳定版 Release。协议版本保持 `1.5.1`，产品版本独立为 `1.1.12`。本机专项证据不能替代 JI 的真机双端验收。

## 已真实通过（限定范围）

| 项目 | 范围与证据 |
| --- | --- |
| 协议/产品版本隔离 | 代码范围。Cargo.toml 协议版本为 `1.5.1`，`PRODUCT_VERSION` 为 `1.1.12`。构建脚本、Flutter 默认值、Windows 资源、更新器测试和 portable packer 已同步。 |
| 采集节拍与定时器 | 代码范围。src/server/video_service.rs 使用绝对 deadline 的 FramePacer，Windows 作用域调用 timeBeginPeriod(1) 并在释放时恢复。日志字段包含 pacing、capture/encode/send timing 和 target_fps。没有真机日志，不能据此宣称 FPS 达标。 |
| FramePacer 帧预算 | 代码与定向测试范围。本轮改为在帧槽开始前等待，再把剩余预算传给 DXGI，编码/发送耗时不再追加完整周期。超时跳过过期槽，FPS 变化重新锚定。FramePacer 定向测试 2/2 通过。未取得真机 wall-clock FPS。 |
| 硬件编码目标帧率 | 代码范围。HwRamEncoderConfig/VRamEncoderConfig 接收 VideoQoS::fps()，初始化日志包含 backend、fps、bitrate、pixel format。真实 D3D pixelbuffer 状态尚未取得。 |
| ABR 与游戏画质 | Rust 定向测试范围。高 FPS/高质量目标使用更快的 ABR 回升步长，游戏档自定义画质为 100%。game_mode 定向测试 11/11 通过。真机拖动指标未验证。 |
| 鼠标合并 | 代码范围。Flutter 鼠标移动值合并并以 8ms 周期发送，按键事件先 flush。未取得真机 125Hz 抓包或拖动 FPS 证据。 |
| 中文提示 | 代码范围。elevated_foreground_window_tip 已通过 translate 映射为中文提示，默认管理员运行说明已包含在文案中。 |
| Windows Release 构建 | 本机构建范围。Rust Release 和 Flutter Windows Release 均成功，日志为 build-release-1.1.12-rust-final.log、build-release-1.1.12-flutter-final.log。项目既有 warning 仍存在，本轮无新增编译错误。 |
| v1.1.12 候选包 | 本机打包范围。WiX Toolset 7 MSI 与 portable EXE 已生成于 C:\Users\Administrator\Downloads\MuMuDesk-1.1.12-stage-b。应用分发目录 121 个文件，MSI 管理员提取 122 个文件，提取退出码 0。未使用 IExpress/SED。 |
| 驱动与组件随包 | 包清单范围。MSI 提取中存在 MuMuDesk.exe、librustdesk.dll、desktop_multi_window_plugin.dll、dylib_virtual_display.dll、ViGEmBus、USB/IP、usbipd-win、usbmmidd_v2、OpenSSH、打印驱动 INF。 |
| 路径清理 | 包专项范围。scripts/verify-no-build-paths.ps1 对分发目录和 MSI 提取目录均 PASS。portable 二进制未发现 IExpress、.sed、本机 RustDesk 路径或 staging 目录字符串。 |
| 更新器资产测试 | Rust 单测范围。MSI/portable 资产名测试 1/1、版本化下载 URL 测试 1/1 通过。 |
| 1080p 编码预算 | Rust 定向测试范围。BR_BEST=2.6，H.265/H.264 1080p Best 预算达到 6Mbps 起点，高 FPS 使用独立 cadence 预算，3Mbps relay cap 仍低于编码初值。scrap bitrate 测试 3/3 通过。该结果不是实机有效吞吐。 |
| 动态 FPS 重建 | 代码范围。VideoQoS FPS 变化现在记录 configured/requested 并触发受控编码器重建，避免只更新 QoS 字段。NVENC/AMF/QSV 运行时重配尚无真机日志。 |
| 编码率失败处理 | 代码范围。RAM/VRAM set_bitrate 错误向上传播，失败保留旧 ratio，成功日志区分 requested_ratio/configured_bitrate_kbps/driver_result。没有把 API 返回当成实测硬件吞吐。 |
| 弹窗生命周期与翻译 | 代码范围。Windows 管理员/UAC/前台权限弹窗按 session+type 去重，取消只关闭同一事件，等待 UAC 不再 dismissAll。`No permission` 和 `elevated_foreground_window_tip` 中文词条已补齐。未取得真机截图。 |

## 代码已改但未真实验证

| 项目 | 当前状态 |
| --- | --- |
| 候选包版本一致性 | 代码与本机产物范围。候选包文件名、MSI ProductVersion、portable 产物和更新器测试使用 1.1.12。v1.1.12 稳定版已创建，但尚未在干净真机完成安装生命周期。 |
| 更新流程 | 代码范围。安装版更新路径使用 MSI 资产，保留已存在的校验和交接逻辑。覆盖升级、自动关闭服务、保留配置、自动重启、失败回滚、卸载和便携版覆盖升级仍未实测。 |
| FramePacer/timeBeginPeriod、D3D 编码、ABR 回升 | 代码和定向测试范围。未取得用户真机的逐段日志，不能确认拖动均值 ≥55 FPS、1% Low ≥48 或 2 秒内 ≥6 Mbps。 |
| 本轮 P0 代码专项 | 定向测试范围。FramePacer 2/2、game_mode 11/11、video_qos 29/29、scrap bitrate 3/3 通过。测试不包含真实 Windows 双机拖动、D3D pixelbuffer、编码器硬件确认或有效视频吞吐。 |

## 未通过或未验证

| 项目 | 根因和下一步 |
| --- | --- |
| 真机拖动性能 | v1.1.11 实测约 35 FPS、目标码率约 3.744 Mbps，低于目标。v1.1.12 仅完成代码和候选包，尚无新真机数据。请用候选包复测并提供采集/编码/传输日志。 |
| 真实 D3D pixelbuffer=false | 尚无运行日志证据。需要真机连接日志明确该字段和解码回读路径。 |
| 生产 Web 首帧、键鼠、剪贴板 | 没有同一生产会话的真实截图和回执。本轮未修改生产服务器，不宣称通过。 |
| 贡献节点、真实流量、积分结算 | 没有可登记的自有公网 hbbr 数据面和真实结算回执，不能使用官方中转、127.0.0.1 或 Tailscale 地址冒充。 |
| 聊天、语音、文件独立窗口 | 代码专项存在，但未取得双端消息、通话、拖动/最小化和文件传输截图。 |
| 安装/覆盖/回滚/卸载 | MSI 管理员提取通过，完整安装生命周期尚未在干净 Windows 和现有配置上验证。 |
| 热切换、4661ms、自适应质量、手柄、文件落盘、权限撤销、无人值守、UAC 安全桌面、被控浮条 | 未取得 JI 真机动态证据。 |
| 生产部署 | 本轮未连接或修改生产服务器，四台中转目录未触碰，阿里上海未加入。 |
| 正式 Release | v1.1.13 稳定版仍待真机拖动、升级覆盖、回滚和卸载证据。rc2 预发布已提供给复测。 |

## 候选包校验

目录：C:\Users\Administrator\Downloads\MuMuDesk-1.1.12-stage-b

```
19556ab080a6c3702494c657ae609806ff0ace7c1338c7f1e25ea0d0080096d0  MuMuDesk-1.1.12-windows-x86_64-install.msi
9ee24f4083c5e8eeac177c889cda9cefa3082a052e7bc975bac2e557ddfdeafd  MuMuDesk-1.1.12-windows-x86_64-portable.exe
```

MSI 由 WiX Toolset 7 生成，未使用 IExpress/SED。最新 MSI 管理员提取退出码 0，提取目录应用文件 121 个，关键 DLL、ViGEmBus、USB/IP、虚拟显示、OpenSSH 和打印驱动资源均存在。候选包使用本轮 Release 构建产物，便携压缩级别为 Brotli 5。未做干净 Windows 的真实安装、覆盖升级、卸载和失败回滚。

## 回归范围

本轮修改覆盖版本单一来源、FramePacer、Windows 定时器、硬件编码 FPS 传递、ABR 日志/回升、游戏画质、鼠标合并、编码预算、动态 FPS 重建、编码率错误传播和中文弹窗生命周期。未修改 libs/hbb_common 子模块，未触碰生产配置，不把任何本机或合成结果写成真机通过。
