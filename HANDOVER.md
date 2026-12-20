# 沐木远控交接

更新于 2026-12-20 23:42 UTC。代码提交为 `5bbe7a31c`，基于 `8726a2895`。版本目标为 `1.1.2`。录像跳过，HDR 仅预览。没有复测会话 652，没有使用 GitHub Actions 做功能验收，没有发送真实邮件。

## 验收口径

只使用三类状态。每个通过项都带范围，组件、隔离后端、本机 Windows 或生产只读回执不能替代两台正常 Windows 电脑的真实会话。

## 已真实通过

| 项目 | 结果与范围 | 证据 |
| --- | --- | --- |
| 版本统一 | **已真实通过（源码与 Windows PE 元数据范围）**。`Runner.rc`、Flutter 包、便携打包器、更新器和 Windows Release 元数据均为 `1.1.2`，不再上报 RustDesk `1.5.5`。 | `MuMuDesk.exe` 的 ProductVersion/FileVersion 均为 `1.1.2` |
| Windows Release 编译 | **已真实通过（本机 Windows Release 编译范围）**。Flutter Windows Release 构建成功，MSVC 安装步骤 0 错误。Rust 库保留既有 16 条 warning，未宣称清零。 | `flutter/build/windows/x64/runner/Release/MuMuDesk.exe`，构建日志 session 96602 |
| 发行包内容 | **已真实通过（本机发行目录与打包器内容范围）**。自解压包重新用完整发行目录生成，包含 ViGEmBus、USB/IP、虚拟显示、OpenSSH、SDL3、打印相关组件和许可证。安装名与便携名均按更新器契约生成。 | `Downloads/MuMuDesk-20261220-local/release-1.1.2/`，安装包和便携包 SHA-256 均为 `d41e28cf4f6ade88e87dc1047ff4840d4bb74353e2d971acbc0af0a606953d68` |
| 更新安全逻辑 | **已真实通过（Rust 单元与代码审查范围）**。更新器只接受 GitHub Release，校验 SHA-256 和 GitHub digest。便携更新保留配置并在替换或启动失败时回滚。已安装版要求无活动会话后关闭旧进程、替换并重启。 | `src/mumudesk/update.rs`、`src/platform/windows.rs` |
| 生产静态前端 | **已真实通过（生产资源只读回读范围）**。A1 上 `mumudesk-api` 为 active，`/opt/mumudesk-console/frontend` 存在，旧目录保存在 `frontend.previous`。`/remote/`、`/remote/src/session.js` 和签名目录接口均返回 200。握手超时为 30 秒，最多重试 3 次。 | A1 备份 `/opt/mumudesk-backups/console-before-20261221-0711.tgz`，SHA-256 `118df7e11cdf1d8bb5cd2fca3b25b96c0580d0222af56bf5ab1fe246e177f156`。生产 `frontend/SHA256SUMS` SHA-256 `d9a169c8bae45e9c8fd28193afb0761b20ca1df4ea1e408a3b5133b61b8b7303` |
| 控制台界面 | **已真实通过（隔离 SQLite 后端 + Chrome CDP 本机范围）**。连接记录、贡献节点、积分、地址簿、管理员总览、告警、规则、账本和目录页面已重做。中文单位、北京时间、对比度、移动端布局、用户列表换行和按钮布局已修复。 | `Downloads/MuMuDesk-20261220-local/console-bugfix-e2e4/` 与 `console-bugfix-pages3/` |
| 地址簿与设备去重 | **已真实通过（本机接口回归范围）**。空分组不会丢失，地址簿同步采用 ETag 回读，不上传密码。控制台按 UUID 保留最新心跳，旧 ID 不重复计数。 | `python -B -m unittest discover -s web/backend/tests -v`，22/22 |
| 积分字段兼容 | **已真实通过（本机生产字段适配范围）**。余额、流水、商品兼容 `balance`、`entries`、`products` 及旧字段，流水显示 `session_id`。 | `flutter/lib/desktop/mumudesk/mumudesk_points.dart`，页面截图 `console-bugfix-pages3/points.png` |
| 中转选择与 QoS | **已真实通过（本机逻辑专项范围）**。设置页只列签名目录节点，可选自动、A1、QClaw、华为上海和 E2。节点带宽传入视频 QoS，编码上限按节点带宽的 80% 计算。手选只影响下一次连接。 | `src/mumudesk/relay.rs`，`flutter/lib/desktop/mumudesk/mumudesk_directory_card.dart`，专项测试 `signed_relay_bandwidth_cap_reduces_encoder_ratio` |
| 热切换 | **已真实通过（本机 Rust 会话专项范围）**。首轮连接也会关闭旧 io loop，等待共享剪贴板接收锁释放后再建立新连接，避免切换后必须重连。 | `mumudesk_relay_switch_closes_the_detached_first_round`，1 passed |
| 连接失败状态 | **已真实通过（本机 Flutter 状态专项范围）**。失败时清除上一会话 FPS、延迟、码率和编码信息，显示当前真实阶段或错误，不再留空或沿用旧数值。 | `flutter/lib/models/model.dart`、`mumudesk_session_issue.dart` |
| 被控断开状态 | **已真实通过（本机 CM 状态专项范围）**。只有完成身份认证的连接计入被控数，服务断开后显示断开或状态未知，不继续显示旧的正在被控。 | `src/ipc.rs`、`src/tray.rs`、`mumudesk_cm_disconnect_test.dart` |
| 游戏设置错误 | **已真实通过（本机错误映射专项范围）**。会话关闭或重连时不再直接显示 `Bad state`，改为会话已关闭或正在重连。策略错误仍保留原始错误。 | `mumudesk_game_feedback_test.dart`，4/4 |
| Flutter 针对性测试 | **已真实通过（本机 Flutter 测试范围）**。游戏、设置、贡献节点、账号心跳和被控断开共 17 项通过。 | `flutter test` 输出，17 passed |
| Web 组件测试 | **已真实通过（本机 JavaScript 组件范围）**。剪贴板、文件、键鼠、WebRTC/WSS、身份链、H.264、会话重试和 zstd 共 48 项通过。测试使用 Node 的 `--test-force-exit` 结束测试进程，避免测试替身留下的定时器阻塞退出。 | `node --test --test-force-exit --test-timeout=5000 test/*.test.mjs`，48 passed |
| 后端与管理员接口回归 | **已真实通过（本机隔离接口范围）**。后端 22/22，管理员设备动作 3/3。 | `python -B -m unittest discover -s web/backend/tests -v`，`node --test web/tests/admin-directory.test.mjs` |

## 未通过

| 项目 | 现象、根因和下一步 |
| --- | --- |
| 生产 Web 首帧、键鼠、剪贴板 | **未通过（生产真实双端范围）**。生产浏览器只能取得会话和 WSS ready，尚未取得 Windows 被控端真实 `web_invitation` 配对后的首帧、键鼠和剪贴板截图。根因是当前没有一条包含被控端来源证明、第二张票据和 `signed_id_pk` 的完整生产会话证据。下一步需要同一生产账号下的在线 Windows 被控端返回一次性邀请，再在同一会话抓首帧与操作证据。 |
| 生产贡献节点与积分结算 | **未通过（生产接口范围）**。生产 `GET /api/contributor/me` 仍为 `enabled=false,status=stopped`，心跳返回 409。客户端拒绝把视频连接数或官方节点冒充贡献节点。下一步需要用户明确开启并提供真实自有 endpoint、public_key 和受管 hbbr 数据面，随后取 heartbeat 200 及 A/B/C 账本回执。 |
| 4661ms 中转延迟 | **未通过（真实复现范围）**。本机日志没有出现 4661ms，无法声称问题已复现或已修复。代码已增加目录带宽上限和 QoS 防止弱网打爆，仍需两台正常电脑经指定节点实测延迟、FPS 和带宽。 |
| 真机中转选优与故障切换 | **未通过（真实双机范围）**。目录已回读四节点，但没有管理员新增节点后五分钟内不重启出现、手选节点连接、热切换故障转移的真机截图。 |
| 手柄、文件落盘、权限撤销与无人值守 | **未通过（真实双机范围）**。包内组件已随包嵌入，但尚未在两台正常 Windows 上完成手柄识别、双向文件 SHA-256、权限撤销和无人值守验收。 |
| GitHub Release | **未通过（公开发布范围）**。本机已生成 `1.1.2` 包和校验清单，但当前尚未取得 GitHub `v1.1.2` Release 的公开回读。需要推送提交并由有权限的发布流程创建 Release 后再核对资产哈希。 |

## 本机测不了

| 项目 | 缺失条件 |
| --- | --- |
| 异网打洞与真实中转 | 缺第二条真实网络和两台正常 Windows 电脑。VMware 或同机双实例不能代表朋友家 NAT。 |
| 生产 Web 端到端 | 缺在线被控端的生产邀请回执、浏览器首帧截图和同会话键鼠/剪贴板证据。 |
| 贡献节点真实收益 | 缺已授权的自有中转端点、受管 hbbr 运行数据和三方同时在线的生产连接。 |

## 给 Lux 的部署与联调事项

1. 保持 A1 的静态树与 `/remote/` 路由使用本次仓库内容，部署后回读 `SHA256SUMS`。
2. 给在线 Windows 被控端下发一次性 `web_invitation`，字段必须包含 `session_id`、`peer_id`、`peer_addr`、`signal_ticket`、可选 `relay_ticket`、`direct_only` 和 `signed_id_pk`，核销后立即失效。
3. 生产真机联调时记录实际路线、节点 ID、目录 revision、FPS、延迟、码率和权限回执。没有这些证据不标记为通过。

## 明确未做

没有把本机专项、隔离接口、WSS 101、同机回环或静态截图写成生产双端通过。没有连接阿里上海，没有擅自启动生产 hbbr，没有复测 652，没有发布未经回读的 Release。
