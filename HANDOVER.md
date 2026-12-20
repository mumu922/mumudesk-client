# 沐木远控 Windows 交接

更新于 2026-12-20 15:35 UTC。本轮代码提交为 924dd5783ef5db4875c9c134958f9a39bbc00e06，已推送 main。没有发布正式包，没有使用 GitHub Actions 做功能验收，没有连接生产中转转发数据，也没有发送真实邮件。录像跳过，HDR 仅保留预览能力。

## 结论口径

只使用以下三类状态。

- **已真实通过（范围限定）**：有可复核回执、日志或截图，范围写在括号中。
- **未通过**：写出现象、根因和下一步。
- **本机测不了**：写明缺少的真实条件。

本地组件、模拟后端、同机浏览器和 Rust 消息互通不能替代生产账号、Windows 双端、异网或真实授权验收。历史会话 652 不重测，也不把它扩展为本轮结果。

## 已真实通过

| 项目 | 结果与范围 | 证据 |
| --- | --- | --- |
| 生产管理员封禁 | **已真实通过（生产管理员 API 回执范围）**。MuMuca940740f225 只执行过一次 POST /api/admin/devices/{device_ref}/ban 后立即 .../unban。两次 HTTP 200，分别为 status=banned/normal、hbbs_enforced=true。随后 POST /api/devices/status 回读 normal。测试 ID 未绑定在线设备，因此没有声称“被控端注册被拒”。 | 生产账号浏览器回执，生产设备列表只读回读 |
| 生产目录 | **已真实通过（生产公开目录只读验签范围）**。GET /api/relay/nodes?schema=2 返回 schema=2、revision/config_revision=2、Ed25519、key_id=directory-20261220。内置目录公钥 Medg7GZwv7SE+RMMzqq6nXs3h04ck0Jzr1h+RCnWtnI= 验签成功，节点为 QClaw 3 Mbps 与华为上海 2 Mbps。 | Downloads/MuMuDesk-20261220-local/directory-after.log |
| 分组同步 | **已真实通过（本机仓库后端 + 两个独立本地会话专项范围）**。空读 200、revision 顺序、过期写入 409、保留草稿与重试均有回执。不是生产双机验收。 | Downloads/MuMuDesk-20261220-local/groups/、groups-desktop-6/ |
| Web 协议编解码 | **已真实通过（本机 Rust↔JS 消息互通专项范围）**。16/16 字节一致，覆盖登录、显示、剪贴板、视频和文件消息。 | %TEMP%/mumudesk-proto-20261220/interop.log |
| Web 传输组件 | **已真实通过（本机浏览器组件范围）**。当前 npm test --prefix web/remote 为 48/48，覆盖 WebRTC 分片、路由判断、H.264 解码、键鼠/IME、剪贴板、文件、票据与计量门禁。 | 仓库 web/remote/test/ |
| WebRTC 原生互通 | **已真实通过（本机 Chrome 159 ↔ Rust WebRTCStream 同机范围）**。双向 SHA-256、DTLS 指纹绑定、is_relayed=false、RTT 约 1 ms。Rust 原始候选的空 sdpMid 被 Chrome 接受。 | Downloads/MuMuDesk-20261220-local/rtc-native/ |
| Web 文件窗口 | **已真实通过（Chrome 内存模拟范围）**。二次授权、目录、双向分块、覆盖确认、进度、取消、撤权清理。合成文件未落盘，不能算真机文件通过。 | Downloads/MuMuDesk-20261220-local/web-file-panel/ |
| Rust Windows 编译 | **已真实通过（本机 Windows Debug 编译范围）**。Rust 全特性、虚拟显示 DLL、Flutter Windows Debug 均退出 0，MSBuild 0 warning/0 error。输出 EXE/DLL 在 flutter/build/windows/x64/runner/Debug/，不是发布包。 | Downloads/MuMuDesk-20261220-local/windows-live/，2c33d602291097bb5e953af4bb1780ff7b18e521 对应构建日志已在提交前按当前代码执行 |
| 后端回归 | **已真实通过（本地 SQLite/回环 HTTP/邮件替身范围）**。20/20。 | python -B -m unittest discover -s web/backend/tests -v |

## 未通过

| 项目 | 现象、根因、下一步 |
| --- | --- |
| 生产 /remote/ | **未通过**。生产当前 /remote/ 仍返回账号控制台首页，/remote/index.html、remote.css、src/page.js 曾回 404。仓库已提供独立紫猫页面和导出脚本，但 Lux 尚未把静态树挂到生产路由。下一步是 Lux 部署导出目录并回读 MIME、CSP、模块资源。 |
| 生产 Web WSS/首帧 | **未通过**。生产账号 POST /api/web/sessions 曾返回 201，WSS signal 已取得 HTTP 101、open→ready 回执，但没有 Windows 被控端配对、设备签名身份证明、首帧、键鼠或剪贴板证据。根因有两项已定位。①生产票据/ready 尚未提供 hbbs 签发的 signed_id_pk。② Windows src/mumudesk/web_agent.rs 只有传输实现，没有可信邀请入口。下一步必须由 Lux 提供同一 session 的 Windows 邀请和签名身份证明，再取真实浏览器截图。不能跳过身份校验或拿合成票据冒充。 |
| Windows 被控网关代理 | **未通过**。代理模块已有一次性票据、WebRTC/WSS 加密桥、普通授权和策略检查的实现及 3 条 Rust 单元测试，但没有从已登录 Windows 客户端取得可信邀请并调用 accept 的入口。另需确认按需获取独立 relay ticket 和多会话 selected_sid。下一步由 Lux 明确邀请消息契约，客户端接入口后再实测。 |
| 贡献节点与积分 | **未通过（生产接口状态范围）**。GET /api/contributor/me 为 enabled=false,status=stopped，真实 heartbeat 返回 409“贡献节点未启用”。客户端已阻止用历史人数、默认 0 或官方地址伪造 active_count/endpoint。缺真实自有节点、A/B/C 数据面和积分流水。 |
| 邀请码 | **未通过（客户端接口接入 + 本地页面专项范围）**。账户卡读取服务端邀请码、复制、重置和时长进度，未生成假码。缺生产延迟奖励到账、分成流水和真机截图。 |
| 管理员页面完整验收 | **未通过（生产 API 回执范围以外）**。设备列表已兼容 status/hbbs_registered/hbbs_enforced，动作使用 /ban 等正确路径并核对回读。生产前端设备管理页尚未部署，缺在线设备真实 freeze/ban 后被控端拒绝截图。 |
| 目录动态更新与选优 | **未通过（生产真机范围）**。验签、缓存、过期/降版拒绝和 QClaw 兜底已有本机测试。缺管理员加节点后不重启、5 分钟内出现、测速选优、故障切换的两台正常电脑证据。 |
| 双机核心功能 | **本机测不了（真实条件缺失）**。缺两台授权的正常 Windows 电脑和可持续的同一真实授权会话，无法如实判定首帧、鼠标延迟、30/60 FPS、文件落盘、剪贴板不回写、语音、多屏、打印、USB/IP、手柄、端口映射、权限撤销、无人值守、开机自启和断线重连。 |
| 正式包 | **本机测不了（统一验收未完成）**。当前只有 Debug 构建和静态前端导出，未制作安装包/便携包，未签名、未安装、未验证 ViGEmBus 随包安装。用户要求统一真机验收通过后才打包。 |

## 本轮客户端实现

- web/remote/index.html 与 remote.css 改为紫色猫咪风独立页面，默认适应窗口，可切原始尺寸/全屏，工具栏含游戏模式、手柄入口预留、相对鼠标、显示器、文件、隐私屏、重启、Ctrl+Alt+Del、连接信息和 FPS/延迟/码率。
- web/remote/src/page.js 使用 mountRemote()，独立页面和账号控制台的 /remote 路由共用。未登录只跳登录页并保留设备 ID，不把密码放 URL。只有真实视频绘制后才显示“已连接”和首帧 FPS。授权、撤权、关闭和 20 秒首帧超时均有明确状态。
- 文件窗口使用独立第二张 file-transfer 会话，按 Windows 端协议等待第二次普通“接受”，不复用桌面会话的 FileAction。
- peer.js 已修复空密码错误摘要，并在多 Windows 会话时回传当前 selected_sid。设备签名、目标 ID、DTLS 指纹、中继 kx_version 和端到端挑战均严格校验。
- web/tools/export_frontend.py 可导出 35 个静态文件、许可证和 SHA256SUMS。示例命令：python -B web/tools/export_frontend.py C:\\path\\new-output。该导出目录只交 Lux 部署，不包含测试、私密配置或生产令牌。本轮导出回读目录为 C:\\Users\\Administrator\\Downloads\\MuMuDesk-20261220-local\\web-export-final-20261220233944，HTTP 静态资源和登录跳转已检查。

## Dependabot 与构建

- 最近授权扫描回执为 39 条 fixed、open 0，未使用 dismiss/ignore。该回执对应已推送提交，当前工作树尚未重新扫描。
- users 0.11 与 glib 0.18 的尝试、兼容 fork 和上游约束记录在 docs/MuMuDesk-Dependabot-20261220-followup.md。glib 仍保留 GTK3 兼容约束，不能写成已完成 GTK4 迁移。
- Windows Debug 构建仍有 29 条 Rust 既有 warning，未把 warning 当作功能通过，也未以关规则或 ignore 清零。

## 给 Lux 的阻塞清单

1. 将导出静态树部署到生产 /remote/，保留同源 WSS、CSP connect-src 'self' 与 media-src 'self' blob:。
2. 让 POST /api/web/sessions 或配对后的 ready 提供 hbbs 签发的目标 signed_id_pk，并提供 Windows 被控端可验证的第二张邀请票据。设备密码不得发送给网关。
3. 明确 Windows 被控代理的受信邀请入口、来源地址证明、独立 relay ticket 获取和多会话 selected_sid 约定。
4. 准备两台授权正常 Windows 电脑进行真实浏览器首帧、键鼠、剪贴板、文件和断线重连验收。
5. 贡献节点必须提供真实自有 endpoint/public_key 和 production heartbeat 200 回执，再做 A/B/C 流量与积分对账。

## 本轮未做

未连接生产中转转发数据，未改生产服务器，未发真实邮件，未发布 Release，未打正式安装包，未使用 VMware，未复测会话 652，未把本机模拟或组件专项写成双端完成.
