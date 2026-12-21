# 沐木远控交接

更新于 2026-12-21 12:36 UTC。功能代码提交为 `2227e8af943c29efd4606b36fa643802b6f5b001`，文档最新提交为 `d60ccde8091027eca5ede5268bd29280bdfbb2dd`。版本仍为 `1.1.2`，本轮没有改版本号，也没有重新打包或发布。录像跳过，HDR 仅预览。未复测会话 652，未使用 GitHub Actions 做功能验收，未连接阿里上海，未修改 E2 服务端。

## 验收口径

只使用三类状态。专项、本机、隔离后端和生产只读回执不能替代两台正常 Windows 电脑的真实会话。每个通过项均带范围，生产接口返回 `online` 也不能代替真实数据面和流量结算。

## 已真实通过

| 项目 | 结果与范围 | 证据 |
| --- | --- | --- |
| 中转目录 | **已真实通过（生产只读回读范围）**。`GET /api/relay/nodes?schema=2` 返回 revision=5，恰有 A1、QClaw、华为上海、E2 四台，无阿里上海。 | `https://desk.521015.xyz/api/relay/nodes?schema=2`，2026-12-21 回读 |
| 四台中转 TCP 可达 | **已真实通过（本机 Tailscale TCP 探测范围）**。A1、QClaw、华为上海、E2 的 TCP 21117 和 21119 均 `TcpTestSucceeded=True`。这证明路径可达，不等价于客户端当前版本已显示正确。 | 本轮 Tailscale `Test-NetConnection` 回读，证据文件 `Downloads/MuMuDesk-20261220-local/production-readback-20261221-1237.txt` |
| 中转探测修复 | **已真实通过（源码专项范围）**。探测始终补齐端口、保留超时或拒绝节点作为连接兜底、去重同 endpoint，并把失败显示为“探测失败，不代表节点离线”。E2 服务端未修改。 | `src/mumudesk/relay.rs`、`flutter/lib/desktop/mumudesk/mumudesk_directory_card.dart`，`mumudesk::relay::tests` 2/2 |
| Web 视频停滞恢复 | **已真实通过（本机 Web 组件范围）**。连续无解码输出会请求关键帧，持续停滞时重建解码器并清理计时。 | `web/remote/src/video.js`，Web 测试 48/48 |
| 贡献开关与心跳 | **已真实通过（生产 API 状态和心跳回执范围）**。使用已有登录账号、现有服务端 endpoint 与 public_key 和本机真实 `active_count=0`，PUT 后服务端返回 `enabled=true,status=starting`，随后 heartbeat 返回 `enabled=true,status=online`、`online_until`、`last_heartbeat_at`，没有伪造流量。 | 生产 `PUT /api/contributor/me`、`POST /api/contributor/heartbeat` 回执，2026-12-21 |
| 设备版本上报 | **已真实通过（生产控制台设备字段范围）**。生产 /api/console/devices 回读 mumu922 的版本为 1.1.2，在线字段为 true。 | 生产 /api/console/devices 回执，2026-12-21 |

## 未通过

| 项目 | 根因和下一步 |
| --- | --- |
| 生产 Web 首帧、键鼠、剪贴板 | **未通过（生产真实双端范围）**。被控端日志确认 WSS、邀请、DXGI/GDI、H.264、NVIDIA NVENC 均启动过，但当前会话仍出现 `Failed to receive public key` 或 `deadline has elapsed`。浏览器取证在本轮被物理 Escape 中止，没有首帧截图、键鼠回显或剪贴板双向证据，因此不判通过。下一步需重新打开浏览器会话并完成普通授权，在同一会话保存首帧和操作截图。 | `C:\Users\Administrator\AppData\Roaming\MuMuDesk\log\MuMuDesk_r2026-12-21_20-16-49.log`，`Web invitation session failed` 行 |
| 贡献节点进入目录 | **未通过（生产目录和真实数据面范围）**。API 状态为 `enabled=true,status=online`，但签名目录仍只有四台官方中转，没有贡献节点。自有 endpoint `[2409:...]:21117` 的本机 TCP 探测失败，不能把 heartbeat 误写成可用贡献节点。下一步需要在本机启动并保持真实 hbbr 数据面，或由 Lux 提供可达的自有端点后再做目录和连接验收。 | 生产目录 revision=5、贡献 `GET /api/contributor/me` 回执、TCP 探测失败 |
| 贡献积分结算 | **未通过（生产真实使用范围）**。当前真实 `active_count=0`、流量为 0、积分为 0，没有 B 经 A 连 C 的消费者会话，不能伪造非零账本。下一步需要真实消费者经过该贡献节点后回读 consumer/contributor usage 和 ledger 三处一致。 | 贡献状态回执 `today_bytes=0,today_points=0` |
| 热切换、4661ms、异网双机 | **未通过（真实双机范围）**。本轮只有 Tailscale 端口回读和源码专项，没有第二条真实网络、热切换截图或 4661ms 修复后的数据。 | 缺两台正常 Windows 和异网测试条件 |

## 本机测不了

| 项目 | 缺失条件 |
| --- | --- |
| 生产 Web 截图取证 | 本轮 Computer Use 被物理 Escape 停止，缺可继续操作的浏览器会话，因此没有首帧、键鼠、剪贴板截图。 |
| 贡献节点真实收益 | 当前本机没有监听 21117/21119 的 hbbr 数据面，且没有真实消费者连接。 |
| 手柄、文件落盘、权限撤销、无人值守 | 缺两台正常 Windows 的同会话截图和 SHA-256 或权限回执。 |

## 生产回读与安全记录

- Tailscale 节点回读为 A1 `100.90.26.27`、QClaw `100.113.27.89`、华为上海 `100.86.105.26`、E2 `100.116.78.116` 在线。
- 本轮未登录服务器 shell、未修改四台中转或 A1 后端，未接触生产私钥，未向仓库写入 token、密码或邀请码。
- 已有前轮 A1 静态树备份仍为 `/opt/mumudesk-backups/console-before-v112-20261221-093448.tgz`。本轮没有新的服务端部署，因此没有新增备份。

## 下一步

1. 重新执行一次生产 Web 普通授权会话，拿到真实首帧、FPS、延迟、码率、中转节点、目录版本、键鼠和剪贴板截图。
2. 为贡献节点提供真实可达 hbbr 数据面，再验证目录出现和 A、B、C 计量回执。
3. 统一验收通过后再升版本、构建和发布新包。

## 明确未做

没有把本机专项、Tailscale TCP 探测、WSS 101、服务端 `online` 状态、同机回环或静态截图写成生产双端通过。正式包和 Release 未因本轮代码变更而更新。



