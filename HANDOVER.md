# 沐木远控 Windows 交接

更新于 2026-12-20 12:58 UTC。最新提交 `eb8bab594` 已推送 `origin/main`。**统一真机验收未完成，未发布本轮正式包。** Lux 已报告定制 hbbs、华为上海目录节点和 stage2 网关已部署，下面只记录本机已取到的证据和仍待真实账号联调的缺口。旧批次结论仅保留在“历史记录”。\r?\n\r?\n### 2026-12-20 12:58 UTC 生产 Web 路由纠偏

- 生产回读仍显示 `/remote/` 返回账号控制台首页，`/remote/index.html`、`/remote/remote.css` 和 `/remote/src/page.js` 为 404。该状态仍判定为**未通过**，没有浏览器首帧或操作证据。
- 客户端仓库提交 `eb8bab594` 收紧了静态路由。远控树缺失时 `/remote/` 返回明确 HTTP 503 `Web remote bundle is not deployed`，`/remote/*` 缺失资源返回 404，不再回退到账号控制台 SPA。后端回归现为 20/20，包含缺包保护。
- 这项修复只防止假页面和假状态，不能替代 Lux 在生产部署 `web/remote` 静态树、网关注入和 WSS 信令。部署完成后仍需真实浏览器首帧、键鼠、剪贴板和断线重连证据。

### Lux 生产部署状态同步（Lux 回报，客户端侧回执单列）

- 定制 hbbs 已部署到 QClaw，freeze/ban 通过 `banned_ids.txt` 热加载，拒绝注册、改名、打洞和中转，`hbbs_enforced=true`。自定义 ID 改名已在生产可用。
- 华为上海 relay 已换同版定制 hbbs，与 QClaw 使用统一 relay key，签名目录启用 `huawei-shanghai`，带宽标注 2 Mbps。封禁名单 60 秒同步。
- stage2 生产接口包括贡献节点、积分、邀请码、管理员 API 和 Web 网关。`POST /api/web/sessions`、WSS 信令/中继配对和 3000 kbps 限速已由 Lux 部署，生产响应应带 `source="production"`。
- 以上部署项是 Lux 的生产状态回报。客户端侧已取得管理员设备列表与测试 ID 的 ban→unban API 回执，仍未取得被控真机因封禁而拒绝注册的截图。贡献心跳、Web 首帧和真实双机数据面仍须单独取证。

### 2026-12-20 11:31 UTC 生产只读回读

- `GET https://desk.521015.xyz/api/relay/nodes?schema=2` 返回 HTTP 200，`revision=2`、`config_revision=2`、`algorithm=Ed25519`、`key_id=directory-20261220`，包含 `qclaw-shanghai`（3 Mbps）和 `huawei-shanghai`（2 Mbps）。两节点使用相同 relay 公钥。使用内置目录公钥对 RFC 8785 payload 独立验签，`signature_ok=true`。范围是生产目录只读回读，不是桌面会话。
- 未携带令牌访问生产贡献、积分、邀请码、管理员设备和 Web session 接口均返回 HTTP 401。该结果证明认证门禁存在，不能替代真实账号联调，也没有向生产发送设备密码或连接中转。

### 2026-12-20 11:53 UTC 生产账号联调回读

- 通过已登录的生产账号 `caseyzj@qq.com` 真实读取 `GET /api/admin/devices`。返回 200，在线设备 `mumu922` 的 `hbbs_enforced=true`、`hbbs_registered=true`，并回传真实来源 IPv6、CPU、内存和改名事件。该列表是生产管理员 API 证据，不是本地模拟。
- 按 Lux 纠正的路径对未绑定测试 ID `MuMuca940740f225` 调用 `POST /api/admin/devices/{id}/ban`，返回 200，`status=banned`、`hbbs_enforced=true`，响应说明已同步自定义 hbbs 封禁名单。随后调用 `/unban` 返回 200，`status=normal`、`hbbs_enforced=true`。最后 `POST /api/devices/status` 回读 200，状态为 `normal`。这是生产 API 的 ban→unban 真回执，测试 ID 未绑定设备，因此没有把它写成“被控端注册被拒”的截图证据。
- 真实读取 `GET /api/contributor/me` 返回 200，`source=production`、`enabled=false`、`status=stopped`。按客户端契约发送一次真实 `POST /api/contributor/heartbeat`（`active_count=0`）返回 409 `贡献节点未启用`，所以没有把心跳写成在线或积分通过。
- 真实 `POST /api/web/sessions` 以当前登录账号和在线设备 ID `mumu922` 返回 201 一次性 `session_id`/`signal_ticket`，未携带设备密码。用该票据连接约定的 `/api/web/sessions/{id}/signal` 返回 HTTP 404，未取得 WSS 信令或首帧。2026-12-20 12:07 UTC 再次读取生产 `https://desk.521015.xyz/remote/` 得到账号控制台首页 200，而 `/remote/index.html`、`/remote/remote.css`、`/remote/src/page.js` 均 404，说明生产仍未部署仓库中的 `/remote` 静态树，不能把 SPA 回退首页写成远控页面已接通。仓库已在 `df8db42ba` 前一提交 `6513787f8` 增加 `MUMUDESK_REMOTE_DIR`/`--remote-dir`、本地 `/remote` 静态回归和部署自检命令，需 Lux 用该提交部署远控静态目录与网关后再取真实浏览器首帧、键鼠和剪贴板证据。
- GitHub Actions 编译工作流 `50620902948` 已真实执行到桥生成阶段后失败。根因是工作流用 Rust minimal profile 安装，未包含 `rustfmt.exe`，已补装 rustfmt。
- 直编重跑 `50621857277` 已越过桥生成，但 Rust 编译在 `libs/scrap/build.rs` 以 `Couldn't find VCPKG_ROOT` 失败。`50623497385` 随后在 vcpkg 安装阶段失败，曾尝试下载私有 CMake 3.30.1 包。`50625268355` 已确认 CMake 下载成功，但 vcpkg 的 partial clone 在解析 `amd-amf@1.4.35` 和 `ffnvcodec@12.1.14.0` 时因 promisor fetch 无法解析 GitHub 而失败，未进入 Rust/Flutter 编译。提交 `7bf997596` 保留 runner CMake，`ae6f06dba` 改为完整 vcpkg registry clone，待新的直编运行。完成前不把当前提交写成 Flutter/Windows 编译通过。

### 2026-12-20 11:06 UTC 本机复核

- `python -B -m unittest discover -s web/backend/tests -v`：20/20 通过，范围是临时 SQLite、回环 HTTP 和邮件替身。没有生产账号、真实邮件或生产数据。
- `npm test --prefix web/remote`：39/39 通过，范围是 Web 组件协议、票据门禁、WebRTC DataChannel、H.264 解码、输入、文件和剪贴板专项，以及新增内置网关适配器的延迟启动和端到端密码回调门禁。没有 Lux WSS、Windows 被控代理或真实浏览器首帧。
- `C:\Users\Administrator\.cargo\bin\cargo.exe check --locked --lib --no-default-features`：退出码 0，范围是 Rust 根库无默认特性检查。输出 69 条既有 warning，未做全 Flutter/Windows 发布构建，不能写成警告清零或安装包通过。
- 设置 `VCPKG_ROOT=C:\Users\Administrator\vcpkg` 后，`cargo test --locked --lib mumudesk::relay::directory --no-default-features`：目录验签、过期/降版/撤销和节点选优 3/3 通过。范围是 Rust 目录组件，本机测试，不含生产目录或双机中转。
- 代码改动提交 `89d567473df939a5a3767b565077d755c48fa7ca` 已推送，随后仅更新本交接文档。本轮未打包、未发布、未连接生产中转。

### 本轮 Web 客户端补强（专项）

- `web/remote/src/gateway.js` 新增部署拥有的 protobuf 适配器。控制台仍可优先注入 `MUMUDESK_WEB_CONNECT`，也可只注入 `MUMUDESK_WEB_PROTOBUF` 让页面创建 `WebRemoteSession`。页面先挂载首帧、消息和输入监听，再延迟申请票据，避免首帧竞态。
- 设备密码若存在，只能交给 codec 提供的 `authenticate({deviceId,password,send})` 端到端回调。没有该回调时连接在本地拒绝。网关 REST、WSS URL 和日志不接收密码。该实现只完成客户端契约和本机组件测试，不代表 Lux 网关或 Windows 被控代理已互通。
- `MuMuContributorCard` 现在显示服务端原样返回的最近 probe，包括 `rtt_ms`、`measured_kbps` 和 `probe_scope`，只显示 `loopback`/`real` 的实际范围。没有回执时仍显示“未知”，不在客户端生成数字。Flutter SDK 不在本机 PATH，未做 Dart/Windows 编译验证。
- 页面在内置网关适配器下先注册帧、消息和统计监听，再启动票据申请，修复首帧可能早于监听器的本机竞态。该修复由 Web 39/39 组件回归覆盖，仍不代表真实首帧。

**给 Lux**　[第 1 项 · 服务器目录与分组同步](#服务器目录与分组同步)　[第 2 项 · Web 远控选型](#web-远控选型)　[四项确认单](#lux-确认单)

## 当前验收总表

| 范围 | 判定 | 证据、缺口和下一步 |
| --- | --- | --- |
| v1.1.1 包体 | 已真实通过（公开包体与元数据核验范围） | 版本、两份 EXE 哈希和 6 个资产摘要见下文。未安装、未实测升级，不能据此判定安装或功能验收 |
| 反向远控先报错后自动连接 | 未通过 | [客户端](src/client.rs)增加本地 IPC 有限重试。缺失败时双方日志，不能认定是启动竞态。需在同一时间线对齐切换请求、IPC 登记和消费结果、首条错误及最终连接，区分明确拒绝和超时 |
| 默认权限与管理员窗口 | 未通过 | [默认值](src/mumudesk.rs)写入 `DEFAULT_LOCAL_SETTINGS`，但[被控权限](src/server/connection.rs)经 `Config::get_option` 查 `DEFAULT_SETTINGS`。因此该改动不足以证明默认完整权限生效。分别实测新安装、显式只读、撤权及管理员窗口。保留 Windows 授权边界 |
| 被控端右上角连接管理器 | 未通过 | 用户截图的大窗属 [server_page.dart](flutter/lib/desktop/pages/server_page.dart)。v1.1.1 改动的是主控端 [质量统计框](flutter/lib/common/widgets/overlay.dart)和[画面页](flutter/lib/desktop/pages/remote_page.dart)，没有解决被控端大窗。主控框只做过静态分析。两端分别验证收起、隐藏、恢复和可见断开入口 |
| 紫色猫咪 UI、显示、连接信息和游戏预设 | 已真实通过（旧版 Win11 组件渲染专项） | 22 张组件截图覆盖首页、账号、设置、工具栏、菜单、游戏、手柄、授权、文件等。连接信息样例不证明节点实际使用。默认适应窗口、原始尺寸切换与游戏实绘帧率仍需真机 |
| SDL3 和驱动 | 已真实通过（虚拟输入及包内组件专项） | 四轴、五档扳机和双马达回执仅来自 SDL3 虚拟输入。未安装驱动，缺真手柄、被控端识别、模拟量与震动证据 |
| 客户端更新、权限和外设 | 本机测不了（当前真机条件） | 既有空闲检查和下载校验不覆盖安装重启。缺授权的两台正常电脑、可升级的安装实例及外设。需按[真机清单](docs/MuMuDesk-Windows-Real-Machine-Checklist.md)取证 |
| 历史已授权桌面 | 已真实通过（仅旧会话 652、VMnet8 单屏） | [首帧与同会话证据](#会话-652-的证据)保留，不重测。旧版中转、文件、分组、自动重连、自定义 ID 仅以历史记录所列环境为准，不推导新版异网真机结果 |
| 1A 签名目录 | 已真实通过（公开目录读取、Win11 原生代码离线验签） | 07:01:38 北京时间取得 v1 配置 1，只有 QClaw。2026-12-20 10:47 UTC 只读复核公开接口返回 HTTP 200、schema=2、revision=1、config_revision=1、Ed25519/key_id=directory-20261220、1 个节点；未带账号令牌，未连接中转。独立公钥验签和续签、改动拒绝、到期边界、旧快照拒绝均有原生记录。低版本测试用一次性签名。未接生产中转 |
| 1A 目录更新与实际路线 | 未通过 | 带 ETag 的条件请求实得 200，每次签发时间、签名和 ETag 均改变。未取得 304，未实测加机后 300 秒自动出现和切入指定节点。需 Lux 配可变测试目录和两台真机 |
| 1B 分组 | 已真实通过（本地仓库后端、Chrome、两次独立登录） | 测试 A 空读 v0，B 抢先写 v4，A 过时写 HTTP 409，保留草稿并确认重试，B 回读 v5 仍含两方分组与原设备。公网无令牌只读 401。生产双机同步未验 |
| 1C 设备管理 | 已真实通过（生产管理员 API ban→unban 回执范围） | 已登录生产账号对未绑定测试 ID `MuMuca940740f225` 调用 `/ban` 和 `/unban`，两次均 HTTP 200，分别返回 `status=banned/normal` 与 `hbbs_enforced=true`；`/api/devices/status` 回读为 `normal`。在线设备列表也真实回读 `hbbs_enforced=true`。测试 ID 未绑定设备，未取得“被控端注册被拒”截图，因此不扩展为完整冻结拒绝验收 |
| 自动验证与依赖 A | 已真实通过（本机 Rust/目录/Web/后端专项） | 本机 Rust 1.89 + LLVM 23.1.7 + 隔离 vcpkg 下 `cargo build --locked --offline --lib --features flutter,hwcodec,vram` 成功，15 条既有警告；目录原生测试 3/3，Web 后端 20 项，Web 组件 39/39。当前提交的 Flutter/Dart Windows 直编尚未取得证据，旧批次的 Flutter 组件构建不能替代它。直编 `50621857277` 已定位为 `VCPKG_ROOT` 缺失，`50623497385` 定位为 CMake/网络工具下载，`50625268355` 定位为 vcpkg partial clone 的 promisor fetch，`ae6f06dba` 已改为完整 registry clone，待新的直编运行。GitHub REST 授权回读在最终依赖提交后返回 39 条总计、39 fixed、open=0，未使用 dismiss/ignore。无真人桌面、真实中转或系统输入。glib 0.18.5 的 GTK3 约束仍是上游卡点，逐条路径见依赖文档 |
| 2 Web 远控 | 未通过（生产票据创建范围，静态路由/WSS/首帧缺失） | 生产账号真实 `POST /api/web/sessions` 返回 201 一次性票据，但约定 signal WSS 路径返回 404。生产 `/remote/` 当前返回账号控制台首页 200，`/remote/src/page.js` 返回 404，未接上远控静态树。没有真实浏览器首帧、Windows 被控代理、键鼠或剪贴板截图。仓库已补 `--remote-dir` 显式部署入口，设备详情也新增 `/remote/?device_id=...` 直达链接，需 Lux 部署后继续，不把票据创建或 SPA 回退首页写成 Web 远控通过 |
| 3 贡献节点与积分 | 未通过（生产状态读取与未启用心跳回执范围） | 生产 `GET /api/contributor/me` 返回 `source=production`、`enabled=false`、`status=stopped`；真实 heartbeat 返回 409 `贡献节点未启用`。没有 production online 节点、usage 对账、积分流水或 A/B/C 真机证据 |
| 4 邀请码 | 未通过（客户端契约接入、本地页面专项） | Windows 账号页新增紫猫邀请码卡，读取 `/api/account/invite`，支持服务端回执的复制、分享链接和确认后 `POST /api/account/invite/reset`，显示使用时长/600 秒奖励进度。失败显示未知，不在客户端生成奖励。本地后端现有 `/api/account/invite` 与 reset 回归，奖励字段仍明确为未知。没有 Lux 回执、延迟奖励到账或真机截图，不能写成真实可用 |
| 5 管理员页面 | 未通过（客户端页面专项 + 生产 ban→unban API 回执范围） | 新增总览 `/api/admin/overview`、告警 `/api/admin/alerts`、规则 GET/PUT（要求 `rule_version` 递增）和积分账本 `/api/admin/points/ledger` 标签，用户、设备、目录和邀请码页面保留。生产管理员账号已真实读取设备列表，并对未绑定测试 ID 完成 `/ban`→`/unban`，两次 HTTP 200 且 `hbbs_enforced=true`。生产控制台当前仍是旧设备详情页，未显示新动作入口。未取得被控真机被拒截图，不能扩展为完整冻结/封禁验收 |
| 6 分组同步前端 | 已真实通过（本地仓库后端与组件范围） | Windows 分组卡和 Web 地址簿调用两条 POST，空读、保序和 409 冲突在本地仓库后端与 Flutter 模型测试通过。没有两台真机同账号截图 |
| 7 多显示器 | 未通过 | 现有连接工具栏保留多屏切换路径，缺两台正常电脑逐屏截图和切换回执 |
| 8 远程音频 | 未通过 | 现有音频请求/应答和撤权路径有 Rust/Flutter 回归，缺真机播放、禁音、撤权后无继续传输的录音或截图证据 |
| 9 黑屏隐私 | 未通过 | 现有隐私屏开关和撤权保护已保留，缺真机黑屏、恢复、权限撤销后状态和截图 |
| 10 连接审计 | 未通过 | 连接历史与拟定访问审计接口已有代码/契约，缺 Lux 回执、双方时长对账和被控端审计截图 |
| 11 崩溃日志上传 | 未通过 | 客户端保留脱敏预览后上传入口，缺用户确认、脱敏包哈希、`report_id` 回执和隔离服务截图 |
| 12 更新通道 | 未通过（本机更新专项） | Release stable/beta 选择与下载校验代码存在，本机只完成临时签名差量检查，未执行安装重启和通道切换截图 |
| 13 账号安全 | 未通过 | 2FA、登录设备和安全事件路径已存在，缺隔离账号服务回执、撤销设备、异地提醒及两步验证真机截图 |

## 本轮 6908dbc84 客户端契约接入

- Windows 账号页新增积分卡和邀请码卡。积分余额、流水、商品和兑换只读取 `/api/points/balance`、`/api/points/ledger`、`/api/points/products`、`/api/points/redeem` 的服务端回执。邀请码卡只读取 `/api/account/invite`，重置前二次确认并调用 `/api/account/invite/reset`。服务失败显示未知，不以本地数据生成余额、邀请码或奖励。
- 贡献节点设置页接入 `/api/contributor/me`、`/api/contributor/heartbeat`、`/api/contributor/self-test`。心跳每 30 秒发送 `active_count`、序号和观测时间，只有 200 回执才更新状态。self-test 的 `probe_scope` 只会是 `loopback` 或 `real`，未知 endpoint 直接失败。PUT 收到 409 会先刷新 revision，再要求用户确认后重试。
- Web 会话先调用 `/api/relay/authorize`。`direct_only` 只允许打洞，禁止中继降级。中继结束上报 `/api/relay/sessions/{id}/usage`，字段为 `role/seq/tx_bytes/rx_bytes/route/observed_at`，并对 `/api/web/sessions/{id}` 发送幂等 DELETE。当前 Node 组件回归 39/39 通过。
- 管理员页新增总览、告警、规则和积分账本入口，规则 PUT 只有在服务端 `rule_version` 递增后才提示成功。页面未取得真实 Lux 回执时显示错误或未知，不显示模拟成功。
- 本轮已使用浏览器现有生产账号取得管理员设备列表、测试 ID ban→unban 回执、贡献节点 production 状态和 Web session 票据。仍缺被控端网关代理、真实浏览器首帧、贡献节点 A/B/C、邀请码延迟奖励和 Web WSS 互通。以上已取证项按范围记录，未把票据或管理回执扩展成完整远控验收。未打包、未发布。


## 本轮桌面和浏览器专项证据

- Web 组件专项（本机 Node，非真机）在 `web/remote/test/` 当前 39/39 项通过。旧批次的 35/35 仅是此前基线，不代表当前总数。新增本地两端 WebRTC DataChannel 分片回环、页面适配器帧订阅、内置网关适配器延迟启动和端到端密码回调门禁；连接状态由 `transport-open` 进入 `connected` 的前提是真实解码帧已输出。覆盖 DataChannel 分片和候选顺序、真实路径判定规则、H.264 解码队列边界、键鼠/IME/相对鼠标事件、文件分块顺序与路径穿越拒绝、会话票据字段检查、`direct_only` 额度降级、中继 usage 计量和会话结束 DELETE。后端 `python -m unittest discover -s web/backend/tests -v` 20 项通过。没有账号、WSS、被控授权、Windows 画面或系统输入证据。
- `web/remote/src/page.js` 是登录后独立页面壳，依赖部署注入的 `MUMUDESK_WEB_CONNECT`。适配器不存在时页面显示“未配置网关”并拒绝连接，不生成假连接、假帧率或假中转节点。

本机交付目录 `Downloads/MuMuDesk-next-20261220`。01–10 为显式模拟页面，11–13 为本机仓库后端两个测试会话和模拟设备列表，14 为真实公开响应的离线验签报告，15 为客户端状态提示的合成模型截图。原始签名与脱敏回执在 `phase1/`。已取得生产管理员 API 的测试 ID ban→unban 回执，仍未取得真实设备被封禁后拒绝注册的截图。

- 真实响应 SHA-256 `c86dfbaea12093def9342218d17581dc3824a289d509e0d8792b3e4cb1166db1`。独立 Node 校验及原生解析回放成功。Windows 原生 4 项含 1 条临时公开样本测例，Flutter 20 项、2 项临时组件渲染，静态分析 17 条提示。Chrome 模拟设备和目录 14 项，模拟分组 5 项，本地仓库分组后端 7 项。截图不是生产权限证明。
- [Dependabot 初始逐条清单](docs/MuMuDesk-Dependencies-20261220.md)共 39 条。A 组签名包 requests 2.32.5 → 2.34.2，urllib3 2.6.3 → 2.8.1，idna 3.20 → 3.22，certifi 2026.10.23 → 2026.11.20，charset-normalizer 3.5.2 → 3.5.3。原 #1–6 确实低于修复线，5 份新 wheel 已用 pip 校验。根锁移除 git2 0.16.1、libgit2-sys 0.14.2+1.5.1、rpassword 2.1.0、atty 0.2.14。保留原 bindgen、shadow-rs 源版本，只启用构建所需库功能。示例交互改用标准输入，未增加录像。Cargo 生成锁。其他两组和远端重扫另记。
- Win11 Rust 1.75 原生库 `flutter,hwcodec,vram` 构建成功，18 条开发警告。A 组本地两个独立测试进程和一次性身份，直连、模拟转发的 640×384 VP9 合成首帧各 28/26 ms，各 6 帧、288/288 采样一致。各路径同一加密流做双向中文和 RGBA 消息、合成键鼠事件回显。独立认证文件会话两向各 262176 字节，双方 SHA-256 一致。证据见 `QA-A`。不覆盖桌面应用 UI、系统剪贴板或键鼠、真实 hbbs/hbbr、NAT、外设。
- 回归面限目录加载、HTTP、被控端目录准入、配置导入导出、状态查询、分组读写、管理页、A 组构建依赖和 Web 模块专项。登录握手、采集编码、输入核心未改。正式版不带自动接受、测试公钥、测试设备或模拟服务。

## 公开版本与包体证据

- [v1.1.1 正式构建](https://github.com/mumu922/mumudesk-client/actions/runs/50543746396)成功，`publish=false`。另行发布的 GitHub Release 于北京时间 2026-12-20 06:11:55 公开，标签和目标均为 `cf3821b47`，回读时列为 latest。v1.1.1 的公开操作超出此前仅对 v1.1.0 的发布授权。本次只读核对，未更改或撤回发布。发布说明对反向连接和权限的表述超过现有证据，以文首表格为准。
- `MuMuDesk-1.1.1-windows-x86_64-install.exe` 和 `MuMuDesk-1.1.1-windows-x86_64-portable.exe` 均为 61,992,448 字节，FileVersion/ProductVersion 均为 1.1.1。两份 EXE 本地 SHA-256、随包清单和 GitHub 资产摘要均为 `aeb9408e8587bf2bf1fabf804f8b2a8ab76385a98bdd45541d3a0a8139b47e30`。另四项为 `LICENCE.txt`、`SHA256SUMS.txt`、安装说明和真机清单，摘要分别与本地文件相符。未签名，安装前核对清单。
- [v1.1.0](https://github.com/mumu922/mumudesk-client/releases/tag/v1.1.0) 为已授权的上一个公开版本，源码 `0bfeabdd7334a478eee58658b7dfef663bce3376`，Run `50536261918`。两份 EXE 各 61,993,472 字节，SHA-256 同为 `0f567efcde4ab8846fece5f56def6c9b3ec74652882f0ec6111a92145f060c18`。
- 安装包由 GitHub 分发，中转只转发会话。华为上海由官方目录下发。禁止用 Actions 做功能验收。已登录生产账号读取管理员设备列表并完成测试 ID 的可逆 ban→unban，未连接生产中转，不发真实邮件、不再使用 VMware。录像跳过，HDR 仅预览。

## 本轮新增限制与依赖结论

- 目录签名读取器已按 Lux 的扁平响应实现。签名只覆盖 `schema/revision/config_revision/issued_at/expires_at/nodes` 的 RFC 8785 规范化 JSON，顶层额外字段和重复 JSON 键拒绝，验签后才补 IPv4 的默认 21117 端口。Rust 1.89 + LLVM 23.1.7 + vcpkg 已让 `cargo check --lib --no-default-features` 成功，目录两个单元测试 2/2 通过；`libs/virtual_display` 的 Windows MSVC `--locked` 检查也退出 0。带 Flutter 的检查仍被缺失生成桥和 FRB 绑定错误阻断，不能当作新包编译或目录/分组真机验收证据。
- Dependabot A 组已合入并有 Win11 Rust 1.75 库构建专项证据。B/C 候选完成 Cargo 锁解析与本机根库 no-default 编译，虚拟显示独立 crate 也完成 Windows MSVC `--locked` 检查；仍没有完整 Flutter/发布构建结果，不能把它写成完整包验证。本轮授权扫描回执在推送后于 09:55:46Z 和最终文档推送后于 09:59:12Z 均为 39 条 `fixed`、`open=0`。匿名 REST 401 不覆盖已保存回执。`users 0.11.0` 与 `glib 0.18.5` 已通过仓库内兼容 fork 纳入本机库编译，不能把扫描回执或 no-default 库检查写成完整 Windows/Flutter 构建通过。glib fork 保留 GTK3 版本，只移植上游 VariantStrIter 内存安全修复，不能冒充 GTK4 迁移。
- 推送前 29 条告警逐条处理记录见 [`docs/MuMuDesk-Dependabot-20261220-followup.md`](docs/MuMuDesk-Dependabot-20261220-followup.md)。已将 B/C 可安全解析的版本更新和 Rust 1.89 Windows 工作流放入待编译工作树，并以 `libs/users_fork` 作为维护 fork 的兼容路径。`glib 0.18.5` 仍明确保留为 GTK4 迁移卡点。授权扫描回执和完整 Flutter/发布构建完成前不记为完整修复。
- 本轮未连接生产中转、未发真实邮件、未用 GitHub Actions 做功能验收，也未制作本轮正式包。为复现 Windows 编译，本机安装 LLVM 23.1.7 和用户目录 vcpkg，补齐 opus、libvpx、libyuv、aom。`cargo check --lib --no-default-features` 与 `libs/virtual_display` Windows MSVC `--locked` 检查均退出 0，实际命令和工具链如上。当前提交的带 Flutter 检查仍因缺失生成桥失败，错误为 `E0583 src\\bridge_generated.rs` 及 `EventToUI: IntoIntoDart`，不能把旧批次的组件构建写成当前完整 Windows/Flutter 构建通过。Actions 运行 `50620022992`（#36，commit `62db621598c41811960f87e976831d9eae21e66f`）在启动阶段因仓库只允许本组织完整 SHA 的 action 而失败，未执行编译。`.github/workflows/mumudesk-windows-direct-compile.yml` 现只用 runner shell、官方 Flutter/Rust 下载、代码生成和 `flutter build windows --debug`。
- 可复核的命令输出、工具链、目录两个测试和 Web/后端组件结果见 [`docs/MuMuDesk-Windows-compile-20261220.md`](docs/MuMuDesk-Windows-compile-20261220.md)。

## 下一阶段交接给 Lux

**2026-12-20，用户转述 Lux 已确认 1A、1B、2A、2B。** 保留旧目录，新客户端采用独立 Ed25519 签名的 schema 2 快照，有效 10 分钟，每 5 分钟刷新。分组原 404 因两条 POST 未部署，Lux 新建接口，空读 200、冲突 409、保序。WebRTC 直连优先、WSS 兜底，暂不部署 TURN，网关验证一次性票据、统计出口流量，不接收设备密码。后端接口、数据库、迁移、网关、证书与隔离部署归 Lux。客户端与页面按 1 → 2 → 3 → 4 → 5 → 6 分开开发和验收。保持紫色猫咪界面，不改变 Windows 已验收的连接、认证、输入和视频核心。若兼容性测试显示必须改核心，先列出差异、影响与证据，另行确认。

| 交付 | 目前做了什么 | 还缺什么 |
| --- | --- | --- |
| 1 目录、分组、设备 | 已实现签名目录、分组冲突及管理员页面，兼容旧只读列表。Lux 报告已上线。公开目录验签、分组本地双账号和未登记设备状态均有专项证据 | 缺管理员真实回执字段核对和两台授权真机。Lux 已报告定制 hbbs 强制冻结已部署，公开目录已启用 QClaw 与 huawei-shanghai，客户端仍待生产回读 |
| 2 Web 远控 | 已实现独立 `/remote/` 页面壳、Lux 一次性票据/WSS 会话编排、WebRTC 路由、H.264 优先 WebCodecs、键鼠和文件组件 | 仅组件专项。生产账号创建票据曾真实返回 201，但 `/remote/` 当前仍回账号控制台首页，`/remote/src/page.js` 404，设备详情仍是旧版“打开客户端”说明，缺 Lux 网关注入、protobuf 编解码互通、真实授权首帧、直连/中转数据面、帧率/延迟/码率和连续真机截图 |
| 3 贡献节点 | 客户端组件与本地隔离状态机已推进 | 本地接口仅用于回归 starting/online/stopped 和 409 门禁。Lux 接口未联调，真实节点、双向计量、积分账本和 A/B/C 真机验收仍缺 |
| 4 邀请码 | Web 账户/管理员页面和本地后端专项已存在 | 延迟奖励、邀请树、分成和真机截图缺失 |
| 5 管理员页面 | 用户、设备、目录和邀请码页面已存在 | 生产设备列表和测试 ID ban→unban API 已有真实回执。生产前端仍是旧版，未显示新设备动作入口；需部署新页面后取每屏截图和在线设备被拒证据 |
| 6 体验与安全 | 现有多屏、音频、隐私、审计、崩溃、更新和账号安全路径保留 | 各项真机截图与服务端回执缺失 |
下文示例均为**契约示例，非线上数据**。使用本地模拟时，页面和截图常驻模拟或测试环境标识，不与正式缓存、账号或账本共用。任何一项缺真实证据都不记为完成。

### 服务器目录与分组同步

#### 目录接口和实际响应

- [读取器](src/mumudesk/relay/directory.rs)使用固定官方 HTTPS 的 `GET /api/relay/nodes?schema=2`，不跟随跳转。原无参数接口保留给旧端。新版不回退无签名列表。ID 服务仍为[官方固定入口](src/mumudesk.rs)，实测快照中没有 ID 服务器字段。已删除打包时的次选中转变量。
- 实测响应为扁平 JSON。只将 `schema,revision,config_revision,issued_at,expires_at,nodes` 作为签名对象。按 [RFC 8785](https://www.rfc-editor.org/rfc/rfc8785.html) 处理当前限定的整数、布尔、数组、UTF-8 字符串和固定 ASCII 键，拒绝重复字段、额外键和不在安全整数范围的版本号。签名元数据 `algorithm,key_id,public_key,signature` 不参与序列化。只信任随源码内置的独立 Ed25519 公钥 `directory-20261220`，指纹可按下方原始快照核对。响应公钥必须与内置键一致。设备握手公钥另用，不接受用户导入或测试公钥。
- `nodes[]` 为 `{node_id,name,kind,endpoint,region,carrier,bandwidth_mbps,weight,public_key,shared}`。先验原文结构再为纯 IPv4 补默认端口 21117。运营商允许空。公开样本只见 `qclaw-shanghai`，华为禁用，不从顺序推断。待 Lux 确认贡献节点为 `kind=contributor,shared=true,online_until=<Unix秒>`，只允许用户自愿开启后使用，过期即摘除。实测目录无 `enabled`，停用靠快照移除。
- 每次启动和约 290 秒后台刷新，另有手刷。签名有效区间为签发至过期前，最长 600 秒。签名有效的完整快照原子落盘。两个版本均不得倒退。同 revision 只有配置版本、节点内容相同且签发时间和过期时间均不倒退才接受续签。传输、签名、格式、时间或降版错误提示原因，保留未过期缓存，其次仅尝试内置 QClaw。已知撤销不得靠过期快照恢复。目录不可达不保证会话一定能建立。
- 条件请求保留强、弱 ETag 原文，304 不延长签名寿命。实际 07:03:24、27、30 三份 revision 均为 1，签发时间依次为 1797721404、1797721407、1797721410，签名/摘要改变。07:17 HTTP/2 再试也为 200。Lux 如需稳定 304，建议在快照有效窗口复用相同签名，内容变化或到续签时间再更换。
- [测速和选路](src/mumudesk/relay.rs)对合格节点最多并发 8 个，单点 1100 ms，整轮探测 1200 ms。可达优先，距离最佳不超过 10 ms 时偏好权重高者。设置页展示实际测量和未测原因。被控端同一处目录选择也核准指定地址，避免撤销的默认节点被旧配置重新选中。未改变打洞、身份握手、视频和输入实现。连接信息用胜出的端点、类别、节点标识及目录版本，未知不猜。已建立会话不强行迁移。
- [设置和配置](flutter/lib/desktop/mumudesk/mumudesk_settings.dart)没有用户自填服务器或密钥，深链、配置导入导出限制只针对 Windows MuMuDesk。上游兼容入口、服务配置和主控 Flutter 配置都需做真机回归。

#### 管理员中转接口（页面依此实现，待 Lux 回执核对）

| 方法与路径 | 内容与回读 |
| --- | --- |
| `GET /api/admin/relays?schema=2` | 管理员，`{revision,items,next_cursor}`，每项含 `id,config_revision,kind,enabled,healthy` 和节点字段。未知启用状态不允许编辑 |
| `POST /api/admin/relays` | `{kind:"official",name,endpoint,region,carrier,bandwidth_mbps,weight,public_key,enabled}` → 201 和 `{id,config_revision,revision,published_at}` |
| `PATCH /api/admin/relays/{id}`、`POST /api/admin/relays/{id}/disable` | `{config_revision,changes,reason}` 或 `{config_revision,reason}`。成功 200 并返回新版本。202 只排队，409 重新读取。按节点回读同版、字段一致才报发布 |

#### 个人分组接口

[Windows 客户端](flutter/lib/models/mumudesk_group_sync.dart)、[Web 控制台](web/frontend/js/app.js)和[仓库后端](web/backend/mumudesk/api.py)已约定两条 **POST**。复用现有 HTTPS、`Authorization: Bearer …` 和 `application/json`，仅按已登录用户隔离。登录变化后丢弃旧响应。

| 方法与路径 | 请求示例 | 200 回包示例 |
| --- | --- | --- |
| `POST /api/ab/groups/get` | `{}` | 初始 `{"revision":0,"groups":{}}`，后续为完整快照 |
| `POST /api/ab/groups` | `{"revision":0,"groups":{"家":["demoA"],"朋友":[]}}` | `{"revision":1,"groups":{"家":["demoA"],"朋友":[]}}` |

- `revision` 为非负整数。分组名 1–32 个字符，无首尾空白，忽略大小写后唯一，保留“全部设备”和“未分组”。成员是本人地址簿中的设备 ID 字符串，每台至多一组，允许空组。移除设备时同事务删除归属并推进受影响的分组版本。不随分组发送密码、备注或凭据库。
- Lux 以用户为边界做原子版本比较和全量写入。成功后恰好加一。当前 Windows 先核对写回，再 `POST /api/ab/groups/get` 二次回读，比较版本及序列化内容。请保持分组和组内 ID 顺序，数据库若重排键需明确返回顺序或先协商比较方式。首次同步已有本机分组时，先读云端再提示合并，不能用空快照直接抹掉本机内容。
- 400 非法名称、重复归属或格式错误，401 登录过期，403 无权，409 版本过期或地址簿成员已移除。兼容 412 冲突。错误体保留 `{"error":"可读原因"}`，建议增加稳定 `code` 和脱敏 `request_id`。冲突后保留本地编辑，重读地址簿和分组，用户确认后才以新版本提交。
- 历史 404 经 Lux 确认为两条 POST 未部署。现已告知上线。仅以收到的状态码显示错误，不能把 404 当空快照。本机两个独立登录已验证真实 409。Web 的纯数字分组名会受 JS 整数键排序影响，若必须跨语言保持任意顺序，请 Lux 约定 `group_order` 或有序数组。

#### 设备状态与管理员回执

- 被控端每 30 秒经现有状态查询异步调 `POST /api/devices/status`，请求 `{id,uuid}`，响应 `{device_id,uuid,status,hbbs_enforced,server_time}`。合成未登记标识实测回显一致，时间为 Unix 秒，状态 unknown。缺 ID 返回 400。已确认冻结或封禁且 `hbbs_enforced=false` 时显示账号服务已记录、ID 服务器尚未强制执行。状态未知、普通掉线、已登记策略、实际强制执行分开判定。未获新确认时，过往限制状态过期转待核实。
- [管理页面](web/frontend/js/admin-directory.js)按管理员专用 `GET /api/admin/devices` 读取 `{devices:[{device_ref,id,uuid,username,email,hostname,source_ip,online,last_seen,policy,revision,hbbs_enforced}]}`。历史 `GET /api/admin/devices/{device_ref}/history` 仍按事件列表处理。生产列表已真实回读，客户端页面当前仍是旧版详情。
- 生产动作接口是 `POST /api/admin/devices/{device_ref}/{action}`，`action` 直接拼在路径尾部，可选 `freeze/unfreeze/ban/unban/unbind/force-offline`，不存在 `/actions` 后缀。对未绑定测试 ID `MuMuca940740f225` 的 `/ban` 与 `/unban` 均 HTTP 200，回执分别为 `status=banned/normal`、`hbbs_enforced=true`，`/api/devices/status` 最终为 `normal`。只有 200、动作和状态回读一致才记 API 回执通过。测试 ID 未绑定设备，因此没有把这次回执扩展成真实注册拒绝。
- 仍需的取证是管理员列表和改名历史截图、被控真机冻结提示、另一台真机连接被拒、解冻后重新注册、解绑及强制下线回读。当前只缺这些被控真机/页面证据，不再声称“未操作真实设备”。

#### 第 1 项真机验收

| 场景 | 操作与合格证据（当前均未取得） |
| --- | --- |
| 新中转 | 管理员保存一台可达的隔离官方节点，记录发布时间和新版本。两台已运行的 Windows 不重启、不手刷，300 秒内设置页出现节点与实测延迟。用隔离管理策略让该节点成为合格首选，发起一条强制中转会话。管理页、客户端目录、连接信息三张截图及 hbbr 脱敏会话记录中的节点 ID、时间和端点一致 |
| 目录异常 | 手动刷新，记录无变更、篡改、过期、降版、断网和节点下线时的界面状态。核实坏响应未覆盖有效缓存，缓存过期尝试内置兜底。检查导出内容与导入后实际配置均无自填服务器 |
| 分组 | 真机 A 新建中文组和空组、移入设备。B 同账号同步后显示相同分组和版本。B 改名并移动，A 回读一致。用过期版本验证 409 且无覆盖，换账号验证隔离。交两端截图、同轮脱敏读写回执和版本链，不含令牌、设备密码或完整 ID |

### Web 远控选型

**已确认使用 WebRTC DataChannel 优先直连，同源 WSS 承载登录后的信令和必要的加密中继。** 入口在 `desk.521015.xyz` 登录后的设备卡片和独立“远程桌面”页，手输 ID 或选择设备都进入同一会话界面。未发起真实 Web 远控。浏览器网页不能沿用桌面客户端的原始 TCP 打洞路径。纯 WSS 实现较简单，但每路视频都要占网关带宽。纯 WebRTC 在节点不支持或网络受限时会失去兜底。参考 [RustDesk 1.5.0 的传输说明](https://rustdesk.com/blog/rustdesk-1-5-0-webrtc-qos/)和 [Web Client V2 的 WSS 部署说明](https://rustdesk.com/blog/2024/10/rustdesk-web-client-v2-preview/)。

#### 能复用什么

| 来源 | 可复用范围 | 需要先验证的缺口 |
| --- | --- | --- |
| [现有控制台](web/frontend/index.html)、[设备列表与登录流程](web/frontend/js/app.js) | 账号会话、设备选择、现有权限入口 | 桌面画布、紫色猫咪工具栏与移动端交互需独立实现，账号页本身不能远控 |
| [Web 远控组件](web/remote/src/session.js)、[页面壳](web/remote/src/page.js) | 一次性票据、同源 WSS 信令、WebRTC DataChannel、H.264/VP9/VP8/AV1 解码探测、输入释放、文本/RGBA 剪贴板字段、文件分块与回压 | 组件已入库，含直连失败后申请 `relay_ticket` 的 WSS 二进制中继路径，但没有 Lux protobuf 编解码与网关回执，不能当真实远控通过。Dart Web 桥仍只作上游语义参考 |
| [消息定义](libs/base/protos/message.proto)、`libs/hbb_common/protos/rendezvous.proto`、`libs/hbb_common/src/webrtc.rs` | 现有握手、媒体、输入、文件协议及 WebRTC 分片约定 | Windows 的 [Cargo.toml](Cargo.toml) 启用了 `webrtc`，当前应答端只接收首条有序可靠 DataChannel。需对齐分片、消息长度、背压和身份校验，不能假定有额外鼠标通道或原生视频轨 |
| [Windows 应答端](src/rendezvous_mediator.rs)、[现有客户端](src/client.rs) | 已有 offer、answer 和 ICE 消息处理，可作为互通基线 | 自托管部署须核查发起端启用策略、代理限制、hbbs 版本和 ICE 转发。服务端能转普通中继不等于已支持 WebRTC，hbbr 也不等于 TURN |

优先使用可审计且许可明确的浏览器协议实现，保留[原项目许可](LICENCE)和署名。若 Lux 没有可复用的浏览器核心，单独评估从已有协议实现可移植的 JS/WASM 客户端工作量。先用隔离环境证明“登录 → 普通授权 → 解密首帧 → 键鼠回显”，再铺完整界面。不能用服务器解密、转码桌面或修改 Windows 核心来掩盖互通缺口。
#### 当前组件专项（非真实远控验收）

- `web/remote/index.html` 和 `web/remote/src/page.js` 提供登录后独立页面，默认适应窗口，可切原始尺寸，工具栏显示相对鼠标和 Ctrl+Alt+Del。没有 `MUMUDESK_WEB_CONNECT` 适配器时明确显示“未配置网关”，不显示已连接或首帧。
- `web/remote/src/session.js` 向 `/api/web/sessions` 请求短效 `signal_ticket`，密码字段会被拒绝，票据放 WSS 首帧而不放 URL。直连建立失败时，按 `/api/web/sessions/{id}/relay` 申请独立 `relay_ticket`，再用 WSS 首帧核销并转发二进制加密字节流，等待网关 `ready` 回执后才标为中继已连接。`web/backend/app.py` 在 `/remote/` 静态提供该页面。
- `web/remote/src/video.js` 真实 `VideoDecoder` 输出后才计绘制帧，H.264 优先，队列过大或停帧会请求关键帧，WebCodecs 不可用时使用仓库内许可明确的 `web/remote/src/vendor/jmuxer-2.1.4` fallback。`input.js` 覆盖鼠标、滚轮、组合键、中文输入法提交和失焦释放，`files.js` 仅在页面明确选择后分块并报告回压、进度和保存手势。
- 本地证据为 Node 32/32 组件测试和静态语法检查，另有本机 Chrome 合成 H.264 WebCodecs 16/16、MSE 16/16 帧及像素/回执匹配。它们不能证明网关、被控授权、首帧、实际路径、帧率、延迟、码率、文件双端或手机浏览器。正式状态仍为“未通过”，等待 Lux 提供接口和两台授权真机。

#### 会话与网关接口草案

所有 REST 均需验证账号登录、目标、归属和额度。页面默认请求对方普通“接受”，输入设备密码是另一种已有授权方式。先确认被控端身份和端到端安全握手，校验失败即停止。**设备密码只在浏览器临时内存中用于受信远控协议的端到端认证**，用后清空。网关不收密码或可复用的密码等价物，禁止出现在 REST、地址栏、信令、日志、本地存储、崩溃上传和分析事件中。账号登录不能替代对端授权。

| 方法与路径 | 请求、回执和限制 |
| --- | --- |
| `POST /api/web/sessions` | `{peer_id,login_method,requested_caps,client_codecs}`，`login_method` 默认 `request-approval`，可选 `password` → 201 `{session_id,expires_at,signal_ticket,ticket_expires_at,ice_servers,allowed_transports,directory_revision}`。能力是请求上限，实际授权由被控端回执决定 |
| `WSS /api/web/sessions/{id}/signal` | 首帧消费一次性 `signal_ticket`。`{type,seq,payload}` 交换 offer、answer、ICE、状态和错误，按现有协议传递受保护信令。禁止票据放 URL。只连接本会话目标 |
| `POST /api/web/sessions/{id}/relay`、`WSS /api/web/sessions/{id}/relay` | 直连不可用且策略允许时签发独立一次性 `relay_ticket`，回 `{relay_id,expires_at}`。WSS 首帧核销后仅转发受信目录中已配对的加密字节流。节点由网关授权选择，浏览器不得指定任意主机或端口 |
| `GET /api/web/sessions/{id}` | `{state,allowed_caps,transport,relay_id,endpoint,observed_at,expires_at,error_code}`。网关未观测到的字段为 null，分配候选不等于实际路径，连接安全只由端到端握手结果确认 |
| `POST /api/web/sessions/{id}/reconnect` | 回新会话代次、短效票据和可用路径。旧票据失效，重新确认账号及对端许可。拒绝、撤权、主动断开、密码错误均不自动重试 |
| `DELETE /api/web/sessions/{id}` | 幂等结束，204，撤销票据、关闭网关通道。退出登录时网页同时关闭本地 DataChannel、媒体和输入，清空临时状态 |

- 所有票据建议 30 秒有效，绑定账号、目标、会话代次、用途和允许能力，服务端原子核销。WSS 校验严格的同源 Origin，未核销前不转发。账号失效或越权返回 401/403，失效会话 410，限流 429，节点无容量 503，附 `{code,request_id,retry_after_ms}`。审计仅记必要的脱敏标识、结果和时间。参考 [OWASP WebSocket 安全建议](https://cheatsheetseries.owasp.org/cheatsheets/WebSocket_Security_Cheat_Sheet.html)。
- 复用上游 WSS 时，Lux 核对 hbbs/hbbr 的 21118/21119 服务能力和网关路径映射，浏览器只走同源 HTTPS/WSS 443。直连成功即释放未使用的网关资源。TURN 仅在部署了受控 [TURN 服务](https://www.rfc-editor.org/rfc/rfc8656)且提供短期授权时列入候选。不得同时使用两条付费转发路径。直连后网关不能仅靠关掉信令强制切断点对点数据，需验证令牌失效后的浏览器退出及被控端断开行为。
- 页面依次区分连接中、等待授权、已连接待首帧、正在显示、重连、拒绝和已断开。采用 [WebRTC 统计规范](https://www.w3.org/TR/webrtc-stats/)中 `selectedCandidatePairId` 关联两端候选。任一端为 `relay` 就记 `webrtc-turn`，确认两端均非中继才记 `webrtc-direct`。WSS 数据经网关转发记 `websocket-relay`。仅使用 WSS 信令不会改变直连判定。取不到路径或无法关联目录时注明待核实，严禁用候选、按钮或域名冒充实际中转。

#### 小带宽预算

以下均为**设计上限与容量估算，未实测**。先按两台独立节点上行分别 3 和 2 Mbps、各预留 20% 计算。默认适应窗口，建议从 H.264 720p、20 FPS 启动，画面稳定且有余量才尝试 30 FPS。视频预算 850 kbps，音频 40 kbps，键鼠和控制合计 50 kbps，协议及重传暂估 15%。每路约 `(850+40+50)×1.15=1081 kbps`，双向转发出口合计限 1.10 Mbps。这里的 FPS 是申请档位，开销和可达画质须用真机修正。

| 计量条件 | 3 Mbps 节点 | 2 Mbps 节点 |
| --- | --- | --- |
| 只限制出口，可用 2.40 / 1.60 Mbps | 常规最多 2 路，共 2.20 Mbps | 常规最多 1 路，共 1.10 Mbps |
| 入口和出口合并限速，每路合计约 2.20 Mbps | 常规最多 1 路 | 常规 0 路。降至出口 0.70 Mbps、进出合计 1.40 Mbps 后最多 1 路 |

1.10 Mbps 持续一小时约 0.495 GB 出口，进出合计约 0.99 GB，按十进制计算。网关与 hbbr 如有跨机回源，还要单列回源带宽，禁止一条会话重复结算。Lux 需确认实际限速方向、剩余容量和会话计量口径。

拥塞时先降码率，再申请 540p/15 FPS、360p/10 FPS。只申请被控端支持的参数，回读不足时明确显示受限。文件传输只能使用同一预算的余量，输入优先，积压时暂停文件。按 [DataChannel 排队量](https://developer.mozilla.org/en-US/docs/Web/API/RTCDataChannel/bufferedAmount)、画面到达、RTT 和丢包调节。游戏模式不绕过限速。持续超限时由网关拒绝新增中继并明确提示，保留直连尝试。

#### 页面能力和真机验收

| 功能 | 设计与需要的真实证据（尚未取得） |
| --- | --- |
| 首帧和解码 | 依据 [WebCodecs 能力检测](https://developer.mozilla.org/en-US/docs/Web/API/VideoDecoder/isConfigSupported_static) 和 [H.264 封装规范](https://www.w3.org/TR/webcodecs-avc-codec-registration/) 协商 profile、参数集与关键帧。优先 WebCodecs，失败后尝试有许可的 WASM 软件解码或双方支持的其他编码。无可用解码器显示原因。实拍首帧、适应窗口、原始尺寸、全屏及降级路径 |
| 输入和移动端 | 鼠标移动、点击、滚轮、拖拽、组合键、中文输入法提交、相对鼠标开关，失焦释放按键。手机实测触控、软键盘、旋转和重连，无白屏。浏览器拦截的组合键走已授权工具栏动作 |
| 剪贴板和文件 | 双向文本，遵守[浏览器剪贴板用户手势限制](https://developer.mozilla.org/en-US/docs/Web/API/Clipboard_API)。受限时提供可见粘贴或复制按钮。上传和下载显示实际进度、取消及失败，截取拖文件、完成页和两端文件大小与 SHA-256 |
| 控制与安全 | 画质、游戏、Ctrl+Alt+Del、重启、黑屏隐私按对端能力和授权显示。高影响动作需明确确认并有回执。检查未登录、拒绝、授权撤销、断开、主动重连及退出账号。无回执不显示动作成功 |
| 路径和性能 | 两台正常电脑异网实测直连及两台受控中继，另测手机。使用同一动态负载和固定采样时段，逐路记录实际节点、首帧时间、已绘制帧数/时长、RTT 中位和 P95、收发字节差换算码率、节点出口和丢包。鼠标输入到画面反馈单独测量，不用 RTT 代替。每个界面留连续脱敏截图，串起登录、授权、打字、拖文件、断开、重连和最终回执。无需新增录像功能 |

### Lux 确认单

四项选择均已确认。待补材料为管理员脱敏列表、操作回执和测试身份，以及两台授权真机及 Web 网关互通入口。定制 hbbs 限制实效已由 Lux 报告部署，客户端尚缺生产回执证据。无需私钥、生产账号、设备口令或真实邮件。

### 第 3 至 6 项后端依赖预告

仅供 Lux 估算后续工作量。路径和结构为提议，不要求本轮一并上线。每一阶段开始前再单独确认。涉及管理员的操作均须服务端鉴权和审计，变更带 `reason` 和防重复请求标识。

| 顺序 | 拟用接口与字段 | 后续真机证据 |
| --- | --- | --- |
| 3 贡献端 | 兼容 `/api/console/relays`，按节点增加启停、探测、心跳、统计。`{enabled,upload_kbps,monthly_bytes,schedule,timezone,cpu_percent}` 默认关闭。`{probe_id,rtt_ms,measured_kbps,heartbeat_at,online_until,today_bytes,month_bytes,earned_points,active_count}` 只报人数。停用立即停转发与摘除，掉线过期，虚报降权 | A 限速、上线、关闭和下线时间线，B 经 A 连 C |
| 3 计量与兑换 | `POST /api/relay/sessions/{id}/usage` 按来源记录 `{seq,node_id,route,tx_bytes,rx_bytes,observed_at}`。独立两方按相同方向对账，取小并去重，偏差超阈标异常不结算。`GET /api/points/ledger` 返回 `{entry_id,session_id,at,bytes,delta,balance,rule_version,status}`。`GET /api/points/products`、`POST /api/points/redeem` 配置流量包和会员时长。按十进制 GB，贡献节点使用者扣 100、贡献者得 80、公共池得 20，官方扣 200，打洞免费。余额不足明确提示且只试直连，不自动扣款 | 同一会话对上 B 扣分、A 入账、公共池、管理员账本和异常不入账 |
| 5 管理员 | `/api/admin/relays` 扩充在线时长、负载、评分、封禁及调权。`/api/admin/overview`、`/api/admin/alerts` 汇总日周月流量、节点数、打洞率、发行与回收，告警含集中掉线、带宽打满和异常流量。`/api/admin/users/{id}/points`、`/api/admin/rules` 涵盖余额、明细、兑换、调账日志、初始积分、汇率、倍率、贡献默认上限、定价、对账阈值与邀请规则 | 普通账号拒绝访问，管理员截图与审计号一致 |
| 4 邀请 | 扩展 `/api/account/invite_codes` 和 `/api/admin/invite_codes`。个人复制、重置和统计 `{code,link,invited_count,earned_points,reset_at}`，重置立即废旧码。批量、导出、停用 `{count,max_uses,used,expires_at,channel,status}`。`/api/admin/invite-tree` 和规则含 `{parent_id,contribution,registration_mode,min_usage_seconds,reward_both,share_rates,caps}`。开放、仅邀请、关闭三档，按 IP 和设备限刷，实用时长达标才发注册奖励，贡献与消费分成分别封顶。整线封禁先预览范围并确认 | 新旧码、双向奖励、延迟发放、分成与限额、管理员导出及封禁留痕 |
| 6 体验与安全 | 多屏、声音、隐私屏复用会话能力和回执。保留现有 `/api/console/connections` 历史格式，独立被控审计 `/api/console/access-audit` 拟含 `{session_id,controller_display,started_at,ended_at,duration,route}`，仅归属者可查。`POST /api/diagnostics/crashes` 经预览脱敏和用户确认，回 `report_id`。GitHub Release 选择 `stable/beta`。`/api/account/sessions`、`/api/account/security/events`、`/api/account/2fa` 管理登录设备、撤销、异地提醒和两步验证 | 两台正常电脑的多屏、声音与隐私恢复，审计时长、上传回执、更新渠道、设备撤销、提醒及两步验证截图 |

---

## 历史记录（以下不代表当前版本）

下文保留旧包和旧实验的时间、现象与证据。历史行中的“本轮”“当前”“最新”均指对应批次。当前发布状态及验收结论只看文首[当前验收总表](#当前验收总表)。

### v1.1.0 与 v1.1.1 的改动范围（历史）

- v1.1.0 的 UI 涉及 `mumudesk_shell.dart`、`mumudesk_home_page.dart`、`mumudesk_account.dart`、`mumudesk_settings.dart`、`mumudesk_game_mode.dart`、`mumudesk_session_status.dart`、`remote_toolbar.dart`、`server_page.dart`、`file_manager_page.dart`、`chat_page.dart` 和 `install_page.dart`。更新、状态、托盘、安装、手柄和会话涉及 `src/mumudesk/update.rs`、`src/flutter_ffi.rs`、`src/mumudesk/host.rs`、`src/tray.rs`、`src/platform/windows.rs`、`src/server/gamepad.rs`、`src/client/io_loop.rs` 和 SDL/ViGEmBus 桥接。独立 Win11 Rust 1.75 副本曾完成测试目标编译，19 条警告。Dart 分析当时有 129 条 info，无 error 或 warning。该批结果不覆盖 v1.1.1 的实机交互。
- v1.1.1 的行为变更集中在 `src/client.rs`、`src/mumudesk.rs`、`flutter/lib/common/widgets/overlay.dart` 和 `flutter/lib/desktop/pages/remote_page.dart`。版本锁文件修正后完成打包。不能从构建成功推断已解决用户反馈的三项问题。

## 历史 Windows 1.0.0 包体记录

GitHub Actions 仅用于正式打包，未用于功能验收。Run `50515642238` 的 `windows` job 成功，`publish=false`，没有创建 Release。Artifact `17321149598` 的 SHA-256 为 `d9b8948a4a0f65dac34d5771dac6b205a7029dd2950b7a418a54e3519e1ae942`。

- 安装包工作流会把官方 ViGEmBus 1.22.0 安装器放入 `drivers/`，构建时固定 SHA-256 `89220A7865076B342892F98865F3499FB7C4CFD673159E89D352C360FD014C6A`。安装页新增可选的“安装 ViGEmBus 手柄驱动”，静默安装支持 `--silent-install vigembus=1`。安装脚本使用 Windows 已提升的安装上下文，用户拒绝 UAC 时不伪报成功。
- 远程工具栏把游戏模式和手柄放到沐木 Windows 一级按钮，手柄不再藏在键盘菜单。手柄设置在驱动缺失时提供包内安装器按钮。该入口已做静态分析，尚未在两台真实 Windows 上验证驱动安装、XInput 透传和卸载。
- 连接信息面板继续区分直连与中转，并读取本次连接实际请求的 relay endpoint。目录未回报时显示“节点待回报”，不把 QClaw 或华为上海写成已使用。两台官方中转的真实测速、切换和朋友跨网会话仍未验收。
- 安装说明见 [`docs/MuMuDesk-Windows-Install.md`](docs/MuMuDesk-Windows-Install.md)。MuMuDesk Windows 新会话在用户默认文件没有明确保存 `view_style` 时返回 `adaptive`，已有明确保存的 `original` 不会被覆盖。改动在 `src/ui_interface.rs`，没有修改 `libs/hbb_common` 子模块。

-正式包下载目录为 `C:/Users/Administrator/Downloads/MuMuDesk-1.0.0-Windows-x64-0b548b9f7/`。其中安装包和便携包均为 30,538,240 字节，SHA-256 均为 `9e6a08e070ac1fe7abd631bf20a64d2795cffa80caf2a1a7da6cf595d207fd21`。包内 `drivers/ViGEmBus_1.22.0_x64_x86_arm64.exe` 路径已在两个封装 EXE 中回读，来源和 SHA 由打包步骤固定校验。artifact 下载 ZIP 的本机副本在同目录带时间戳的文件名下。
- 安装包未签名，安装前须核对 `SHA256SUMS.txt`。安装页选装驱动，静默参数为 `MuMuDesk-1.0.0-windows-x86_64-install.exe --silent-install vigembus=1`。完整安装、驱动安装、卸载、XInput 透传仍需在两台真实 Windows 上由用户验收，不能仅凭构建成功判定通过。

## 更早的 1.0.0 包体记录

- 构建提交是 021587269a9cae759355892c985b7e1c839db55f，GitHub Actions run 50505142697，Windows job 成功，publish 被跳过，未创建 Release。
- 安装包是 MuMuDesk-1.0.0-windows-x86_64-install.exe，本机下载目录为 C:/Users/Administrator/Downloads/MuMuDesk-1.0.0-Windows-x64-021587269/，大小 26836992 字节，SHA-256 eef7a5bba2d6ec671f0ad6515700fa3d00d5d2b55fa8e7c75204ea252240a15e。随包 SHA256SUMS.txt 已逐项回读一致。该包未签名，安装前须核对哈希。
- 包体检查确认 x86-64、安装入口、MuMuDesk.exe、Flutter 资源、打印驱动、虚拟显示驱动和 108 个压缩条目均完整。包内含生产 SERVER、账号 API、公钥、注册/登录和自定义 ID 客户端路径。没有测试 IP、测试证书、测试数据库或实验室标记。
- 双中转策略是运行时发现。QClaw 是内置首选，华为上海不写死，由生产 GET /api/relay/nodes 目录下发。打包时该目录在当前地址返回 HTTP 404，因此本次只证明包带有目录读取逻辑，不能把华为上海当前可用或双中转切换写成已验收。

**统一验收未通过。** 会话 652 的普通授权、持续绘制、双向剪贴板、桌面内双向文件和键鼠结果保留，未重测。强制中转、独立文件窗口、自动重连和 Lux 隔离改名仅在总表所列范围内有效。

**虚拟机最差情况记录。** 这台 Win10 来宾没有可用硬编，帧率不设验收线。只验核心功能、DXGI 采集、选码、软件编码线程分配、60 档升速、拥塞保护与解码回读。下表分开列出 Win10 实际结果、Win11 本机组件结果和仍缺的双端证据。动态帧率、游戏画质与鼠标反馈留给两台正常 Windows 真机。没有重复发起授权或要求重开来宾。

提交 `725fc1470` 的标题把专项验证写成了补齐双端核心验收，表述有误。[旧交接存档](https://github.com/mumu922/mumudesk-client/blob/725fc147023baa087b90c79c662fd23b7d030f3f/HANDOVER.md) 的交付、构建状态和任务顺序已失效。下表仅保留当时判定。历史失败用于复现，独立验证程序的结果见末尾专项索引。[验收单](WINDOWS_ACCEPTANCE.md) 保留操作步骤，[功能表](WINDOWS_FEATURES.md) 只表示源码入口。

## 历史验收明细（各项仅限原测试环境）

| 验收项 | 判断与范围 | 证据、问题和下一步 |
| --- | --- | --- |
| Win11 主控 → VMware Win10 来宾，普通授权、真实首帧与持续绘制 | 已真实通过（本机 VMnet8 会话 652，单屏软件渲染） | 主控收到 peer_info 后 631 ms 绘制首帧，2558 × 1360。8 分 39.334 秒内至少绘制 2190 帧，首尾采样间平均 4.215 帧/秒。已保留第 30、80、992 和 1700 帧。该项仅确认授权后持续收到并绘制画面。 |
| 双向中文文本、图片、无重复回写 | 已真实通过（同一会话 652） | 双向文字逐字一致，两张图片各 713 个像素匹配。4 次复制合计 8 次序号检查均稳定，观察时间为每次源端 2.2 秒、目标端 3.35 秒。 |
| 双向文件复制粘贴 | 已真实通过（同一会话 652，桌面文件通道） | Win11 → Win10 为 1048599 字节，反向 1572905 字节。双端落盘 SHA-256 分别匹配。独立文件窗口结果见下，冲突处理仍缺双端记录。 |
| 鼠标移动、左键和键盘输入 | 已真实通过（同一会话 652） | 主控走现有 Flutter 输入处理，来宾测试框收到一次左键和六个按键，回显 mumu72。第 992 帧可见。未测物理鼠标到屏幕刷新的完整延迟。 |
| 同网直连和加密状态 | 已真实通过（本机 VMnet8 会话 652） | 单次 TRANSPORT true true，26 次核对都是同一主控进程和同一对 TCP 端口。仅证明该连接实际直连且客户端报告已加密。 |
| 注册、临时登录、地址簿、分组读写和账号隔离 | 已真实通过（Win11 账号页组件与本地 HTTPS 后端） | 两个普通测试账号、本地验证码。B1 完成注册及登录，A3 在页面新建分组并移入设备。B2 未读到 A 的数据。A4 新进程重登后回读到同一中文设备名和分组，版本 1。 |
| 地址簿在线状态和服务不可用提示 | 已真实通过（Win11 账号页组件、VMnet8 来宾心跳） | A6、A8 使用实际 Rust 回调，来宾显示在线，未注册的合成对照设备显示离线。A8 停用隔离服务后两张卡片均为未知。没有借此推断远控授权。 |
| 本机注册与服务状态判定 | 已真实通过（Win11 原生分支、主窗口模型及首页组件，模拟响应） | 正延迟但注册未确认时不再显示在线。13 次轮询核对异常及恢复，12 个首页场景核对提示和操作。安装版服务停止时隐藏验证信息，便携版按被控进程反馈显示。与下方旧版真实重连记录分开。 |
| 隔离服务中断后的自动重连 | 已真实通过（本机 VMnet8、Win10 原客户端未重启） | 仅停止本机隔离 hbbs/hbbr 后，5 秒截图仍为缓存的“在线”。等待约 65 秒，来宾截图真实变为“服务暂不可用”。使用同一 `fixture.pub`、`transient-oldkey` 重启 hbbs `37116` 和 hbbr `37117/37217`，没有重启来宾 MuMuDesk，约 12 秒后截图恢复“在线”，hbbs 中原设备记录未变。证据见 `C:/Users/Administrator/Downloads/MuMuDesk-Windows-acceptance-20261219/reconnect-auto/summary.json`、`guest-service-down-65s.png` 和 `guest-service-recovered.png`。该项只证明本机隔离服务恢复，不代表异网或生产中转。 |
| 强制中转桌面 | 已真实通过（本机 VMnet8、一次普通授权中转会话） | 控制端和来宾 DLL 相同且公钥匹配。主控 TRANSPORT true false，到 hbbr 端口 37117 的连接为 Established。首帧 825 ms，收包 636 ms，首次解码 104 ms，绘制 85 ms，2558 × 1360。来宾授权日志未取到，未证明会话中途切换或异网中转。 |
| 端到端加密 | 未通过 | 652 和 50188 均有主控加密标志，缺被控身份校验与中转只能转发密文的对应证据。需核对两端实际握手和中转转发路径。 |
| 直连与中转的选择顺序 | 已真实通过（仅 Win11 原生组件，模拟完成时间和失败） | 12 个路径竞速用例覆盖直连先到、等待窗口内直连胜出、失败和超时使用中转。只验证选择逻辑。 |
| 直连失败回退 | 未通过 | 缺未启用强制中转、确实无法直连时的真实会话。需同时记录直连失败原因、自动回退路径和收到的桌面画面。 |
| 双中转选优和故障切换 | 未通过 | 专项已观察到停服后新连接改用另一端口。还需对照客户端测速、两端实际出口和桌面会话失效后的恢复。 |
| 共享中继与计量 | 未通过 | 专项核对了独立转发器与上报去重。需用批准的测试节点连接实际桌面，核对双方选择、计量和撤回后的新连接。 |
| 连接记录 | 已真实通过（本机 VMnet8、中转桌面会话的正常关闭记录） | 正常关闭后的原生回读为 started=1797673410574, seconds=210, direct=false。旧异常条目仍保留为历史未结束记录。 |
| 独立文件管理窗口 | 已真实通过（本机 VMnet8、中转文件窗口、单个中文文件往返） | 主控 37244 收到普通授权后记录 FILE_READY。传输验证-74d92.bin 上传和下载回读均完成，大小和 SHA-256 一致。预置 NOTICES.Z 在选择阶段停止，未把该子项写成通过。 |
| 并发文件复制和断线恢复 | 未通过 | 650 的首轮文件读取阻塞后断线。652 的顺序收发未复现。并发与极端断线列入后置清单。 |
| Win10 来宾本地采集与编码，6 段 | 已真实通过（仅本机 Win10 采集与编码测量） | 普通窗口可见、保存完成，2558 × 1360，8 个逻辑处理器。六段共 1248 次有效输出，采集错误 0。保留原始计时和 6 张测量窗口截图。此项只确认测量链路与真实编码路径。 |
| 画质预设、60 档升速和退出恢复 | 已真实通过（本机 VMnet8 原有会话 49304，仅控制与回读） | 依次应用并查询流畅、均衡、高质量、60 档和普通档。60 档初始目标 30，4.126 秒后查询目标 60，退出恢复 30。只证明实际控制值变化。 |
| 选码、软编多线程、拥塞保护及解码回读 | 已真实通过（Win11 本机组件，回执及网络负载为模拟输入） | 协商、退出恢复和手选保留见下文。三种软编在 2631–2714 MiB 可用内存下自动分配 2 个线程。拥塞与恢复 10 项成功。解码器读回 780 个正确尺寸的 4:2:0 合成帧，1 个 AV1 色样超出阈值。 |
| 新版策略在 Win10 来宾生效 | 未通过 | Win10 独立采集程序使用调线程前的编码器，原生初始化为单线程。旧中转日志能证明升档与回退，不能证明新版选码、多线程和拥塞处理在该来宾执行。待下一次允许使用新版的隔离测试时只核对实际决策和解码结果，无需追测虚拟机 FPS。 |
| 真机动态帧率、游戏画质和鼠标反馈延迟 | 本机测不了 | 缺两台正常 Windows 真机、可供测试的硬编和持续运动画面。另记两端 GPU、编码器、源刷新、首帧、持续实绘及输入到对应画面的时延。VMware 最差情况样本不外推到正常电脑。 |
| 历史鼠标取证 | 未通过 | 46648 未找到目标布局。37416 五次移动只出现两次颜色变化，未核实与真实输入的对应关系。不能将主控接收至绘制的约 14 ms 当作鼠标延迟。 |
| 产品截图与本地保存 | 已真实通过（本机 VMnet8 会话 49304，单屏） | 真实会话调用截图接口，完成回调和保存。原始 PNG 为 2558 × 1360、3669915 字节，已核实原图和脱敏区域摘要。未验多屏合并和系统保存对话框。 |
| 白板绘制与清除 | 已真实通过（本机 VMnet8 会话 46648，单屏旧版普通档和 60 档） | 两轮绘制与清除回执完整，两张运动帧的笔迹坐标和日志一致。未覆盖工具栏拖动、多人或新版节拍。 |
| 屏幕墙预览生命周期 | 已真实通过（仅 Win11 Flutter 组件，模拟两个会话） | 两张预览独立。失效图在 4.1 秒被撤下，5 秒时只刷新缺帧且未遮挡的画面。移除标签后旧图和文字消失，关闭后不再请求刷新。 |
| 两路真实屏幕墙 | 未通过 | 49304 单屏 7 次回读 wall=true，含关闭前最后一次。该值只表示单个会话的预览源完整。缺两个有效授权标签同时显示和断开失效证据。 |
| 语音取消、撤权和排队音频 | 已真实通过（仅 Win11 组件，内存消息和设备记录桩） | 主控 9 种通话情景，被控 7 种。取消后迟到的接受不再请求开启录音，声音撤权会停止通话并拦截排队音频。未录音。 |
| 远程声音与语音 | 未通过 | 被控端只确认枚举到一个音频设备。缺两端真实播放、收音和挂断记录。需在授权的双端核对桌面声、静音、双向通话及撤权后设备释放。 |
| 聊天目标、回复和键鼠消息 | 已真实通过（仅 Win11 界面组件及原生内存通道） | 关闭或目标不匹配时聊天只读。两名模拟联系人仅各收到一次发送调用。六条测试消息、六条回复逐字匹配，鼠标、键盘和笔四条合成事件顺序正确。 |
| 双端文字聊天 | 未通过 | 49304 只有主控发送调用返回，缺来宾显示和回信。需在双方可观察的授权会话内核对每条消息的目标、内容和顺序。 |
| 双端快捷键 | 未通过 | 652 覆盖普通输入。另有 25 个快捷键及 2 个 Unicode 用例，未观察到来宾组合键对应操作。需核对远端动作、失焦和切换标签后的修饰键释放。 |
| 输入屏蔽撤权路径和菜单回执 | 已真实通过（仅 Win11 代码分支记录桩和 Flutter 菜单组件） | 模拟撤销键鼠、撤销屏蔽许可和切为只读均从重复开启变为一次开启、一次释放。支持回执时菜单等待成功回执，只读时不再提供新屏蔽。未调用 Windows 系统屏蔽。 |
| 双端权限管理 | 未通过 | 652 只覆盖普通接受时允许的操作。缺实际受控端撤权与输入恢复记录。需有现场恢复途径，验证撤权后主控停止操作、被控本地键鼠恢复，重连仍服从新权限。 |
| 锁屏与隐私屏 | 未通过 | 缺来宾本地观察和恢复记录。需有人可在来宾本地恢复桌面后再测。 |
| 账号、地址簿、分组和密码同步的双端流程 | 未通过 | Win11 组件结果见上。还缺 Win10 客户端界面和凭据库回读、跨机同步后使用该密码连入的证据。 |
| 自定义 ID 客户端联调 | 已真实通过（Win11 隔离客户端、loopback Lux hbbs，不含生产） | 本轮客户端嵌入专用公钥，服务端 38116 只绑定 127.0.0.1。格式错误 3bad 在客户端本地拦截。占用名回包 3，LuxDesk19 和 LuxHome19 改名回包均为 0，主页和数据库读回新 ID。改回已退役 LuxDesk19 回包 3。旧 ID 的 UDP 心跳被日志记录为 ignored，TCP 查询回包 5a00。服务端重启加载 2 个墓碑，客户端重启后仍读到 LuxHome19，旧 ID 仍未复活。该项是 Win11 客户端对 Lux 隔离版的 loopback 联调，不代表 Win10 客户端或生产部署。 |
| 本机 CMD 终端组件 | 已真实通过（Win11 非交互窗口站，真实 CMD 与 ConPTY） | 24×88 调到 29×102，计算 1729×193 并收到中文回显，924 ms 匹配。7 个回复共 594 字节，退出码 0，终端登记清空。 |
| 远程 CMD | 未通过 | 桌面授权没有覆盖独立终端会话。需在获准的来宾临时目录核对请求、终端回显、撤权和关闭后的进程。 |
| TCP 端口映射 | 未通过 | 本机流控用例只测配额和收发限制。缺真实隧道两端收发、拒绝和关闭证据。需使用独立测试端口与可核对内容。 |
| SSH 与 RDP | 未通过 | 尚未核实来宾 SSH、RDP 服务和测试身份能否登录。需在获准的测试账号下核对隧道及系统客户端结果。 |
| 无人值守与开机自启 | 未通过 | 652 为便携版普通点击授权。缺来宾安装后的服务状态、重启和无人值守实际连接记录。 |
| 更新前本机活动会话检查 | 已真实通过（仅 Win11 安装条件和真实会话表，合成窗口） | 服务报告空闲而主控仍有会话时，桌面、文件、摄像头、终端、端口映射和 RDP 六类由误放行改为延后。未运行安装程序。 |
| 增量更新与会话连续性 | 未通过 | 历史差量合成和安装条件没有覆盖真实安装。需用隔离签名版本核实会话一直可用、最后一条连接关闭后才更新、重启版本正确。 |
| 物理多屏、摄像头与打印 | 本机测不了 | 来宾只枚举到 1 屏、0 摄像头。打印机首次枚举失败，后一次返回 0。缺第二块屏、摄像头、打印目标和驱动。 |
| 虚拟屏与 HDR 预览 | 本机测不了 | 缺可用的虚拟屏驱动和获准的安装环境。HDR 预览还需被控 HDR 屏及主控 10 位输出。 |
| USB/IP、手柄与数位板 | 本机测不了 | 来宾未发现 usbipd 或手柄，缺可接入的 USB 设备、配套驱动、手柄和 Windows Ink 笔。 |
| 不同真实网络打洞率、生产双中转切换 | 本机测不了 | 两端同在 VMnet8 NAT，缺独立外网和 Lux 部署的联调环境。不访问生产节点。 |

## 聊天、注册界面与路由选择

本批资料在 `C:/Users/Administrator/Downloads/MuMuDesk-Windows-acceptance-20261219/core-chat/`。界面图均标注模拟服务响应。运行本目录的 `python verify.py` 核对本批 20 份文件与前批原生用例去重。没有发起新的双端连接。

- 旧聊天模型在检查目标前插入本地消息，重置时使用整数查找以 MessageKey 为键的历史。正常发送一次后关窗、重置、切到不同目标，旧版累计三次调用且重置后仍有两条历史。修复后只调用一次，重置后主控旧消息数为零。被控端独立联系人记录保留，断开、移除或编号被另一个联系人复用时不发给旧目标。见 `before.txt`、`after.txt`、`cm.txt`。
- 原生内存流中，主控一般队列六条消息，专用输入队列四条。主控序列化和被控处理分支收到的中英文混合消息逐条匹配，回复进入 Flutter 事件构造路径。被控 IPC 用记录桩。两种队列复用同一流，不能由此推断独立网络通道、实际延迟或来宾显示。见 `chat-bridge.txt`。
- 首页曾同时显示“本机服务已停止”和“由你在弹窗中确认”。安装版现在要求本机服务运行且被控端有响应才显示验证方式。便携版不要求安装服务，网络注册状态与本地验证配置分开。对照 `before-panel-stopped.png` 和 `panel-stopped.png`。实际聊天页控件在目标有效时可输入，关闭或目标不符时只读。见 `panel.log`。
- `extra-native.log` 的 41 项分别为路径选择 12、快捷键 25、Unicode 2、仅接受连接模式 1、分辨率回退 1。用例使用模拟输入，无网络打洞或受控真机操作。

## 本机核心组件复核

`f3aa88a81` 的证据位于 `C:/Users/Administrator/Downloads/MuMuDesk-Windows-acceptance-20261219/core-followup/`。使用目录中的 `python verify.py` 核对 16 个文件的 SHA-256 与关键日志。未建立新远控会话，未启动测试中转或录音设备。

- **在线状态**。注册被拒时服务仍可能报告正延迟，旧 UI 丢弃 IPC 中的注册确认位。对同一个模拟输入 `(23, false)`，Windows 沐木的原生处理分支现在返回 -2，其他品牌和注册成功路径保持旧值。被控进程同时回报是否要求部署。首页、账号、设置和更改 ID 入口共用本机状态。主窗口读取失败时撤下旧的在线值。中间方案的 500 ms 本地读取超时曾覆盖下一轮刚恢复的在线结果，现将此本地调用限定在 400 ms 内。见 `reg-before.txt`、`reg-after.txt`、`poll-boundary.log`、`flutter.log`。此超时不改变网络心跳期限。
- **语音**。旧主控本地取消、对方挂断和等待期间撤权时仍保留请求时间戳。迟到的接受可触发录音启动请求，旧的不同时间戳应答又会消耗新请求。现按对应请求处理，取消与撤权释放发送端，发送失败及无默认输入设备不再显示等待或接通。被控端原来在未授权语音时也处理来流，现需音频权限且已接听。仅挂断时允许仍有权限的普通桌面声音。早期和修后对照见 `voice-*.log`、`voice-host-*.txt` 和 `shortcut-before.log`。麦克风为记录桩，未证明真实设备初始化、拔插或同时通话。
- **本地终端和更新**。终端经真实 TerminalServiceProxy 发送窗口调整、算术和中文输出，`cmd.log` 核对结果及子进程退出。更新器原来只依赖服务空闲及连接计数，主控会话表已经登记而计数滞后时仍可安装。现在额外核对当前进程的会话表。服务忙或未知仍延后，服务空闲、计数为零且窗口全部关闭时条件才放行。见 `update-before.log`、`update-after.log`。没有验证独立进程同时启动的竞态。

## 已授权会话的核心功能复核

本节对已有授权期间的日志、原图及文件摘要重新核对，未重跑会话 652 或自动重连。证据根目录为 `C:/Users/Administrator/Downloads/MuMuDesk-Windows-acceptance-20261219/`，本次核验汇总见 `core-windows/README.md`。

- **49304 截图**。只取第一次 UI_PEER 到 HISTORY_CLOSED 的记录。`sessionTakeScreenshot` 使用当前显示器，收到无错误的回调后，`sessionHandleScreenshot` 选择保存，日志 `SCREENSHOT true true` 表示接口返回空错误且文件在磁盘存在。原始产品截图 SHA-256 为 `eba641295df016e15eae5b30a58f36178933cf63ecaee926268b1c7b2ba94223`。独立远控画面与产品截图同尺寸，全图 54400 个采样点中 54006 个的 RGB 各通道差不超过 24。两份脱敏区域分别与各自原件比对，13340 个样本各自全匹配。见 `relay-49304/screens.json` 和 `core-windows/screenshot-49304.json`。
- **46648 白板**。普通档与 60 档各收到实际绘制和清空的对应版本回执。最初名为 stroke 的第 12 帧在回执前采集，未见笔迹，剔除。第 14 帧识别到 x=1139，目标 1140。独立复核原始 PNG，第 49 帧为 x=1556，第 174 帧为 x=1591，对应行 944–1110 均检出 167 行笔迹。两次清空后均为 `CLEARED -1`。见 `fps-46648/fps-46648.tsv` 和 `core-windows/whiteboard-46648.json`。此处测实际白板消息、被控显示回执和主控回传图像，未用旧日志代表新节拍。
- **49304 档位**。按 `relay-49304/trace-ui-49304.tsv` 的查询回执，profile 依次为 0、1、2、3、60、0，目标依次为 30、30、30、30、60、30。该会话没有可用的动态画面帧率测量。`core-windows/native-components.log` 保留本机构建组件的 49 项结果，含拥塞及恢复 10 项。持续 400 ms 延迟时先降码率再降帧，1200 ms 严重延迟下目标降至 15，2500 ms 无回执后降至 7。此处为确定性模拟输入。

## 帧率、编码和鼠标证据

会话 652 只复核存档。来宾 CAPTURE 和 ENCODE_DISPATCH 是不同的进程计数器，主控的 DECODE_RGBA 计数在检查待显示缓冲区之前，UPDATE 在取到图像后才计数。相同序号未必指向同一帧。之前用两个独立计数器相减得出的 235.5 ms 中位数和 558 ms P95 不能定位瓶颈，撤回这一归因。

北京时间 18:40:40.278，另一次中转主控 47192 在两轮等待超时后收到 UI_PEER。其后 379 ms 首次收包，482 ms 首次解码，557 ms 绘制首帧，2558 × 1360，至少 3 帧。操作者查看了旧的在线记录与常规控制台，漏读了独立的 trace-ui-47192.tsv，误判未接受，随后停止该进程。动态取证因此中断。未获得该次截图、游戏帧率或鼠标时序。该次失败不能归因于来宾离线或用户没有授权。

19:00 的一次 `WAIT_ACCEPT` 在 180 秒后超时，随后重连又收到 `RESET_10054`，未进入视频阶段。此记录已被 46648 和 37416 的有效测量覆盖，不作为当前帧率或服务状态依据。

### 改前实测，Win11 → VMware Win10，VMnet8 NAT 加密中转

同为 2558 × 1360，10 秒内每 14 ms 提交一个移动竖条，共 715 次。首包、首次 RGBA 解码和首次绘制均从该主控的 `UI_PEER` 起算。实绘率用绘制计数差除以记录时长。旧报告中的 11.6 是 86.345 ms 中位帧间隔的倒数，不能用作窗口平均值。

| 主控进程 | 首包 / 解码 / 首帧 ms | 普通档 | 60 档 | 60 档目标回读 | 60 档主控接收事件至绘制 P50 / P95 |
| --- | --- | --- | --- | --- | --- |
| 46648 | 356 / 468 / 564 | 105 帧，10.498 FPS | 109 帧 / 10.002371 秒，10.897 FPS | 请求后 30，查询 43 | 14.446 / 17.915 ms |
| 37416 | 359 / 491 / 590 | 108 帧，10.797 FPS | 108 帧 / 10.000031 秒，10.800 FPS | 请求后 30，查询 36 | 14.376 / 18.493 ms |

两次均收到 `profile=60,fps=60`，结束恢复为 `profile=0,fps=30`。目标、请求值和实绘分开记录。37416 的 92.008 和 182.302 ms 两个变色样本不计为鼠标延迟。只留脱敏事件，未分发含一次性口令的 37416 画面。

- **编码与采集**。两次实际格式均为 AV1 4:2:0。本项目 [AV1 路径](libs/scrap/src/common/aom.rs) 用 libaom 软件编码，实时模式，该分辨率的 CPUUSED 为 10，CBR，零预读。未录像时不设周期性关键帧。前一版把 Win11 主控 `--no-server` 的配置读取失败写成 Win10 硬件证据，已撤回。旧会话未记录来宾实际线程、瞬时码率、DXGI/GDI 或网络单向时延。主控接收事件不等于收到网络包。
- **画面来源**。[来宾白板](src/whiteboard/client/annotations.rs) 原先每轮等待 80 ms，这个竖条最多约 12.5 次更新/秒。46648 和 37416 直接使用 `sessionSendPointer`，没有走 Flutter 的 160 ms 拖动定时器。仅凭该负载无法断言 AV1 只能编码 12 帧。改为 16,667 µs 固定节拍，跳过错过的时隙，沿用已有的最新快照通道。Windows 清屏对像素缓冲直接置零。真实白板拖动按快照点数在 16,667 至 160,000 µs 间控制发送，4096 点保持原频率。
- **升帧和编码选择**。调高已跑满的帧率上限后，原算法不再快速探测。定向复现中两次 10 ms 好回执后只到 43。修复后在未锁帧、旧目标已到顶且明确升档时，重新使用原来的两次干净回执探测，保留拥塞限制。同一用例目标到 60。Windows Flutter 在流畅、高性能及临时高帧预设生效时，仅对自动编码、4:2:0 的共同能力优选 H.264、H.265，其次 VP8，保留手动选择与 4:4:4。退出恢复原偏好，不写入永久编码选择。现有 [硬件与 DXGI 开关](libs/scrap/src/common/codec.rs) 默认启用，继续尊重禁用和 GDI 回退。VP8、VP9 已是实时模式，CPUUSED 分别为 12、7。未强开不可用的硬件，未把配置当实际执行。
- **Win11 协商专项**。实际枚举 H.264 与 H.265 编解码能力，以模拟回执驱动客户端与编码器，中间序列化选项消息。普通档自动 H.265 → 60 档 H.264 → 普通档自动 H.265 → 流畅档 H.264 → 均衡档自动 H.265。见 `hardware-negotiation.txt`。未连接来宾。
- **Win11 专项**。相同 715 条输入，真实白板调度和内存绘制接收器，10 秒内完成 104 → 592 次，透明清屏中位 9.208 → 1.142 ms。无跨进程窗口、网络、采集或解码。Win11 RTX 3060 Laptop 合成运动图案，质量系数 1，去掉 10 帧预热后各输出 200 帧。转色加编码 P50 依次为 H.264 NVENC 7.200 ms、H.265 NVENC 8.085 ms、AV1 19.6795 ms、VP8 13.481 ms、VP9 15.1155 ms。编码器目标分别 4377、3604、2831、2831、2831 kbps。竖条场景 AV1 为 8.483 ms、VP8 为 13.0085 ms。不能推断所有场景 VP8 更快，也不能当作 Win10 硬件能力。

### 虚拟机最差情况记录，线程预算调整前

Win10 共享目录中原 `MuMuDesk.exe` 留下四次仅有两条 INIT 的启动日志，没有形成测量记录。普通客户端会查找同名主窗口，缺少执行分支日志，不能确定该机制就是当时无窗口的原因。已将自己部署的旧测试入口移出共享目录，未关闭来宾原客户端。新入口为 `\\vmware-host\Shared Folders\MuMuFrameLab\MuMuFPS.exe`，SHA-256 `27ad151588d19a7f209594355f33dc1e69d1aa90d55f0aed056b27a62cb4bee3`。使用项目原生 Capturer 和 Encoder，启动窗口先于共享日志，按客户端方式采样 CPU。只运行本地测量，不安装、不建连接、不保存画面。Win11 独立窗口站仅验证打开、可见、正常关闭。

北京时间 21:33:31 来宾打开新程序。日志显示进程内计时 306 ms OPEN、309 ms VISIBLE、4220 ms CAPTURE_OPEN、4318 ms GPU_PROBE、66136 ms SAVED，结果以 `end 1` 结束。来宾用户只打开一次新入口。`SAVED 2291` 中的 2291 是源窗口绘制计数。应用只写计时数据，6 张窗口截图另由 VMware 控制台只读留存。

- **采集与能力**。8 个逻辑处理器，虚拟机配置 6144 MiB。DirectX 和硬编选项均开启，项目原生 Capturer 走 DXGI，六段结束时均无 GDI。硬件编码内存输入与显存输入各枚举到 0 个，H.264、H.265 不可用。该来宾不能用 Win11 宿主的 NVENC 结果代替。
- **实际编码**。libaom AV1 和 libvpx VP8、VP9 均为 4:2:0 实时软编。CPUUSED 依次为 10、12、7。三次初始化均有 CPU 采样，原生配置均记录 `QA_THREADS 1 8`。未记录当时的可用内存和 CPU 百分比，无法断言线程数受哪一项限制。质量系数 1，目标均为 2831 kbps。每个编码器从竖条开始，首段 1 个关键帧，九行图案沿用编码器，第二段 0 个。没有录像。
- **口径**。每段约 10 秒，输出率按有载荷的编码调用数除以实测时间。首段从场景开始到首次本地输出，含首帧采集、转换和编码，未包含网络、主控解码及绘制。阶段 P50 去掉每段第一次有效输出。竖条直接由测试窗口绘制，没有经过远控白板和中转，不能与 10.897 FPS 作提速比。

| 软编 | 竖条 / 九行输出率（次/秒） | 竖条 / 九行载荷 kbps | 首段首次输出 ms | 九行采集 / 转色 / 编码 P50 ms | 九行有效输出 / 无帧返回 |
| --- | --- | --- | ---: | --- | --- |
| AV1 | 26.360 / 16.175 | 77.43 / 197.55 | 218.90 | 11.632 / 1.549 / 23.773 | 162 / 129 |
| VP8 | 23.186 / 18.091 | 303.91 / 2540.93 | 73.35 | 12.380 / 1.419 / 14.977 | 181 / 138 |
| VP9 | 24.680 / 16.183 | 94.02 / 1822.28 | 1346.50 | 13.516 / 1.625 / 23.805 | 162 / 119 |

**仅记录本来宾的限制**。九行图案源窗口在各段只重绘 386、390、398 次。AV1、VP8、VP9 各自 10 个完整的一秒窗口内有效输出分别为 13–18、16–20、14–18 次，无一秒达到 30。相邻有效输出间隔 P95 分别为 80.179、75.630、81.942 ms。AV1 编码占整段时间的 40.59%。VP8 编码较快，载荷明显更大，竖条输出率低于 AV1。VP8 九行段用整段时长除以 181，平均每次输出 55.275 ms，其中采集 14.005、转色 1.665、编码 15.420、其余 24.184 ms。180 个帧间隔中 127 个额外耗时超过 16 ms，60 Hz 主动限帧请求上限合计 0。其余时间包含无帧返回、退避、调度和循环开销，现有日志无法逐一分离。虚拟机结果不作为 30 或 60 FPS 验收依据，停止按来宾帧率调参。正式性能结论仅由两台正常真机验证。

### Windows 软件编码线程预算与本机回归

原算法同时受空闲 CPU 和可用内存限制，每 2 GiB 可用内存才给 1 个工作线程，最终向下取常用档位。新策略只对 Windows 下像素量在 1920 × 1080 到 2560 × 1440 之间的 4:2:0 软编，将前四个线程的内存预算改为每 1 GiB 一个。保留 CPU 上限、采样缺失时的单线程、低于 2 GiB 时的单线程和超过四线程时的原预算。编码器初始化时选择，不动态调整。

Win11 同尺寸合成图案，仅比较软件编码，去每段前 10 帧后各 120 次均有载荷。1 / 2 / 4 线程对照中，AV1 编码 P50 为 18.2005 / 11.614 / 7.2375 ms，VP8 为 11.868 / 7.419 / 5.119 ms，VP9 为 14.5225 / 8.604 / 5.3675 ms。另用未覆盖线程数的三次独立进程，实测可用内存 2631–2714 MiB，旧预算参考均为 1，实际软编配置均为 2。AV1、VP8、VP9 九行编码 P50 为 11.7895、8.024、8.439 ms。另经实际软件解码回读 780 帧合成输入，全部为 2558 × 1360、I420。九行场景按 RGB 每通道差不超过 32 观察，VP8、VP9 各 11700 个中心点均在阈值内，AV1 有 1 个中心点超出（序号 227）。此阈值只用于色样对照。没有以此判断两台真机的实际画质。

Win11 D3D11 独立纹理读取对照，800 次回读、2415 个像素、8 次尺寸切换。预热后每组 380 次，逐帧新建和复用暂存纹理的回读就绪 P50 分别为 1.0953 与 1.0780 ms。此处未改变 DXGI 采集或 GDI 回退。

本地证据目录 `C:/Users/Administrator/Downloads/MuMuDesk-Windows-acceptance-20261219/fps-cadence/` 下有 `README.md`、`SHA256SUMS.txt` 和离线复算脚本 `verify.py`，含改前事件、定向日志、白板与编码器逐帧数据。46648 三张基线截图的摘要见 `baseline-screenshot-sha256.json`。 来宾本地原始记录 `win10-guest.tsv` 的 SHA-256 为 `59e1963d9ad2b4d1d59bcd7c0e47f9222328dc8262e7bed389acf0a320f5a7af`。`index.html` 可离线切换两种场景。`win10-stage-times.json` 列出各阶段时间，`win10-cadence.json` 按整秒统计，`win10-captures.json` 列出截图时间和哈希，`win11-thread-events.tsv` 保存自动选线程的观测值。

## 输入屏蔽与权限回收

- **旧版复现**。撤销屏蔽许可仅改布尔值，撤销键鼠和转只读时的释放流程未处理屏蔽，输入线程空闲超时及退出前仍调用开启。以实际代码分支配记录桩，三项原先均为 `[true,true,true]`。只读后仍可申请开启。工具栏单击便翻转状态，未获结果就显示可解除。两项菜单断言在旧行为下分别复现。
- **改动及限制**。Windows 沐木被控端把释放操作排入原输入线程，处理撤销键鼠、取消屏蔽许可、转只读和结束。空闲与断开不再主动重新屏蔽。新屏蔽必须有键鼠及屏蔽权限，且非只读。沿用原协议的开启、解除成功和失败回执。新主控对声明 `mumudesk_block_input_receipt` 的被控端等待成功回执，只读时只保留必要的解除操作。未声明能力的旧端仍走原菜单逻辑。
- **证据边界**。`core-windows/revocation-before.txt` 与 `revocation-after.txt` 显示三项改为 `[true,false]`，未屏蔽时零调用。仅测试生产代码分支和模拟系统返回，未调用真实 BlockInput，不能证明物理键鼠恢复。Windows 要求原线程执行解除，具体见[微软 BlockInput 文档](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-blockinput)。系统自行解除后的实时状态同步也未验证。

## 历史构建与交付记录

- **本轮本机统一组件检查**。Win11、Rust 1.75、`flutter,hwcodec,vram`。两批原生用例 64 + 41，按用例名去重后共 105 项成功，0 失败。Flutter 最新 140 项成功，1 项 Web 专用用例跳过。总数含隔离目录内屏幕墙和轮询各 1 项。另有 2 项临时界面测试，单列不累加。11 份 Dart 文件分析无错误和警告，42 条弃用提示和 1 条多余导入提示。Rust 测试目标 19 条编译警告，依赖另计。最新副本的 5 份相关 Rust 与 11 份 Dart 文件和工作区逐字节一致。临时取证代码未入库。
- **本轮校验**。`core-chat/SHA256SUMS.txt` 的 SHA-256 为 `d40e3000f02293858975ca863a910f3646eb7a9ae250e5f0570c20d7afa9f673`。`f3aa88a81` 对应的 `core-followup/SHA256SUMS.txt` 的 SHA-256 为 `dc8636a89f66fb7e9da9c95a3fd27392847bc3c33e22fc0196da798c21b61159`。旧批次的 Flutter 数量不累加。
- **上一批本机组件**。`96313ab1b` 的 Rust 49 项与 Flutter 138 项均包含在本批范围内，数量不累加。旧 `core-windows/SHA256SUMS.txt` 的 SHA-256 为 `910b4439a3b5c321d33ecf5eef3cbf15297ec41cfb8bba21d291f265ba9cfe18`。
- 前次本机隔离副本，Rust 1.75，Windows Flutter、hwcodec、vram。`6f3a88361` 帧率相关定向 Rust 15 项均成功，Flutter 白板 2 项均成功，相关 Dart 分析无问题。临时测量程序和专项计时代码未进入产品。旧会话 652 的位图修复对应 `4996ab353`。未跑 Actions 功能验收，未正式打包。
- `96313ab1b` 线程调整在本机隔离副本编译并运行三种自动编码和线程对照。另以固定资源输入核对内存阈值、CPU 忙与缺失采样，以及 330 组未改路径的预算对照。未跑全量构建。
- 鼠标反馈功能补丁仍封存，未恢复。历史 [Windows #27](https://github.com/mumu922/mumudesk-client/actions/runs/50278979618) 仅代表旧包，不能替代本次验收。
- 原生桌面测试使用 Win11 独立窗口站，来宾已做快照 `MuMuDesk-before-20261218-01a284f5`。不抢宿主前台，不关闭 JI，不修改宿主原有远控配置。不接入生产，不发真实邮件。自动审批曾拒绝包含静默安装、固定密码和完整 ID 回传的组合脚本，未执行。使用蓝色普通“接受”，未提权、未放行防火墙弹窗。
- 暂停新功能。录像跳过，HDR 仅预览。4 GiB 边界、极端断线和剪贴板格式对照后置。只有完整统一验收满足要求后才制作正式安装版和便携版。

**清理未通过（隔离测试环境）**。提交 `6c7e37b6d` 的停用记录仅适用于会话 652 及之前的环境。该批来宾测试目录已清除，宿主测试进程和监听当时均为 0。自动审批以 “blocked by policy” 拒绝整目录清理与随后限定到本次生成文件的清理。首批约 25.8 GiB 宿主临时目录仍含测试密钥、账号库、构建缓存与诊断包，不得分发或复用。保留启动前快照。后续中转验证另用了独立身份和隔离目录，不能沿用首批清理结论。

历史 A8 结束时监听为 0。后续 37xxx 隔离服务按两小时期限退出，北京时间 21:44:29 复核 37115、37116、37117、37217、37443、37445、37446 的 TCP 监听、37116 的 UDP 端点和本批四个服务进程均为 0。Win10 本地测量不依赖这些服务。自动审批再次以 “blocked by policy” 拒绝删除本轮临时数据库、两份测试账号资料及测试邀请码，文件仍位于独立临时目录 `normal-exit/forms-*`。不上传测试库、密钥或含设备信息的截图。Win10 来宾测试进程、临时目录和鼠标键状态尚未确认恢复。

自动审批以 `blocked by policy` 拒绝含自动配对的综合启动器与新 38xxx 测试服务，未执行。此前一个旧诊断脚本把临时连接口令写入文件并作为进程参数传递，已覆写停用。不能保证历史副本已消失，禁止复用或分发。此处不含口令，未提交登录资料。

本次改动范围为 `flutter/lib/models/chat_model.dart` 的当前目标核对、回车和重置，`flutter/lib/common/widgets/chat_page.dart` 的只读条件，`flutter/lib/desktop/mumudesk/mumudesk_home_page.dart` 的安装版验证显示和 `flutter/test/shortcut_model_test.dart` 的同一会话回归。未改聊天协议和账号数据。文档同步总表、双端步骤及 Lux 注册联调要求。

`f3aa88a81` 的产品回归面如下。

- `src/ui_interface.rs` 保留本机注册未确认状态，`src/mumudesk/host.rs` 报告部署要求。`flutter/lib/models/server_model.dart` 与 `flutter/lib/models/mumudesk_host.dart` 将轮询和被控进程状态合并。对应 `flutter/lib/desktop/mumudesk/` 下的 `mumudesk_home_page.dart`、`mumudesk_account.dart` 和 `mumudesk_settings.dart` 显示同一原因，避免误放行更改 ID。
- `src/client/io_loop.rs` 与 `src/server/connection.rs` 的语音请求、应答、发送队列、撤权与退出路径需要共同关闭通话。`flutter/lib/desktop/widgets/remote_toolbar.dart` 和 `flutter/lib/models/shortcut_model.dart` 限制禁音后的语音入口，保留文字聊天。`src/mumudesk/update.rs` 只收紧更新安装前的空闲判断。
- `flutter/test/mumudesk_host_test.dart`、`flutter/test/shortcut_model_test.dart` 和客户端模块内 Rust 回归覆盖状态、快捷键及语音撤权。两份 Markdown 只记结论和步骤。

`96313ab1b` 产品回归面为 `libs/scrap/src/common/codec.rs` 的 Windows 高清软件编码线程预算、`libs/scrap/src/common/aom.rs` 的 AV1 编码初始化、`libs/scrap/src/common/vpxcodec.rs` 的 VP8、VP9 编码初始化。适用于这些编码器的所有匹配输入，含普通档。硬件编码、解码、4:4:4、其他分辨率范围和其他平台保持旧预算。

`src/server/connection.rs` 涉及 Windows 沐木桌面会话的屏蔽申请、原输入线程、撤权、关闭和能力回执。`flutter/lib/common/widgets/toolbar.dart` 涉及对应工具栏与快捷键入口。`flutter/test/shortcut_model_test.dart` 仅增加菜单回归覆盖。`HANDOVER.md` 和 `WINDOWS_ACCEPTANCE.md` 仅更新结论和操作步骤。

`6f3a88361` 的产品回归面为 Windows 游戏档解码偏好和恢复（`src/client.rs`、`src/client/game_mode.rs`、`src/client/io_loop.rs`）、被控端上限调高后的探测（`src/server/video_qos.rs`）、白板接收节拍和清屏（`src/whiteboard/client/annotations.rs`、`src/whiteboard/windows.rs`）、白板拖动发送间隔（`flutter/lib/desktop/mumudesk/mumudesk_whiteboard.dart`、`flutter/lib/models/mumudesk_drawing.dart`）。授权、剪贴板、文件、输入协议、生产地址、录像和 HDR 路径均未改。

## 会话 652 的证据

同一台 Win11 上的主控进程 49716 和来宾 Win10 的 CM 连接 652。加密直连，26 次核对均为主控端口 57046 → 来宾端口 50558，主控只有一次 TRANSPORT 和 UI_PEER。两端分别使用独立测试目录，主控通过软件渲染显示真实来宾桌面。压缩包 SHA-256 为 `15435b41d2dbb95515fe7cd89a875dce2440aad5895126803ab132d7b314bef0`，原生库为 `112d6c21888db4b5dce6171453216cbd0a86a71d0182ff265a65a3a14f14ab25`，Flutter app.so 为 `6330aa70f47c3f883f8027ce56f6c75c38fdc9863a4662efb3f20b7f5ae55b62`。

| 阶段 | 北京时间 | 日志与可复核结果 |
| --- | --- | --- |
| 连接和权限 | 04:58:01 | 来宾 CM_LOGIN / CM_ENTRY / CM_DRAW，授权前键盘、剪贴板和文件选项均为 true。 |
| 普通接受 | 04:58:19.106–19.262 | 来宾使用 Windows 鼠标键点击普通“接受”。CM_TAP、CM_GUARD true、CM_HANDLE、CM_BRIDGE、CM_ENQUEUED、AUTHORIZE_RECEIVED、SESSION_AUTHORIZED 顺序可核。 |
| 画面链路 | 04:58:19.343–20.218 | 来宾 DESKTOP_INFO 1、LOGIN_REPLY、SUBSCRIBE_SCREEN、SCREEN_SIZE 2558 × 1360。主控 UI_PEER 19.587、VIDEO_PACKET 1 于 20.001、DECODE_RGBA 1 于 20.141、UPDATE 1 于 20.213、PAINT 1 于 20.218。计算耗时只用主控时钟。 |
| 剪贴板 | 04:59:00–04:59:35 | 操作程序只读写各自 Windows 剪贴板，真实会话负责传输。文本两侧的源端序号分别为 137 和 114，接收端为 105 和 149。图片源端为 158 和 135，接收端为 126 和 170。每项观察前后序号相同。 |
| 键鼠 | 05:00:11–05:00:13 | 主控针对来宾测试框调用 inputModel.moveMouse、tap、inputKey，保留实际权限检查和会话传输。来宾本地窗口记录 LEFT_CLICK_1 和 MOUSE_1_KEYBOARD_6_EXACT，主控回显相同。 |
| 文件 | 05:00:54–05:01:36 | 两端分别执行系统设置文件列表和读取虚拟文件流，由本次桌面的 Cliprdr 通道传输。Win11 发出与 Win10 落盘 SHA-256 均为 `8219d640290bb770ca263a9c19ccc006c3b02ccb4b2a2194d8e62256e995a91b`，反向为 `f024bf90d21e38a8796a3ee80665a9ad2940a26f164a479d25eb73bd6f65c723`。未新建独立文件会话。 |
| 持续绘制和结束 | 05:06:59.552–05:07:00.525 | 主控记录 PAINT 2190，随后主动结束测试进程，来宾 DISCONNECT 652 true。主控计数按每 30 帧记录，值为下限。来宾采集和编码计数为进程累计值，不能将最后的 3720 计为本会话帧数。 |

本机下载目录 `MuMuDesk-Windows-acceptance-20261219/session-652/` 保留两端阶段日志、连接核对、剪贴板、文件、键鼠和主控绘制截图。第 30 帧与 80 帧显示不同的来宾时钟，第 992 帧显示输入，第 1700 帧显示来宾文件名。Win10 的防火墙提示也在原图内。上述文件仅保留在本地，不写入源码或 Lux 包。

同目录上一级的 `session-652.html` 可离线查看原图与采样曲线。归档的主控 322 条和来宾 166 条事件与原始时间窗逐条匹配，四张截图与主控原件逐字节相同。重新计算宿主发送与接收文件的哈希，均与两端日志一致。

主控从 UI_PEER 到第一个视频包、解码图像、界面更新和绘制的累计耗时分别为 414、554、626、631 ms。来宾从 CM_TAP 到 SESSION_AUTHORIZED 为 156 ms。两端时间分别计算。主控第 1 至 2190 帧间新增 2189 帧，用时 519.334 秒。`cadence.tsv` 从第 30 帧开始保留 72 组每 30 帧的耗时，中位数 4.317 秒，最长一组为第 1650 至 1680 帧的 25.464 秒。日志没有逐帧时间戳，无法据此判断单帧最长停顿或网络延迟。

## 历史中转 50188（已由 49304 覆盖）

北京时间 05:39:15.159，独立主控进程 50188 记录 UI_PEER。05:39:16.000 记录 PAINT 1，05:39:46.068 记录 PAINT 180，画面为 2558 × 1360。日志只有一次 TRANSPORT true false，同一轮 HISTORY_STARTED 后没有 HISTORY_CLOSED。恢复时原进程和原监听均已停止，来宾仍向隔离地址发送心跳。本地证据目录的 `interrupted-50188/` 保留主控日志和汇总。50188 是进程号，来宾 CM 编号未取到。未保存本轮截图，不能据此确认中转桌面验收或判定正常关闭功能存在缺陷。

50188 的失败发生在早期。另一轮临时客户端公钥不匹配导致 Key mismatch，随后来宾尚未重新注册时返回离线。匹配本轮公钥并恢复来宾心跳后，49304 已实际出帧。

## Win11 账号页面组件与隔离服务

本机证据目录 `win11-account-ui/` 保存 82 条脱敏事件和数据库核对摘要。Flutter 测试进程加载实际账号页、生产主题、隔离原生库和隔离 HTTPS 后端。验证码只进本地测试邮箱。库中有 2 个普通账号、0 个管理员、2 次邀请码使用和 2 条已核销的客户端验证码。设备卡片包含本机 Win10 来宾和 1 个未注册的测试设备。只核对本机页面和云端数据，未写入宿主 Windows 凭据库。

北京时间 12:42:03.969，A8 能同时看到「在线」与「离线」。12:42:04.944，隔离服务关闭。12:42:17.323，原生查询回调将两台设备都标为未知。12:42:17.410，界面两张卡片均显示「未知」。以上是组件测试的事件时间，不能作为用户端刷新延迟指标。

早期 A1 测试容器未加载主题扩展，A2 错用旧标签接口，A5 在测试退出时阻塞，A7 在清理临时库时超时。这些轮次不计为成功。A3、A4、B1、B2、A6 和 A8 分别记录了实际分组入口、跨进程回读、账号隔离及状态变化。A8 已确认测试进程退出，遗留文件另见清理记录。

## 历史复现与修复依据（不作为当前状态）

最初 `prompt=error`、`frames=0` 的命令行简报仅有主控记录，原件见本地证据目录 `initial-zero-frame.txt`。下方 1667 和 1668 为另外两次带完整日志的复现。两轮均命中被控端 `src/server/connection.rs` 的 `LOGIN_GRACE` 等待上限，未进入屏幕采集。没有将复现日志归到最早那次请求。

**历史失败复现，已由下方会话 1669 覆盖**。2026-12-19 04:00:34 至 04:03:34（北京时间），两端都运行实际 Flutter 窗口，诊断版包 SHA-256 为 `563618b728bbd6b0ed53f2e0969077253f02d0309f3a0740f0ab8bf65db4c056`。主控位于独立非交互窗口站，普通请求确认，使用软件渲染。临时构建增加阶段日志，未修改认证、权限、登录时限与点击保护。

| 时刻或阶段 | 同轮证据 |
| --- | --- |
| 请求发至 CM | 来宾 CM_LOGIN 1667 false true true true。尚未授权，键盘、剪贴板、文件选项均允许。 |
| 主控等待 | 主控 TRANSPORT true true，PROMPT WAIT_ACCEPT。 |
| 弹窗 | 来宾 CM_ENTRY 1667 后 20 ms 出现 CM_DRAW。观察到蓝色普通“接受”、取消和绿色提权按钮。 |
| 交互与授权 | 连接 1667 没有 CM_TAP、CM_HANDLE、CM_BRIDGE、CM_ENQUEUED 或 AUTHORIZE_RECEIVED，未进入 SESSION_AUTHORIZED。 |
| 关闭 | 来宾 LOGIN_DEADLINE 1667 false 180017，DISCONNECT 1667 false TIMEOUT。主控收到 PROMPT ERROR true RESET true。服务端 180 秒未授权时限解释了此轮 error，不能据此认定采集或解码故障。 |
| 采集和渲染 | 此轮未出现 PEER_INFO、SUBSCRIBE_SCREEN、CAPTURE、ENCODE_DISPATCH、VIDEO_PACKET、DECODE_RGBA 或 PAINT。按钮截图只证明弹窗出现。 |

连接 1668 同样在 180012 ms 触发未授权时限，客户端显示 10054。两次均未发生点击，旧日志中的纹理插件错误与这两次关闭无因果证据。

**会话 1669 的真实授权和绘制**。北京时间 04:09:07，使用来宾 Windows 鼠标键点击蓝色普通“接受”。CM_TAP → CM_GUARD true → CM_HANDLE → CM_BRIDGE true → CM_ENQUEUED true → AUTHORIZE_RECEIVED → SESSION_AUTHORIZED → DESKTOP_INFO 1 → LOGIN_REPLY → SUBSCRIBE_SCREEN → CAPTURE 1 → ENCODE_DISPATCH 1。未点提权。主控进程 44488 按本机时间记录 UI_PEER 04:09:07.535、VIDEO_PACKET 1 于 07.966、DECODE_RGBA 1 于 08.084、PAINT 1 于 08.152。第一帧至第 2910 帧跨度 14 分 17.523 秒，计数按每 30 帧抽记，仅为已观察下限。来宾显示动态时钟，主控从实际绘制图像导出 remote-1.png（第 59 帧，SHA-256 `8252e16dda2209f48fe0e9bc497166d1dc81a55d611527e9b7998106e2456a5d`）及 remote-2.png（第 116 帧，`9dbc41b1e2ef3402e2710f5f7ae64cbe274223f52f4ae42ad6d1b80095fd4907`）。两图均为 2558 × 1360，时钟数值不同。

**会话 1669 原图错位，已由 650 修复版覆盖**。同一连接内 WinForms 复制 31 × 23 位图，源端 713 个像素正确。CF_DIBV5 头长 124 字节，后面重复 12 字节 RGB 掩码，实际像素起点为 136。原读取路径从 124 开始，来宾有 710 个点与向后错三像素的样本吻合。修复只识别匹配尺寸、掩码、压缩方式与布局的 Windows 32 位位图。单元回归不能替代新版真实会话。

**会话 650 的部分复测，已由 652 整组重测覆盖**。两端使用同一隔离包（SHA-256 15435b41d2dbb95515fe7cd89a875dce2440aad5895126803ab132d7b314bef0），普通点击和 CM_GUARD true 均已记录。进程 2992 的连接 62786 → 50487，主控收到 peer_info 后 674 ms 首次绘制，至少 1380 帧、跨度 173993 ms。主控截图取自第 94 和 119 帧。两端独立校验器只读写预先指定的本地测试数据，不通过校验器互传。实际桌面连接负责传输。4 次复制在同一连接确认，文件操作后会话断开。文件描述符读取返回 0x800401D3，来宾在控制消息中断时 TIMEOUT，主控在收发测试进程退出后收到 10053。自动重连 651 与原连接端口不同。652 将系统文件复制和粘贴分为单独操作，并初始化 OLE，两向均成功。没有独立证据区分两项测试程序改动各自的影响，不声称同时读写阻塞已修复。

## 自定义 ID 单独交 Lux

**历史 OSS 对照未通过，当前 Lux 隔离客户端联调已真实通过。** 历史 RustDesk Server OSS 1.1.16 在 TCP 36116 固定返回 RegisterPkResponse.result=6（NOT_SUPPORT），这条结果只用于说明为什么需要 Lux 服务端补丁。它已被本轮用户提供的 Lux 补丁和本机 loopback 客户端联调覆盖，不再作为当前客户端结论。

本轮联调使用 Lux 隔离版 hbbs，服务端只绑定 127.0.0.1:38116，测试客户端嵌入同轮公钥。真实客户端先完成正常心跳注册，再在 300 秒内改名。格式错误由客户端本地拦截，占用名回包 3，连续改名回包 0，改回退役 ID 回包 3。服务端数据库、主页回读、重启加载墓碑、旧 ID UDP 心跳 ignored 和 TCP 5a00 均有记录。该项范围是 Win11 客户端对隔离 Lux 服务，不含 Win10 客户端和生产。

Lux 仍需负责生产部署、所有权校验的服务端版本和真实异网联调。客户端已有 check_id、change_id_shared_、设备 ID 回读和保存路径，未自行改服务端逻辑。
## 专项证据索引

下表只供定位和回归，不能改变上方真实桌面的结论。独立验证程序不属于正式客户端的交互流程。

| 范围 | 观测 |
| --- | --- |
| 本机网络专项 | 默认握手 direct=true，强制中转 direct=false。停止 36217 后新连接使用 36117。将直连目标替换为未监听测试端口，1015 ms 超时，518 与 740 µs 的两项建连采样中选中 36217，1180 ms 内完成加密挑战。未测真实跨网成功率、活动会话迁移。 |
| 剪贴板专项 | 两个独立窗口站交换合成中文与 19 × 13 图片，逐像素一致。四次接收各观察 1.5 秒、6 次检查，回传计数为 0。未覆盖完整授权窗口、CM 跨进程权限。 |
| 文件与共享中转专项 | 独立 TransferJob 双向各 3 个合成文件，2157184 字节、21 块，逐文件哈希一致，无暂存残留。拼接 SHA-256 分别为 `2ea92ddbc2f12d0e1e8f66a51a512df9f3a58517d008ff301793d69f9dcf18cc` 和 `ccdf1749f3976e4591022cd33aff354ea7dddfb0d71b15c5fd1169855a8c1d29`。独立计量分别为 131072 和 4196427 字节，重复上报不增加。 |
| 合成媒体专项 | VP9 640 × 384 两种采样各 20 帧、每组 960 个亮度点匹配。中文消息与两端各 8 帧 Opus 合成音。消息往返 748 与 813 µs，未注入系统输入。不能当作桌面首帧、鼠标实测或真实通话。 |
| 账号数据专项 | 本地隔离 HTTPS、临时库、邮件替身。两个普通测试账号，独立 Dart 程序读写中文备注、分组与加密密码，旧版本返回 409。未使用用户账号。 |
| 本机更新专项 | 临时签名 #26 → #27，完整包 26793984 字节，差量 18394109 字节，再次检查为 0。没有执行安装。 |
| 本机组件回归 | `725fc1470` 对应 Rust 聚焦 57 项，另测 3 项（2 项重复），Flutter 90 项，后端 17 项，Chrome 40 项。其后含暂停中改动的 Flutter 91 项仅为本机组件记录。构建与测试均不代表桌面验收。 |

## 历史构建注解（#22，限构建专项）

[Windows #22](https://github.com/mumu922/mumudesk-client/actions/runs/50113390874) 的 9 条注解含 8 条警告和 1 条失败。独立安装检查发现已有身份文件，于安装前中止，创建者未查明。后续将检查移到独立机器。[#23](https://github.com/mumu922/mumudesk-client/actions/runs/50129233260) 未发布，警告为 0，整轮因路径比较失败。脚本 `b9d8f5e49` 规范化路径后，[同一原包的历史复测](https://github.com/mumu922/mumudesk-client/actions/runs/50143930439) 成功。以上只解释旧构建记录，本轮未运行这些工作流。

三条 Node 20 注解分别来自桥接 checkout、窗口辅助程序 setup-msbuild、Windows checkout 与 LLVM 安装。前两种动作已分别固定 Node 24 的 v7.0.1 和 v3。LLVM 安装动作正式版仍用 Node 20，改为 PowerShell 下载官方 LLVM 15.0.6，按 WinGet 清单核验 SHA-256 后解压。

一条 libyuv 注解。#22 日志显示选择 clang-cl 和 x86_64-pc-windows-msvc。[RustDesk 上游配方](https://github.com/rustdesk/rustdesk/blob/master/res/vcpkg/libyuv/portfile.cmake) 对 MSVC 桌面目标强制 clang-cl，末尾却重新读取默认工具链。[微软上游配方](https://github.com/microsoft/vcpkg/blob/master/ports/libyuv/portfile.cmake) 将 MSVC 提示附在 usage。当前改用实际 CMake C++ 编译器记录，未切换成功则报错，保留真实 MSVC 分支的告警。

四条 vcpkg 替换警告由 #22 调用栈及固定版本配方定位。[重跑日志](https://github.com/mumu922/mumudesk-client/actions/runs/50129233260/job/154572475129) 记录了替换前的 Libs，仅在目标存在时替换。缓存恢复 13 个包。libyuv 的 Release 和 Debug 均实际使用 VS 2022 自带的 clang-cl 19.1.5，目标 x86_64-pc-windows-msvc。独立安装的 LLVM 15.0.6 不是这两个配置所选的编译器。MSVC 告警误报，未做帧率或 SIMD 性能实测。

| 文件（相对各自包目录） | #22 配方行 | 意图与未生效原因 |
| --- | --- | --- |
| AOM `lib/pkgconfig/aom.pc` | aom/portfile.cmake 62 | Release 去除 Windows 无需的独立数学库。实际只有 -L 和 -laom，无 -lm。 |
| AOM `debug/lib/pkgconfig/aom.pc` | aom/portfile.cmake 64 | Debug 去除独立数学库，实际只有 -L 和 -laom，无 -lm。 |
| FFmpeg `lib/pkgconfig/libavutil.pc` | ffmpeg/portfile.cmake 540 | Release 去掉重复的 Cygwin -libpath。实际为规范的 Windows 路径 -libpath:C:/vcpkg/installed/x64-windows-static/lib，没有 pkgconfig/../../lib 分量。 |
| FFmpeg `debug/lib/pkgconfig/libavutil.pc` | ffmpeg/portfile.cmake 540 | Debug 去掉重复的调试库路径，实际为 -libpath:C:/vcpkg/installed/x64-windows-static/debug/lib，没有 pkgconfig/../../lib 分量。 |

