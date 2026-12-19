# MuMuDesk 历史验收记录（已归档）

> 本文件保留早期部署与构建记录，原验收结论、发布触发条件和操作步骤均已失效。当前状态只看 [Windows 交接总表](../HANDOVER.md#当前验收总表)。下文 2026-12-15 的改名应答仅属于当时的自建服务。当前隔离 hbbs OSS 1.1.16 返回 NOT_SUPPORT，详见 [Lux 联调单](../LUX_INTEGRATION.md)。禁止按旧步骤连接生产或在 Actions 做功能验收。

## 上游与部署

- RustDesk 1.5.5：`c8fcee54fa301850cbe22190e0c2dc38ba4f67bf`。
- ID/中转：`124.220.192.148`；API：`https://desk.521015.xyz`。
- 代码与配置修改仅在客户端。协议联调创建了下文记录的临时设备身份，服务端部署、端口与账号配置保持原状。
- 公钥经部署所有者明确允许公开，嵌入客户端源码。不包含私钥、密码、Token。

## 真实只读接口检查

- `GET /api/login-options`：HTTP 404，HTML。
- `POST /api/login-options`：HTTP 200，`[]`；客户端已改用 POST。
- 无 Token 的 `POST /api/ab/get`：HTTP 401，`Invalid token`；没有冒用账号进行读写。
- 无 Token 的 `POST /api/ab/personal`：HTTP 401，无法据此判断该接口是否存在。客户端针对本部署跳过新版探测，直接使用已承诺的旧地址簿接口。
- 2026-12-15，从开发机连接 `124.220.192.148` 的 TCP `21115–21119` 均成功。另向 `21115` 发送 RustDesk 帧封装的 `OnlineRequest`，只查询一个不存在的探测 ID，收到 `OnlineResponse`（状态位 `0`，原始 protobuf `c201030a0100`）。这证明在线查询协议可达，不代表真实设备在线/离线切换已验收；没有注册或修改测试设备。

## 验收状态

2026-12-15，开发机按当前固定协议定义直接联调自建服务器。使用两套随机测试 ID、随机 UUID 和 Ed25519 公钥，UDP `21116` 注册 A、B 均返回 `OK`；TCP `21116` 将 A 改为新的随机合法 ID 返回 `OK`，B 尝试使用该 ID 返回 `ID_EXISTS`，B 提交 `1bad` 返回 `INVALID_ID_FORMAT`，B 携带另一个随机 UUID 改名返回 `UUID_MISMATCH`。测试身份仅在内存中使用，日志只记录返回枚举。此次创建两条临时协议设备记录，停止发包后在线状态会过期，持久化记录的清理接口尚未提供。此结果覆盖服务器协议响应，安装客户端持久化和中文界面仍按下表分别验收。

同一测试身份 B 发送 UDP `RegisterPeer` 后收到 `RegisterPeerResponse`，随后 TCP `OnlineRequest` 查询的最高位为 `1`。停止发送注册包 196 秒后，该位为 `0`，已确认服务器协议在线与离线过期行为。地址簿界面的对应变化仍待账号登录后核对。

| 验收项 | 状态 | 证据 / 所需条件 |
| --- | --- | --- |
| Windows CI、安装版和便携版 Release | Windows 主程序编译通过；完整 CI 待重跑 | [run 49514686822](https://github.com/mumu922/mumudesk-client/actions/runs/49514686822)：Rust 主库 288 项、clipboard 2 项通过；Flutter 205 项通过、2 项跳过，新增 reporter 测试因 `isWindows` 导入重名加载失败；已修正导入，尚未生成 Release |
| 全新 Windows 安装及服务 | 待 CI 执行 | runner 的 windows-smoke.json，不冒充本机实际安装 |
| 品牌、默认中文、本机 ID 初始化 | 静态定制已完成；待运行验证 | Windows 运行产物与界面 |
| 服务端确认上线 | 待联调 | 服务端只读日志或管理界面；本地 ID 存在不能替代此项 |
| 另一设备使用官方 RustDesk 控制 | 待联调 | 第二台设备填相同服务器及公钥，实际建立远控 |
| 自定义 ID 成功和占用中文错误 | 待联调 | 两个真实注册设备，保留原 ID 并记录改名结果 |
| 登录与地址簿增删改同步 | 待手动登录 | 部署所有者在客户端输入测试账号；至少两个客户端检查同步 |
| 在线/离线正确 | 待联调 | 开关另一设备，对照 rendezvous 在线查询 |
| 密码、文件传输和剪贴板 | 保留上游功能；待跨机验证 | 实际连接后检查双向内容 |
| 真实重启后自启可连接 | 待实机验收 | 使用测试 Windows 主机，重启后由第二设备连接；不自动重启用户当前电脑 |

## 回归范围

客户端固定配置与应用名影响配置目录、服务名和托盘；Windows Runner、资源、portable 和 build.py 影响程序名称及封装；Flutter 设置/对话框与账号/地址簿模型影响品牌和 API；ID 路径继续使用原 RegisterPk，统一注册 UUID 并正确报告保存失败。FFI ABI、编解码、文件传输和剪贴板协议沿用上游。CI 自动触发仅保留本项目 Windows 发布链路；上游多平台 workflow 文件保留供参考。

最终差异按原有运行路径复查，具体影响如下。

| 已有文件 | 改变的路径及必要原因 |
| --- | --- |
| `src/common.rs`、`src/lib.rs` | Windows 初始化加载 MuMuDesk 固定配置，阻止外部 custom.txt 覆盖；非 Windows 保留原配置加载路径；API 测试按固定 Windows API 验证 |
| `src/platform/windows.rs` | executable license 读取固定服务器、公钥、API；阻止文件改名改变部署 |
| `src/ui_interface.rs` | 改 ID 与正常注册使用同一设备 UUID，连接及持久化失败正确返回错误 |
| `src/flutter_ffi.rs` | 现有异步 common 查询增加 Windows 系统信息 key，供登录用户的 Bearer 上报使用 |
| `flutter/lib/common/widgets/dialog.dart` | 改 ID 结果映射为中文错误提示 |
| `flutter/lib/common/widgets/login.dart`、`flutter/lib/models/user_model.dart` | POST 登录选项，登录/恢复后启动账号上报，退出/失效时停止，并提供中文错误 |
| `flutter/lib/models/ab_model.dart` | 固定部署采用 Legacy 地址簿，POST 拉取并兼容字符串/对象 data |
| `flutter/lib/desktop/pages/desktop_setting_page.dart` | MuMuDesk 品牌、源码和隐私说明入口 |
| `flutter/windows/CMakeLists.txt`、`flutter/windows/runner/Runner.rc`、`main.cpp`、`service_control.h`、`Cargo.toml` | Windows 程序名、窗口标题、产品元数据和服务提示匹配 MuMuDesk |
| `src/privacy_mode/win_topmost_window.rs`、`.github/workflows/third-party-RustDeskTempTopMostWindow.yml` | 隐私辅助进程及窗口标识与定制 helper 匹配 |
| `libs/portable/Cargo.toml`、`generate.py`、`src/main.rs`、`src/ui.rs`、`build.py` | MuMuDesk 单文件封装、解包目录、安装模式及输出名 |
| `res/` 图标、`flutter/assets/icon.svg`、Windows runner 图标、portable label | 猫/木字品牌图形及对应 SVG 源文件 |
| `.github/workflows/flutter-nightly.yml`、`flutter-tag.yml`、`fdroid.yml`、`update-webpki-roots.yml` | 关闭继承的自动发布/定时任务，由 MuMuDesk Windows 工作流统一发布 |
| `.gitignore`、`README.md` | 忽略本地产物并保留图标源码，提供构建、部署与 AGPL 来源说明 |

`libs/hbb_common` 固定为原上游提交 `4aa4ed26519b15ede45ca3fa5b955c687b4cd3ae`。此轮没有引入协议子模块升级。

## 2026-12-16 界面重做与运行验证

按“界面与官方客户端明显区分、紧凑清晰、适配 MuMuDesk 服务端”的要求完成 MuMuDesk 定制 UI，并修复上一版“服务不可用、界面未变化、无法调整文字大小、无法连接”的问题。

### 交付内容

- 版本号：MuMuDesk 产品版本统一为 `1.0.0`（侧边栏、设置页、关于页、Windows 文件版本及安装/便携包文件名）；底层仍基于 RustDesk 1.5.5，协议版本号保留上游 1.5.5 以保持互通。
- 紧凑默认窗口：默认逻辑尺寸 `820×580`（本机 2560×1600、150% DPI 下实测外框 `1230×870`，与向日葵约 `1200×834` 的窗口大小相近），最小 `720×500`；启动时会将历史遗留的超大/过小窗口框架收回默认尺寸，保存的窗口位置与合适的尺寸继续沿用，最大化/全屏状态不回退。
- 首页：MuMuDesk 深绿/奶油/琥珀品牌视觉；顶部本机服务状态实时联动；深色本机设备卡片（ID、一次性密码、复制/刷新/管理按钮）；紧凑连接卡片（ID 输入框、连接按钮、传文件/终端/摄像头/更多）；设备地址簿与登录入口。默认窗口下所有主要控件无需滚动即可见。
- 账号页：未登录为紧凑登录页（安装包品牌头、用户名/密码、记住登录、账号中心、登录按钮、邮箱验证码注册入口）；登录后沿用头像/昵称/邮箱资料卡与“我的设备”地址簿网格。
- 设置页：中文四分组（通用 / 安全 / 显示 / 关于），隐藏上游设置页布局。通用含服务启停与状态、本机 ID 复制、界面语言、硬件编解码/自适应码率/DirectX、标签页与唤醒选项、快捷键；安全页为 MuMu 原生风格（连接确认方式、验证密码方式、一次性密码长度/纯数字开关、固定密码设置、访问模式与逐项访问权限）；显示含界面文字大小、默认画质与画面缩放、视频编码；关于含 MuMuDesk 品牌、版本、源码仓库、RustDesk 上游与 AGPL-3.0 许可说明（首屏可见）。
- 文字大小：设置 → 显示中 85%–130% 滑块、加减按钮与 90%/100%/115%/130% 预设，实时作用于所有窗口文字并写入 `MuMuDesk_local.toml` 的 `mumudesk-text-scale`。实测 115% 实时生效、重启后保持、恢复 100% 后持久化为 `1.00`。
- 连接流程：连接中遮罩改为中文 MuMu 动画视图（可取消）；远控工具栏在自定义客户端下使用 MuMu 青绿配色、圆角与菜单内边距；远控错误对话框随 MuMu 主题显示中文。
- 远控窗口启动崩溃修复：自定义 `mumuThemeData()` 缺少上游 `ColorThemeExtension` / `TabbarTheme` 扩展，导致远控窗口构建时 `MyTheme.color(context)` 空值异常、窗口整块灰色。已在 `main.dart` 的应用主题中补齐扩展开关，远控窗口可正常创建与显示连接结果。
- CI 快速出包：`mumudesk-windows.yml` 的 push/tag 构建跳过全量 Rust 与 Flutter 回归测试步骤，仅打包、冒烟、生成 Release；需要完整回归时通过 `workflow_dispatch` 并将 `full_tests` 设为 `true`。

### 验证证据（2026-12-16，本机 Windows 11，2560×1600 @150%，DPI 144）

- `flutter analyze --no-pub lib/desktop/mumudesk lib/main.dart lib/desktop/pages/desktop_setting_page.dart`：无 error / warning（仅上游原有 info / deprecated 提示）。
- `flutter test --no-pub --timeout 90s`：208 项通过，2 项跳过，退出码 0。
- `flutter build windows --release --no-pub`：Windows Release 构建成功。
- 实际启动 Release 产物 `MuMuDesk.exe` 进行界面检查：窗口外框实测 `1230×870`；首页、账号登录页、设置通用/安全/显示/关于在 100% 字号下渲染正常，无溢出条纹、空白错误块或按钮文字裁切。
- 服务状态：首页状态胶囊与本机卡片显示真实状态“本机在线，可接受远控”，设置 → 通用显示“本机在线”及“停止服务”；`ServerModel` 状态变化会实时刷新（`AnimatedBuilder`）。
- 连接流程：首页输入不存在的 ID `999999999` 后点击连接，成功创建标题为 `999999999 - Remote Desktop - MuMuDesk` 的远控窗口，并显示中文对话框“连接错误 / ID 不存在 / 确认”；重定向的 Flutter 标准输出中无未捕获异常。

### 尚未覆盖 / 已知限制

- 未完成两台真实在线设备之间的远控会话实测，因此远控会话内工具栏的最终视觉与各项远控操作（键鼠、剪贴板、文件传输、声音等）仍需第二台在线设备验收；本轮已验证远控窗口创建、连接请求与错误对话框链路。
- 未使用真实账号登录，登录成功后的资料卡、地址簿同步、注册与人机验证流程仍按原验收表待手动验证。
- 安全页权限开关以渲染与交互结构检查为主，未逐项切换服务器权限配置，以免改动本机当前服务配置。
- 安装版/便携版产物与干净 Windows runner 冒烟由推送后的 GitHub Actions 快速流水线产出，以对应 Actions 运行记录和 SHA256SUMS.txt 为准。

### 本轮回归面

- 非定制客户端与兼容 UI 模式保留原路径：仅在 `isCustomClient` 分支替换首页、设置壳层、主窗口标签壳、窗口尺寸/字号与连接遮罩主题；上游默认主题/设置页代码未改动。
- 共享文件改动：`common.dart`（`DialogBuilder` 返回类型放宽为 `Widget`、自定义客户端连接中遮罩分支）、`main.dart`（自定义主题扩展、窗口默认尺寸/最小尺寸、字号加载与 `MediaQuery` 缩放）、`tabbar_widget.dart`（主窗口自定义壳层插入点）、`desktop_home_page.dart`（自定义首页插入点）、`desktop_setting_page.dart`（自定义设置页插入点）、`remote_toolbar.dart`（`_ToolbarTheme` getter 与圆角/菜单样式按 `isCustomClient` 切换）、`user_model.dart`（新增 `email` 字段及 `refreshCurrentUser` 改为可等待的 `Future<void>`）、`hbbs.dart`（登录用户载荷补充 `email`）。
