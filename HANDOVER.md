# 沐木远控交接

更新于 2026-12-21 11:15 UTC。代码提交为 `9b8988d34312ceb742dc9173a31eed6ef483a7e1`。版本 `1.1.2`，本机 Windows 包构建于 2026-12-21。录像跳过，HDR 仅预览。未复测会话 652，未使用 GitHub Actions 做功能验收，未连接阿里上海，未发送真实邮件。

## 验收口径

只使用三类状态。专项、本机、隔离后端和生产只读回执不能替代两台正常 Windows 电脑的真实会话。每个通过项均带范围。

## 已真实通过

| 项目 | 结果与范围 | 证据 |
| --- | --- | --- |
| 版本上报 | **已真实通过（源码/协议字段范围）**。Cargo、Flutter、Runner、便携打包器、更新器和 Web LoginRequest 统一为 `1.1.2`，不再发送 `1.5.5`。 | `Cargo.toml`、`Cargo.lock`、`flutter/pubspec.yaml`、`flutter/windows/runner/Runner.rc`、`web/remote/src/peer.js` |
| 更新事务 | **已真实通过（Rust 单元/代码审查范围）**。安装版和便携版均校验 Release SHA-256，保留配置目录，替换前创建 `.previous`，复制、服务、打印或启动失败回滚。便携版由更新卡直接“更新并重启”，不再要求用户定位文件。 | `src/mumudesk/update.rs`、`src/platform/windows.rs`、`libs/portable/src/main.rs`，便携测试 6/6 |
| Windows Release 编译 | **已真实通过（本机 Windows Release 编译范围）**。MSVC 构建成功。Rust 仍有既有 16 条 warning，未宣称警告清零。 | `Downloads/MuMuDesk-20261220-local/release-1.1.2/` 历史构建日志 |
| 包内容 | **已真实通过（本机发行目录/打包器内容范围）**。安装包和便携包包含 ViGEmBus、USB/IP、虚拟显示、OpenSSH、SDL3、打印文件和许可证。 | `Downloads/MuMuDesk-20261220-local/release-final-819e5c0/`，安装版和便携版 SHA-256 均为 `e9d44dfda00716356d8f8c8a258438b181dfab86760568a5d7b76a0d376f8aa2` |
| 地址簿与设备去重 | **已真实通过（本机接口回归范围）**。空分组保留，设备响应多种 envelope 均能解析，按 UUID 去重，地址簿密码不上传。目录选择器兼容 `id` 与 `node_id`。 | `web/frontend/js/app.js`、`flutter/lib/desktop/mumudesk/mumudesk_directory_card.dart`，后端 22/22 |
| 积分回执解析 | **已真实通过（本机字段兼容范围）**。余额、流水和商品兼容 `balance`、`entries`、`products`、`data`，缺少可选商品不会遮蔽余额和流水。 | `flutter/lib/desktop/mumudesk/mumudesk_points.dart`、`web/frontend/js/app.js` |
| 连接状态与被控残留 | **已真实通过（本机 Flutter/CM 状态范围）**。连接失败清理旧 FPS/延迟/码率，关闭连接立即清除授权连接标记，游戏状态缺失返回结构化 unavailable，避免 Bad state。 | `src/server/connection.rs`、`src/flutter_ffi.rs`，定向测试 1 passed，既有 Flutter 针对性测试 17 passed |
| Web 计量字段 | **已真实通过（本机 Web 会话组件范围）**。usage route 取服务端 authorize 回执的 `official/contributor/direct`，不再发送无效 `relay`。 | `web/remote/src/session.js`，Web 组件 48/48 |
| Web 组件 | **已真实通过（本机 JavaScript 组件范围）**。剪贴板、文件、键鼠、WebRTC/WSS、身份链、H.264、重试和 zstd 测试通过。 | `Downloads/MuMuDesk-20261220-local/web-session-natural-exit-20261221.txt`，48 passed |
| QoS 防重复限速 | **已真实通过（本机 Rust 专项范围）**。relay cap 以首个未限速编码码率为基准，避免每个 tick 重复压低。 | `src/server/video_qos.rs`，`signed_relay_bandwidth_cap_reduces_encoder_ratio` 1 passed |
| 生产静态前端与目录 | **已真实通过（A1 备份后部署与公开回读范围）**。已将仓库静态树部署到 A1，部署前备份为 `/opt/mumudesk-backups/console-before-v112-20261221-093448.tgz`。现场 `/remote/src/session.js` SHA-256 为 `4d5f553aa8b07601c3cf301bd59a40ee720b3561ecc2f92cb1c41845a241ac1b`。首页与 `/remote/` 返回 200，签名目录 schema=2 revision=5 且恰有四台节点。 | `Downloads/MuMuDesk-20261220-local/delivery-v112/production-readback.txt` |
| 中转目录探测策略 | **已真实通过（源码专项范围）**。探测超时、拒绝、错误和未测节点保留为连接兜底候选，界面明确“不代表节点离线”。E2 服务端未修改。 | `src/mumudesk/relay.rs`、`flutter/lib/desktop/mumudesk/mumudesk_directory_card.dart`，专项测试 3/3 |
| A1 生产回读 | **已真实通过（Tailscale 只读/端口回读范围）**。A1、QClaw、华为上海、E2 目录正好四台，无阿里节点。A1 API、控制台和 `/remote/` HTTP 200。 | A1 Tailscale 回读，目录 revision=5 |

## 未通过

| 项目 | 根因和下一步 |
| --- | --- |
| GitHub v1.1.2 Release | **已真实通过（GitHub 公开 Release 资产范围）**。正式 Release 已发布，包含安装版、便携版和 `SHA256SUMS.txt`，资产状态为 uploaded，安装版与便携版 SHA-256 均为 `e9d44dfda00716356d8f8c8a258438b181dfab86760568a5d7b76a0d376f8aa2`。Windows 文件未签名。 | `https://github.com/mumu922/mumudesk-client/releases/tag/v1.1.2` |
| 生产 Web 首帧、键鼠、剪贴板 | **未通过（生产真实双端范围）**。WSS 已真实到 ready，当前浏览器已停在被控端普通授权，尚无首帧、键鼠和剪贴板同会话截图。此前签名失败根因已定位为 A1 hbbs `mumu922` 记录被旧 RustDesk 实例的 `f9b9…064c` 公钥持续覆盖，当前 MuMuDesk 配置为 `8624…2380`。已做备份 `/opt/mumudesk-backups/hbbs-db-before-web-key-repair-20261221-185629.sqlite3`，但旧实例仍在注册，不能把临时映射写成通过。下一步是停止旧实例或让 Lux 清理重复注册后，再点普通接受抓证据。 |
| 贡献节点、心跳和积分结算 | **未通过（生产范围）**。生产 `GET /api/contributor/me` 仍为 `enabled=false,status=stopped`，不能冒充官方节点或虚构 endpoint、流量、积分。需要用户主动开启真实自有节点并取得 heartbeat 及 A/B/C usage/ledger 回执。 |
| 中转手选、自动故障切换、热切换 | **未通过（真实双机范围）**。当前控制端目录测速和排序有专项测试，但 PunchHoleRequest 没有携带 relay node 字段，被控端首轮仍固定 QClaw。一次性 switch_code 失败后不能安全复用到下一节点，热切换是 Close + 新 io_loop 的有损重连，不是无缝迁移。需 Lux/hbbs 增加受签名 node_id/relay ticket 和切换握手。 |
| 4661ms 高延迟 | **未通过（真实复现范围）**。本机未复现 4661ms，QoS 防重复限速已修但没有两台正常电脑经中转的实测延迟/FPS/带宽证据。 |
| 手柄、文件落盘、权限撤销、无人值守 | **未通过（真实双机范围）**。包内依赖已检查，但尚未完成两台正常 Windows 的截图和文件 SHA-256、权限撤销、无人值守证据。 |

## 本机测不了

| 项目 | 缺失条件 |
| --- | --- |
| 异网打洞和真实中转 | 缺第二条真实网络及两台正常 Windows。 |
| 生产 Web 端到端 | 缺在线被控端邀请回执、真实首帧截图和同会话操作证据。 |
| 贡献节点收益 | 缺用户主动开启的自有 endpoint/public_key、受管 hbbr 数据面和 A/B/C 同时在线。 |
| QClaw、华为上海、E2 运行状态 | A1 目录和从 A1 的端口回读均显示四节点在目录中。三台独立主机的服务进程未改动，QClaw/华为 SSH 密钥不可用，不能把独立服务状态写成已登录验证。 |

## 给 Lux 的部署事项

1. 部署最终仓库静态树到 A1 `/opt/mumudesk-console/frontend/`，保留并回读备份和 `SHA256SUMS`。
2. 为在线 Windows 被控端下发一次性 `web_invitation`，必须包含 `session_id`、`peer_id`、`peer_addr`、`signal_ticket`、可选 `relay_ticket`、`direct_only`、`signed_id_pk`，核销后失效。
3. 扩展 hbbs/PunchHole 协议，让控制端选定的签名 `node_id` 传给被控端，并在双方 RelayResponse 中确认同一节点。无缝热切换需要新传输 ready 后再原子切换。
4. 提供真实贡献节点自有端点的心跳、流量和账本回执。阿里上海不得加入目录或运行 hbbr。

## 明确未做

没有把本机专项、隔离接口、WSS 101、同机回环或静态截图写成生产双端通过。已公开发布 v1.1.2 Release。正式包发布不代表生产双端验收完成，真机未通过项仍按下表保留。





`n



