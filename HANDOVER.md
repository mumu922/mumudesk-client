# 沐木远控交接

更新于 2026-12-22。当前工作树包含 v1.1.12 候选包改动，尚未创建正式 GitHub Release。协议版本保持 `1.5.1`，产品版本独立为 `1.1.12`。本机专项证据不能替代 JI 的真机双端验收。

## 已真实通过（限定范围）

| 项目 | 范围与证据 |
| --- | --- |
| 协议/产品版本隔离 | 代码范围。Cargo.toml 协议版本为 `1.5.1`，`MUMUDESK_VERSION` 为 `1.1.12`。构建脚本、Flutter 默认值、Windows 资源、更新器测试和 portable packer 已同步。 |
| 采集节拍与定时器 | 代码范围。src/server/video_service.rs 使用绝对 deadline 的 FramePacer，Windows 作用域调用 timeBeginPeriod(1) 并在释放时恢复。日志字段包含 pacing、capture/encode/send timing 和 target_fps。没有真机日志，不能据此宣称 FPS 达标。 |
| 硬件编码目标帧率 | 代码范围。HwRamEncoderConfig/VRamEncoderConfig 接收 VideoQoS::fps()，初始化日志包含 backend、fps、bitrate、pixel format。真实 D3D pixelbuffer 状态尚未取得。 |
| ABR 与游戏画质 | Rust 定向测试范围。高 FPS/高质量目标使用更快的 ABR 回升步长，游戏档自定义画质为 100%。game_ 定向测试 17/17 通过。真机拖动指标未验证。 |
| 鼠标合并 | 代码范围。Flutter 鼠标移动值合并并以 8ms 周期发送，按键事件先 flush。未取得真机 125Hz 抓包或拖动 FPS 证据。 |
| 中文提示 | 代码范围。elevated_foreground_window_tip 已通过 translate 映射为中文提示，默认管理员运行说明已包含在文案中。 |
| Windows Release 构建 | 本机构建范围。Rust Release 和 Flutter Windows Release 均成功，日志为 build-release-1.1.12-rust-final.log、build-release-1.1.12-flutter-final.log。项目既有 warning 仍存在，本轮无新增编译错误。 |
| v1.1.12 候选包 | 本机打包范围。WiX Toolset 7 MSI 与 portable EXE 已生成于 C:\Users\Administrator\Downloads\MuMuDesk-1.1.12-stage-b。应用分发目录 121 个文件，MSI 管理员提取 122 个文件，提取退出码 0。未使用 IExpress/SED。 |
| 驱动与组件随包 | 包清单范围。MSI 提取中存在 MuMuDesk.exe、librustdesk.dll、desktop_multi_window_plugin.dll、dylib_virtual_display.dll、ViGEmBus、USB/IP、usbipd-win、usbmmidd_v2、OpenSSH、打印驱动 INF。 |
| 路径清理 | 包专项范围。scripts/verify-no-build-paths.ps1 对分发目录和 MSI 提取目录均 PASS。portable 二进制未发现 IExpress、.sed、本机 RustDesk 路径或 staging 目录字符串。 |
| 更新器资产测试 | Rust 单测范围。MSI/portable 资产名测试 1/1、版本化下载 URL 测试 1/1 通过。 |

## 代码已改但未真实验证

| 项目 | 当前状态 |
| --- | --- |
| 候选包版本一致性 | 代码与本机产物范围。候选包文件名、MSI ProductVersion、portable 产物和更新器测试使用 1.1.12。尚未创建正式 Release，也未在干净真机完成安装生命周期。 |
| 更新流程 | 代码范围。安装版更新路径使用 MSI 资产，保留已存在的校验和交接逻辑。覆盖升级、自动关闭服务、保留配置、自动重启、失败回滚、卸载和便携版覆盖升级仍未实测。 |
| FramePacer/timeBeginPeriod、D3D 编码、ABR 回升 | 代码和定向测试范围。未取得用户真机的逐段日志，不能确认拖动均值 ≥55 FPS、1% Low ≥48 或 2 秒内 ≥6 Mbps。 |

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
| 正式 Release | 按当前要求暂不发布。候选包可供用户覆盖安装复测，正式 Release 待真机结果。 |

## 候选包校验

目录：C:\Users\Administrator\Downloads\MuMuDesk-1.1.12-stage-b

```
2e4bd7da8e85f88534b6ada9cb16cd614e94e1be38567e1381dfc68d2be328d6  MuMuDesk-1.1.12-windows-x86_64-install.msi
c6cc1e42d41f2ea1fd26f4f11b471acd5cce3d42968d1015d6c2d023f4668a58  MuMuDesk-1.1.12-windows-x86_64-portable.exe
```

## 回归范围

本轮修改覆盖版本单一来源、FramePacer、Windows 定时器、硬件编码 FPS 传递、ABR 日志/回升、游戏画质、鼠标合并和中文提示。未修改 libs/hbb_common 子模块，未触碰生产配置，不把任何本机或合成结果写成真机通过。
