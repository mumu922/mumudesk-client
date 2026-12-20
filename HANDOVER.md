# 沐木远控交接

更新于 2026-12-20 20:26 UTC。代码提交为 `4fbc2a09e`（包含 `fc19b75b2`），本文档随后单独提交。生产部署由 Lux 执行，本轮没有修改生产服务器、生产中转或生产静态目录。没有发布正式包、发送真实邮件、使用 GitHub Actions 做功能验收或复测会话 652。录像跳过，HDR 只保留预览能力。

## 验收口径

只使用三类状态。通过必须带范围限定。

- **已真实通过（范围）** 有可复核的 HTTP 回执、日志、测试输出或截图。范围仅限括号内内容。
- **未通过** 写出现象、根因和下一步。
- **本机测不了** 写明缺少的真实条件。

本机隔离后端、组件测试、Rust 与 JavaScript 互通、同机回环和合成数据都不能替代生产账号、两台正常 Windows 电脑、真实授权、异网或真实落盘验收。

## 已真实通过

| 项目 | 结果与范围 | 证据 |
| --- | --- | --- |
| 生产管理员封禁 | **已真实通过（生产管理员 API 回执范围）**。测试 ID `MuMuca940740f225` 只执行过一次 ban 后立即 unban。两次 HTTP 200，`status=banned/normal`、`hbbs_enforced=true`，随后状态回读 normal。该 ID 未绑定在线设备，没有声称被控端注册被拒。 | 生产浏览器回执与只读设备列表 |
| 生产目录验签 | **已真实通过（生产公开目录只读验签范围）**。schema=2、revision/config_revision=2、Ed25519、key_id=`directory-20261220`，QClaw 与华为上海节点验签成功。 | `Downloads/MuMuDesk-20261220-local/directory-after.log` |
| 本机控制台完整流程 | **已真实通过（隔离 SQLite 后端 + Chrome CDP 范围）**。注册、登录、设备状态、远控入口、地址簿增删、分组创建/重命名/冲突回读、邀请码、管理员用户/设备/邀请码、移动端无横向滚动共 40/40。空分组现在会保留，不再被读取逻辑丢弃。 | `Downloads/MuMuDesk-20261220-local/console-bugfix-e2e4/`，29 张截图 |
| 本机新增页面 | **已真实通过（隔离后端页面加载范围）**。贡献节点、积分、连接记录、地址簿和管理员总览/告警/规则/积分账本/中转目录/邀请码/公告均有独立截图。 | `Downloads/MuMuDesk-20261220-local/console-bugfix-pages3/` |
| 本机新增管理接口 | **已真实通过（隔离 HTTP 接口范围）**。`/api/admin/overview`、`alerts`、`rules`、`points/ledger`、`relays?schema=2`、`/api/points/balance`、`/api/points/ledger`、`/api/contributor/me`、`/api/console/connections` 均返回 200。规则保存回执 `rule_version=2`，积分调账回执 `ledger_id=1`，余额回读 100 分。 | `Downloads/MuMuDesk-20261220-local/console-bugfix-api.txt`，未接生产 |
| 对比度与排版 | **已真实通过（本机截图范围）**。侧栏用户卡改为深色高对比，主按钮 hover 保持白字，邮箱可换行，操作按钮可换行，头像只接受 HTTP/HTTPS 图片地址，空错误值不再渲染成 `null`，总览指标改为中文、带单位，服务端时间按北京时间显示。 | `console-bugfix-e2e3/`、`console-bugfix-pages3/admin-overview.png` |
| 设备去重 | **已真实通过（本机后端回归范围）**。同账号同 UUID 的旧 ID/新 ID只保留最新心跳，不同 UUID 与无 UUID 的不同 ID 不合并。控制台设备、管理员设备、用户设备数和总览设备数都使用去重结果。 | `python -B -m unittest discover -s web/backend/tests -v`，`DeviceDedupeTest` |
| Web 组件 | **已真实通过（本机浏览器组件范围）**。Web 测试 48/48，覆盖 WebRTC/WSS 路由、H.264、键鼠/IME、剪贴板、文件分块、票据、端到端身份和计量门禁。 | `npm test --prefix web/remote` |
| Windows Web 邀请交接 | **已真实通过（本机 Windows 代码与心跳投递专项范围）**。已登录客户端只接受 HTTPS Bearer 心跳中的 `web_invitation`，核对 `peer_id` 后通过受保护 IPC 送入服务进程；服务进程再次校验目标 ID、session、票据、来源地址、设备策略，再调用 `web_agent::accept`。同一 session 只投递一次。Rust 代理 3/3，Flutter 心跳 6/6。 | `fc19b75b2`，`cargo test ... mumudesk::web_agent`，`flutter test test/mumudesk_account_reporter_test.dart` |
| 后端回归 | **已真实通过（本地 SQLite/回环 HTTP/邮件替身范围）**。22/22，包含中转目录元数据、PATCH 版本冲突和停用回归。 | `python -B -m unittest discover -s web/backend/tests -v` |
| 管理员设备动作组件 | **已真实通过（本机契约范围）**。3/3，动作路径使用 `/ban`、`/unban` 等尾路径并核对目标、回执和回读。 | `node --test web/tests/admin-directory.test.mjs` |
| Rust↔JS 协议 | **已真实通过（本机消息互通专项范围）**。16/16 字节一致，覆盖登录、显示、剪贴板、视频和文件消息。 | `%TEMP%/mumudesk-proto-20261220/interop.log` |

## 未通过

| 项目 | 现象、根因和下一步 |
| --- | --- |
| 生产控制台静态树 | **未通过（生产部署范围）**。生产资源仍是 Lux 上一版静态树，尚未包含本轮控制台样式、指标卡、空组修复和新增页面。根因是本轮源码未由 Lux 部署。下一步部署本轮静态导出后回读全部资源哈希、CSP 和路由。 |
| 生产 Web 首帧、键鼠、剪贴板 | **未通过（生产真实会话范围）**。生产账号仍只取得 WSS 101/ready，没有回读包含 `web_invitation` 的 Windows 心跳响应，因此没有真实浏览器首帧、键鼠或剪贴板截图。根因是生产后端尚未向已登录被控端下发一次性邀请，客户端入口已在 `fc19b75b2` 接好。下一步由 Lux 让心跳在有待接入会话时返回契约字段，并提供 hbbs 来源地址证明、relay ticket 和 selected_sid 后再验收。 |
| Windows 被控网关代理 | **未通过（生产真实会话范围）**。本机代码接入与安全校验专项已通过，`web_agent::accept` 可由受保护 IPC 触发，身份、普通授权、WebRTC/WSS 加密和设备策略校验均有测试。生产真实会话仍未通过，因为生产尚未下发邀请。 |
| 生产贡献节点与积分 | **未通过（生产接口状态范围）**。真实 GET 返回 `enabled=false,status=stopped`，heartbeat 返回 409“贡献节点未启用”。客户端现在会从本机 `video_conn_count` 读取真实 active_count，缺真实自有 endpoint/public_key、heartbeat 200、A/B/C 数据面和积分流水。 |
| 生产邀请码奖励与邀请树 | **未通过（生产回执范围）**。页面已接个人邀请码、复制、重置和管理员生成/停用/删除。缺真实延迟奖励、分成流水、邀请树和整线封禁正式接口。 |
| 地址簿密码网页编辑 | **未通过（网页能力范围）**。网页已支持 ID、备注、分组、删除和远控入口。密码继续由 Windows 加密密码库处理，网页不接收或明文保存设备密码。要实现网页编辑，需要 Lux 提供浏览器端加密密钥与设备客户端互认契约，当前不能伪造完成。 |
| 管理员生产设备冻结/封禁 | **未通过（真实被控设备范围）**。生产 ban/unban 回执已验证，但测试 ID 未绑定在线被控端，缺真实注册被拒或连接被拒截图。 |
| 目录动态更新与选优 | **未通过（生产真机范围）**。本机代码与隔离目录接口已覆盖缓存、版本和节点列表，缺管理员加节点后五分钟内不重启出现、测速选优和故障切换的两台正常电脑证据。 |

## 本机测不了

| 项目 | 缺失条件 |
| --- | --- |
| 双机桌面核心 | 缺两台授权的正常 Windows 电脑和同一真实授权会话，不能判定首帧、鼠标延迟、30/60 FPS、文件落盘、剪贴板不回写、声音、多屏、打印、USB/IP、手柄、权限撤销、无人值守、开机自启和断线重连。 |
| 异网打洞与中转选优 | 本机同网或隔离回环不能代表朋友家 NAT、丢包和真实出口，缺第二条真实网络和两台正常电脑。 |
| 正式安装包 | 统一真机验收未完成，当前只有本机 Debug 编译和前端静态导出，未制作或安装签名包，未验证 ViGEmBus 随包安装。 |

## 本轮代码改动

- `web/backend/mumudesk/db.py` 新增积分账本、控制台规则和公告表。
- `web/backend/mumudesk/api.py` 新增积分余额/账本、管理员调账、总览、告警、规则乐观并发更新、公告和设备去重统计。
- `web/backend/mumudesk/relays.py` 新增管理员目录回读、添加、编辑和停用接口，保存地区、运营商、带宽、权重、公钥并校验目录版本。官方地址仍只来自 `MUMUDESK_OFFICIAL_RELAYS`，没有硬编码生产地址。
- `web/backend/app.py` 增加 PATCH 请求入口，管理员目录编辑可以实际到达 API。
- `web/frontend/js/app.js` 修复空分组读取、头像校验、中文总览、北京时间、设备远控入口及错误状态显示。
- `web/frontend/css/mumu.css` 修复全站对比度、用户列表换行、按钮换行，并增加总览指标卡样式。
- `web/backend/tests/test_api.py` 增加 UUID 去重回归。
- `src/server.rs`、`src/rendezvous_mediator.rs`、`src/ipc.rs`、`src/flutter_ffi.rs` 接入受保护的 Web 被控端邀请交接，使用同一 host server，不写入长期令牌或设备密码。
- `flutter/lib/utils/mumudesk_account_reporter.dart` 从 HTTPS Bearer 心跳读取可选 `web_invitation`，按 session 去重后交给服务进程；`flutter/test/mumudesk_account_reporter_test.dart` 覆盖一次性投递。
- `flutter/lib/desktop/mumudesk/mumudesk_settings.dart` 将贡献心跳的 `active_count` 接到 Rust `video_conn_count`，读取失败时不发送数字；`flutter/test/mumudesk_contributor_test.dart` 3/3 通过。

## 依赖与构建

Dependabot 最近回执仍为 39 fixed、open 0，未使用 dismiss/ignore。Windows Debug 构建已有历史证据，本轮新增入口和贡献回调已通过 Windows Rust/Flutter 针对性测试，但尚未重新做完整 Flutter Windows 构建，正式包未做。既有 Rust warning 不写成清零。

## 给 Lux 的动作

1. 部署本轮控制台与 `/remote/` 静态树，回读资源哈希、CSP、`/remote/?device=`、`/contributor` 和 `/points`。
2. 在账号心跳成功响应中增加可选一次性 `web_invitation` 对象，字段固定为 `session_id`、`peer_id`、`peer_addr`、`signal_ticket`、可选 `relay_ticket`、`direct_only`。仅在该设备有待接入 Web 会话时返回，核销或过期后立即移除，不能返回 Bearer、设备密码或未知字段。`peer_addr` 必须是网关确认的浏览器来源地址。
3. 提供 Windows 被控代理的来源地址证明、第二张 signal/relay 票据和 selected_sid 契约，随后在同一生产会话取真实首帧、键鼠、剪贴板截图。
4. 准备两台授权正常 Windows 电脑，取得真实浏览器首帧、键鼠、剪贴板、文件和断线重连截图。
5. 提供真实贡献节点 endpoint/public_key 和 heartbeat 200 回执，再做 A/B/C 流量及积分对账。
6. 提供邀请树、整线封禁和网页密码加密同步的正式接口契约。

## 明确未做

没有改生产服务器或中转，没有发送真实邮件，没有发布 Release，没有正式打包，没有使用 VMware，没有跑 Actions 功能验收，没有复测会话 652，也没有把本机模拟、组件或同机回环写成生产双端完成。
