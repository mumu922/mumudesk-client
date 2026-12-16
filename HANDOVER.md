# 沐木远控交接记录

更新于 2026-12-16 16:41 UTC。交接基线为 [main 存档 30cae5e3c](https://github.com/mumu922/mumudesk-client/commit/30cae5e3c325e41798a2fcc82bf9383dfa14a719)，产品版本 1.0.0，RustDesk 核心 1.5.5。本文只记录已完成的检查和待办，未发布新版。

**接手先看两件事。** Windows 凭据和会话参数的定向测试已经通过。完整安装包仍缺含地址簿最新代码的验收记录。下一步先核对已有 CI，再落实自建服务的打洞默认值和网络设置入口。不得把模拟接口、隔离容器或单机测试计作生产双机验收。

## 六项核心验收

| 项目 | 当前结论 | 证据和剩余卡点 |
| --- | --- | --- |
| 固定服务器、公钥及中转 | **隔离中转已通，生产未验** | [Windows 定制初始化](src/mumudesk.rs)固定 ID 服务器、中转服务器、API 地址和公钥，隐藏服务器配置并禁用通过深链改服。隔离网络中用独立测试密钥运行官方 hbbs/hbbr 1.1.16，设备注册成功，强制中转时 21117 有两端连接，画面和键鼠可用。未验证腾讯云 QClaw 的 21115–21119、生产密钥或打洞失败自动回退。 |
| 自定义 ID | **格式校验和中文映射已通，成功改名待验** | [改名调用](src/ui_interface.rs)走 RegisterPk。[定向测试](flutter/test/mumudesk_api_test.dart)覆盖重名、格式错误和设备身份错误。隔离客户端拒绝非法 ID，官方开源测试服务对合法改名返回 `server_not_support`，原 ID 保持不变。Lux 已说明定制端支持改名，尚缺该版本的成功、冲突和重启保留实测。 |
| 账号登录、原生注册、设备上报 | **客户端流程已通，真实邮件和线上账号未验** | [原生表单](flutter/lib/desktop/mumudesk/mumudesk_account.dart)已去掉浏览器注册及账号中心外链。模拟请求验证登录、二次验证、验证码、邀请码错误重试、成功后返回登录及拉取地址簿。Windows 模拟上报覆盖心跳、退出和 401。需核对实际响应格式、邮件投递及控制台在线状态。 |
| 地址簿同步及密码保存 | **本地读写、同步过滤和 Windows 凭据已通，跨机未验** | [客户端过滤](flutter/lib/models/ab_model.dart)和 [web 后端](web/backend/mumudesk/api.py)只同步 ID 和备注。隔离测试覆盖旧字段过滤、提交失败回滚、刷新保留本机哈希。Windows 实际凭据读写通过，普通远控和文件会话在调用原生接口时带入保存值。尚未用打包客户端重启重连或跨机同步。 |
| 真机远控 | **Linux 隔离会话已通，Windows 双机待验** | 两个 Xvfb 桌面通过回环直连验证画面、指针坐标、键入内容、双向文本剪贴板、双向文件逐字节一致。文件测试使用容器内的 Flatpak 会话标记。另用独立容器验证中转画面、键鼠。未在两台 Windows 真机跨网络复测，也未确认中转下的双向文件和剪贴板。 |
| 安装包、便携版、Release | **打包中，尚未通过完整验收** | [旧运行](https://github.com/mumu922/mumudesk-client/actions/runs/49781116724/job/153368667574)把核心 1.5.5 与产品 1.0.0 混比导致失败。已改为分开检查并在冒烟启动前阻断外联。[修复后运行](https://github.com/mumu922/mumudesk-client/actions/runs/49843532871/job/153589161126)已完成原生依赖构建，正在编译客户端，基于 `e42441362`，早于密码保存提交。没有当前存档的 Release、安装冒烟通过记录或成品 SHA-256，本次运行已超过 20 分钟，缓存命中后的耗时待测。 |

## 问题卡与下一步

### P0-01　恢复直连优先的出厂策略

**固定的是服务器和公钥。** 正常连接先走 P2P，直连失败回退到既定中转。保留按设备主动选用中转的能力。下表按全新 Windows 沐木客户端、未设置用户偏好、使用自建服务时的代码判断。

| 选项 | 当前默认值或入口 | 目标 |
| --- | --- | --- |
| TCP 打洞 | 开 | 保持开，允许修改 |
| UDP 打洞、IPv6 P2P | 自建服务下均默认关 | 两项出厂均开，已有明确选择继续生效 |
| 按设备强制中转 | 默认关 | 保持关。验证正常连接打洞失败时才自动回退 |
| WebSocket、代理 | WebSocket 默认关，代理未配置。原生实现仍在，沐木隐藏了网络页 | 恢复入口并可修改。启用任一项时原生逻辑会要求中转 |
| WebRTC、直接 IP 访问 | 自建服务下 WebRTC 默认关，直接 IP 访问默认关 | 保留原生选项，单独核对入口。直接 IP 访问与 TCP 打洞是两个开关 |
| 语言 | 默认简体中文，已有选择入口 | 保留选择，复查自定义中文文案是否随语言切换 |
| 主题 | [定制入口](flutter/lib/main.dart)强制浅色 | 恢复浅色、深色及跟随系统 |
| 远程会话键盘快捷键 | [无配置时关闭](flutter/lib/models/shortcut_model.dart)，已有配置入口 | 保留总开关和原生绑定 |
| 其他原生能力 | 定制设置只有通用、安全、显示、关于。分组面板、自动更新和检查更新受定制项限制 | 对照原生设置逐项核查打印、分组、更新、显示、权限和会话菜单，未完成全量核对 |

**拟议方案，尚未写入 Rust。** [自建服务默认逻辑](src/common.rs)在 UDP、IPv6、WebRTC 的本地值为空时返回关闭。在 [沐木初始化](src/mumudesk.rs) 的 `DEFAULT_LOCAL_SETTINGS` 为 TCP、UDP、IPv6 打洞设置可覆盖的默认值，保留显式关闭。撤销隐藏整个网络页的配置，继续锁定服务器、公钥及深链改服。对照 [原生设置](flutter/lib/desktop/pages/desktop_setting_page.dart) 与 [定制设置](flutter/lib/desktop/mumudesk/mumudesk_settings.dart)恢复缺失入口，不改协议。修改核心前先说明方案。

**验收方法。** 分别使用空配置和已有关闭偏好启动客户端，检查界面与运行值，重启后再检查。用独立测试环境分别记录直连、直连失败回退和强制中转的实际传输方式。检查 [连接决策](src/client.rs) 时注意，所有直连传输都被关闭时原生实现仍以 TCP 打洞兜底。

### P0-02　账号和地址簿的上线边界

- 账号 API 为 `https://desk.521015.xyz`。仅 Gmail 和 QQ 邮箱。原生注册发送验证码使用 `POST /api/client/register/send_code`，只传 `email`。提交使用 `POST /api/client/register`，只传 `email/code/password/invite_code`。没有网页、人机验证或外链入口。客户端当前按密码 8–128 位、HTTP 2xx 且 JSON 中 `ok` 为真处理成功，错误取 `error`，需由 Lux 核对部署版本。
- 地址簿添加和编辑保留设备 ID、备注名、连接密码。沿用 `POST /api/ab/get` 与 `POST /api/ab` 的 `data` 格式，每台只传 `id`、`alias`，空标签容器用于兼容。设备上报独立处理。
- [凭据索引](flutter/lib/utils/mumudesk_credentials.dart)按账号邮箱或用户名和设备 ID 区分。[Windows 凭据管理器](flutter/lib/native/win32.dart)以当前 Windows 用户、本机持久化方式保存。编辑留空沿用原值，输入新值替换。删除设备成功后尝试移除对应本机凭据。相同 Windows 用户下的其他程序也可能读取这些凭据。若以后同步密码，先提交加密方案并等用户确认。
- [会话入口](flutter/lib/models/model.dart)在新建普通远控或文件传输会话时读取本机凭据，不覆盖显式密码、共享密码或请求批准模式。原有密码记忆、账号登录状态、被控端固定密码及原协议保留。跨设备首次使用需另输连接密码。
- 控制台管理员建号接口 `POST /api/admin/users` 接收 `email/password/is_admin`。仅管理员可调用，校验邮箱域名、密码和重复，重名返回 409。管理员添加用户、首页、原生登录注册截图均已确认。**下一张待确认的是地址簿**，保留逐页确认规则，核心验证继续独立推进。
- 网页由 Lux 合并部署。只合并 [管理员建号](https://github.com/mumu922/mumudesk-client/commit/00f17235c7876a32b152c063b71ce346f94aae79) 和 [地址簿过滤](https://github.com/mumu922/mumudesk-client/commit/80957368f046635e4fb95d92ca39346b0ed5ef5e) 的 `web/` 增量。仓库基线仍有旧注册和 Turnstile 代码，整目录覆盖会有回退风险。线上已取消人机验证。旧地址簿已删除，原设备待账号持有人重新登录后添加。不要连接业务服务器、索取密码或自行部署。

### P0-03　Windows 成品与双机验收

1. 先查上表的运行记录和 `windows-smoke.json`，核对构建 SHA。当前存档跳过了 CI。后续对包含 [本机凭据提交](https://github.com/mumu922/mumudesk-client/commit/04f50e784d2f1febd61c1f4bc432f41ee4f7f5a6) 的待验版本使用 [Windows 工作流](.github/workflows/mumudesk-windows.yml)，手动检查先选 `publish=false`。非发布手动构建启用 Rust 和 vcpkg 缓存。发布构建不复用这些缓存。普通 main 推送会进入发布流程。
2. 检查 [离线冒烟](scripts/mumudesk-smoke.ps1) 的便携启动、静默安装、服务自启、版本、固定选项、快捷方式和非法 ID 拒绝。安装版和便携版由同一打包器按文件名选择行为，SHA-256 可以相同。对照 `SHA256SUMS.txt` 校验两份文件，记录总用时。只跑改动相关测试，不跑全量回归。
3. 在获授权的两台 Windows 测试设备上分别验证安装版和便携版。以测试账号核对注册登录、地址簿同步、本机重启后自动带密、改名冲突和重连。分别记录 P2P 与回退中转时的画面、键鼠、双向文件哈希及剪贴板。正式打包汇报只给 Release 链接、SHA-256 和冒烟结果。

### P1　核心跑通后再排期

继续逐页确认地址簿、设置分组及连接流程。向日葵对标清单只做方案和优先级，按原生复用、需动核心、需 Lux 配合分类。范围包括 SSH/RDP 多协议、屏幕墙、画质、多屏、摄像头、RDP 桌面、远程 SSH、手柄、USBIP、远程 CMD、数位板和移动游戏键盘。尚未开工。

## 验证证据和环境缺口

- [Windows 定向验证 49847097338](https://github.com/mumu922/mumudesk-client/actions/runs/49847097338/job/153595954532) 在 Windows Server 2022 上 **14 项通过**。临时验证提交 `4ac3ad01c` 基于 `04f50e784`，仅增加测试及临时工作流。凭据管理器实测保存、读取、覆盖、删除、账号与设备隔离。会话参数在 Flutter 到原生接口边界截获，上报使用模拟 HTTP。该验证没有安装程序，也没有连接真实设备。
- Linux 调试包构建通过，动态库检查及禁网版本查询通过。Flutter 定向测试 16 项通过、4 项限 Windows 跳过。web 后端 10 项通过。浏览器在本机临时数据库验证建号、并发重复邮箱、地址簿回读和过滤。此前基础库 25 项通过，未跑全量回归。
- 本机直连发送的 512 KiB 文件两端 SHA-256 均为 `7f3ca17c346d38d20b4a175550d0455792b81671e60dbdd5c6d6076481d253d3`。反向传回的键入文本也逐字节一致。该摘要只对应测试文件。原工作区共享目录的 `mumudesk-loopback.txt`、`mumudesk-remote-loopback.png`、`mumudesk-file-loopback.png` 和 `mumudesk-plan.md` 未纳入 Git，新工作区可能没有这些文件。
- 已用 Flutter 3.24.5、Dart 3.5.4、Rust stable 和 Debian 13 Docker 开发镜像构建 Linux 版本。GTK、音频和编解码开发库在容器内。Windows CI 使用 Rust 1.75。子模块 `libs/hbb_common` 应与仓库指针一致。遵守 [AGENTS.md](AGENTS.md)，从匹配 FFI 输入的 CI `bridge-artifact` 恢复忽略文件，不在本地运行桥接生成器。
- 云环境安装脚本曾连续执行两次通过，配置草稿已保存。仍需在环境设置中审核并保存，再用 **Save for future chats** 发布。尚未确认全新任务能自动恢复。缺 Windows 双机、独立公网 IPv6 测试条件、真实外设及正式设计素材。
- 原工作区若保留 `mumudesk-setup/activate.sh`，可加载该脚本后在仓库根目录执行下列定向检查。新工作区先确认工具链、子模块、桥接产物和锁定依赖已恢复。

```bash
(cd web/backend && python3 -m unittest discover -s tests -v)
node --check web/frontend/js/app.js
(cd flutter && flutter test --no-pub --timeout 90s \
  test/id_formatter_test.dart test/mumudesk_api_test.dart \
  test/account_password_login_test.dart test/remote_id_autocomplete_test.dart \
  test/mumudesk_account_reporter_test.dart)
```

## 代码定位与回归范围

| 变更 | 文件与重点 |
| --- | --- |
| 建号和同步过滤 | `web/backend/mumudesk/api.py`、`web/backend/tests/test_api.py`、`web/frontend/js/app.js`、`web/README.md`。核查权限、重复邮箱、旧数据兼容与读写字段 |
| 桌面入口与账号 | `flutter/lib/desktop/mumudesk/` 下的 `mumudesk_home_page.dart`、`mumudesk_shell.dart`、`mumudesk_account.dart`、`mumudesk_settings.dart`。核查首页布局、账号导航、原生注册、三项设备表单和移除外链 |
| 凭据与会话 | `flutter/lib/models/ab_model.dart`、`models/model.dart`、`utils/mumudesk_credentials.dart`、`native/win32.dart`、`web/win32.dart`（后四项相对 `flutter/lib/`）及 `flutter/test/account_password_login_test.dart`。核查明文与哈希均不上传、旧凭据仍可用、显式登录优先 |
| 构建发布 | `.github/workflows/mumudesk-windows.yml`、`scripts/mumudesk-smoke.ps1`。核查离线隔离、两个版本号、打包和发布条件 |

本次交接提交仅新增 `HANDOVER.md`。后续提交前检查差异、密钥、调试输出和测试数据，不把真实账号、密码或设备标识放进公共日志。
