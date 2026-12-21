# 沐木远控交接

更新于 2026-12-21 14:24 UTC。功能代码提交为 `d270b1f590395d2361eb89873e26153023d53159`（本轮版本为 `1.1.4`）。Windows Release 已重新编译并生成安装/便携单文件包和 SHA256SUMS，GitHub Release `v1.1.4` 已发布并回读三项资产。录像跳过，HDR 仅预览。未复测会话 652，未使用 GitHub Actions 做功能验收，未连接阿里上海，未修改 E2 服务端。

## 验收口径

只使用三类状态。专项、本机、隔离后端和生产只读回执不能替代两台正常 Windows 电脑的真实会话。每个通过项均带范围，生产接口返回 `online` 也不能代替真实数据面和流量结算。

## 已真实通过

| 项目 | 结果与范围 | 证据 |
| --- | --- | --- |
| 中转目录 | **已真实通过（生产只读回读范围）**。`GET /api/relay/nodes?schema=2` 返回 revision=5，恰有 A1、QClaw、华为上海、E2 四台，无阿里上海。 | `https://desk.521015.xyz/api/relay/nodes?schema=2`，2026-12-21 回读 |
| 四台中转 TCP 可达 | **已真实通过（本机 Tailscale TCP 探测范围）**。A1、QClaw、华为上海、E2 的 TCP 21117 和 21119 均 `TcpTestSucceeded=True`。这证明路径可达，不等价于客户端当前版本已显示正确。 | 本轮 Tailscale `Test-NetConnection` 回读，证据文件 `Downloads/MuMuDesk-20261220-local/production-readback-20261221-1237.txt` |
| 中转探测修复 | **已真实通过（源码专项范围）**。探测始终补齐端口、保留超时或拒绝节点作为连接兜底、去重同 endpoint，并把失败显示为“探测失败，不代表节点离线”。E2 服务端未修改。 | `src/mumudesk/relay.rs`、`flutter/lib/desktop/mumudesk/mumudesk_directory_card.dart`，`mumudesk::relay::tests` 2/2 |
| Web 视频停滞恢复 | **已真实通过（本机 Web 组件范围）**。连续无解码输出会请求关键帧，持续停滞时重建解码器并清理计时。 | `web/remote/src/video.js`，Web 测试 48/48 |
| WebRTC 无候选对中继兜底 | **已真实通过（本机 Web 组件范围）**。直连在信令阶段超时且仍未建立传输时会申请授权的 WSS 中继，已覆盖无候选对回归测试。已建立传输后的断开仍按失败处理，不静默降级。 | `web/remote/src/session.js`、`web/remote/test/session.test.mjs`，Web 测试 49/49 |
| 控制台总览与积分显示 | **已真实通过（本机前端/隔离后端范围）**。总览已覆盖常见英文统计字段并对未知下划线字段做中文兜底，服务端时间转为北京时间，积分统一保留两位小数。 | `web/frontend/js/app.js`，后端测试 22/22 |
| 管理后台表格对齐 | **已真实通过（本机前端样式范围）**。用户列表新增固定表格列宽，状态列居中，操作列统一左对齐并允许按钮换行，邮箱允许安全换行，移动端仍使用卡片式字段布局。 | `web/frontend/css/mumu.css`、`web/frontend/js/app.js` |
| 贡献离线告警恢复 | **已真实通过（本机前端/隔离后端范围）**。管理员告警接口按 `online_until` 实时计算，heartbeat 后告警返回空，管理页每 30 秒自动刷新。 | `web/backend/tests/test_api.py`，`test_15_local_contributor_state_requires_isolated_receipts` |
| 贡献开关与心跳 | **已真实通过（生产 API 状态和心跳回执范围）**。使用已有登录账号、现有服务端 endpoint 与 public_key 和本机真实 `active_count=0`，PUT 后服务端返回 `enabled=true,status=starting`，随后 heartbeat 返回 `enabled=true,status=online`、`online_until`、`last_heartbeat_at`，没有伪造流量。 | 生产 `PUT /api/contributor/me`、`POST /api/contributor/heartbeat` 回执，2026-12-21 |
| 设备版本上报 | **已真实通过（生产控制台设备字段范围）**。生产 /api/console/devices 回读 mumu922 的版本为 1.1.2，在线字段为 true。源码与新包已统一为 1.1.4，生产设备尚未安装新包。 | 生产 /api/console/devices 回执，2026-12-21；源码版本常量与 Release 构建 |

## 未通过

| 项目 | 根因和下一步 |
| --- | --- |
| 生产 Web 首帧、键鼠、剪贴板 | **未通过（生产真实双端范围）**。最新日志收敛为 WebRTC `pingAllCandidates called with no candidate pairs`，mDNS 禁用、169.254 地址不可绑定，STUN server-reflexive candidate 失败，随后旧路径等待超时。代码已补信令阶段超时转 WSS 中继，但尚未重新部署并取得真实首帧截图、键鼠回显或剪贴板双向证据，因此不判通过。下一步由 Lux 部署本轮 Web 树后再用在线被控端复测。 | `C:\Users\Administrator\AppData\Roaming\MuMuDesk\log\MuMuDesk_rCURRENT.log`，生产页面“对方已授权，30 秒内未收到可绘制的首帧” |
| 贡献节点进入目录 | **未通过（生产真实数据面范围）**。A1 官方 hbbr 正在监听 21117/21119，但当前账号登记的自有 endpoint 是不可达 IPv6，不能把 A1 官方节点冒充贡献节点。生产接口仍需真实可登记 endpoint、持续 heartbeat 和目录回读。 | A1 Tailscale 回读 `hbbr` 进程与 21117/21119 监听，生产贡献回执、签名目录 revision=5 |
| 贡献积分结算 | **未通过（生产真实使用范围）**。当前真实 `active_count=0`、流量为 0、积分为 0，没有 B 经 A 连 C 的消费者会话，不能伪造非零账本。下一步需要真实消费者经过该贡献节点后回读 consumer/contributor usage 和 ledger 三处一致。 | 贡献状态回执 `today_bytes=0,today_points=0` |
| 热切换、4661ms、异网双机 | **未通过（真实双机范围）**。本轮只有 Tailscale 端口回读和源码专项，没有第二条真实网络、热切换截图或 4661ms 修复后的数据。 | 缺两台正常 Windows 和异网测试条件 |

## 本机测不了

| 项目 | 缺失条件 |
| --- | --- |
| 生产 Web 截图取证 | 本轮 Computer Use 被物理 Escape 停止，缺可继续操作的浏览器会话，因此没有首帧、键鼠、剪贴板截图。 |
| 贡献节点真实收益 | 当前账号没有可达的自有 hbbr endpoint，且没有真实消费者经过贡献节点。 |
| 手柄、文件落盘、权限撤销、无人值守 | 缺两台正常 Windows 的同会话截图和 SHA-256 或权限回执。 |

## 生产回读与安全记录

- Tailscale 节点回读为 A1 `100.90.26.27`、QClaw `100.113.27.89`、华为上海 `100.86.105.26`、E2 `100.116.78.116` 在线。
- 本轮未登录服务器 shell、未修改四台中转或 A1 后端，未接触生产私钥，未向仓库写入 token、密码或邀请码。
- 本轮已部署 Web 静态树，部署前备份为 `/opt/mumudesk-backups/console-before-v113-20261221-132416.tgz`，SHA256 `1510bdacafd5d3db673698d0da81a37ecf74513525f30b34bb18f306bda5a412`。

### 2026-12-21 13:30 生产 Web 复测

- **未通过（生产真实双端范围）**。已在部署新静态树后，用在线 `mumu922` 发起真实浏览器会话。浏览器与被控端均进入授权流程，被控端弹出普通授权窗并点击“接受”，页面显示 `WSS 中转` 和实际 relay ID，随后显示“对方已接受，等待首帧”，但 30 秒后仍回到“对方已授权，30 秒内未收到可绘制的首帧”，FPS/码率/画面/键鼠权限/目录版本仍为空，键鼠与剪贴板按钮保持禁用。没有首帧、键鼠或剪贴板证据，因此不判通过。
- **根因证据**。`MuMuDesk_rCURRENT.log` 同一时间段仍记录 `pingAllCandidates called with no candidate pairs`、mDNS disabled、多个 `169.254.*` 地址 `os error 10049`、STUN `deadline has elapsed`，并在授权后出现 SRTP/DTLS 未建立，最终无帧超时。WSS 信令和授权已成功，卡在媒体传输/解码前的 ICE/DTLS 建链。
- 本轮 A1 静态文件已备份并部署，首页与 `/remote/` 返回 200，目录回读仍为 revision=5 的四台节点且无阿里。部署只涉及静态前端，未改 A1 后端或四台 hbbr。

## 下一步

1. Lux 部署包含 WSS fallback 的静态 Web 树，重新执行生产 Web 普通授权会话，拿到真实首帧、FPS、延迟、码率、中转节点、目录版本、键鼠和剪贴板截图。
2. 为贡献账号提供真实可达 hbbr 数据面，再验证目录出现和 A、B、C 计量回执。
3. 上传并回读 v1.1.4 Release 的安装包、便携包和 SHA256SUMS，随后由使用者安装新包复测真实 Web 会话。

## 明确未做

没有把本机专项、Tailscale TCP 探测、WSS 101、服务端 `online` 状态、同机回环或静态截图写成生产双端通过。v1.1.4 本机产物位于 `release-1.1.4/`，包含安装包、便携包、`SHA256SUMS.txt` 和安装说明。v1.1.4 已上传 GitHub Release。最新本机验证为 Web 49/49、后端 22/22，Windows Release 构建成功。管理告警由 `online_until` 实时计算，贡献节点恢复心跳后下一次刷新自动消失。





