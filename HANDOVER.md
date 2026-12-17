# 沐木远控交接记录

更新于 2026-12-17 15:16 UTC。产品 1.0.0，核心 1.5.5。代码和交接推送到 `main`，每次提交使用 `[skip ci]` 避免自动打包。

## 当前交接与问题卡（优先于下文历史记录）

### 2026-12-17 15:16 UTC　Windows 屏幕墙与白板

- **最新范围。** 继续 Windows 其他核心功能。用户明确跳过录像，本轮未改录像。后续重点审查文件传输与断线时的实际结果，动下一项 Rust 核心前另行确认。只推 `main`，提交带 `[skip ci]`，功能补齐后统一测试、手动非发布打包。禁连业务服务、不发真实邮件、不改公钥、不发布，真机验收单不提前勾选。
- **继 `4a4992f7d` 后的代码。** `src/flutter.rs` 按窗口筛选已经交给纹理渲染器的屏幕，未改协议或接口字段。`src/client/io_loop.rs` 只调整显示帧率的取整，原来的帧率控制不变。`flutter/lib/models/model.dart` 核对显示器索引、坐标、尺寸和缩放，采样 4 秒后失效。`flutter/lib/desktop/mumudesk/mumudesk_{screen_wall,whiteboard}.dart` 将缺图和静止画面分开，屏幕墙仅向本窗口已授权且未遮挡的缺图远控标签每屏最多每 5 秒请求一次刷新。退出停止，白板等画面齐全才允许标注。未加入网页、自动连接或后台截屏。
- **编译与静态检查。** 新增 `src/flutter.rs` 和 `flutter/test/account_password_login_test.dart` 回归用例，未执行。Linux 默认路径和隔离 Windows GNU 的库及测试代码均通过编译检查，后者工具链已对齐 Rust 1.75.0。隔离 Dart 检查 0 错误、0 警告、56 条提示。仍使用临时桥接声明，仅证明这些目标的类型检查。按项目 SHA-512 核对 FFmpeg 7.1.1 并准备了头文件，但 `hwcodec` 在 Linux 构建脚本选用 Linux 源文件，交叉编译缺 `dlfcn.h`、`win.h` 和 `DirectXMath.h`。附加 `flutter,hwcodec,vram` 组合检查失败，需要 Windows MSVC 正式构建。尚无新包、校验值或双机实测。

### 2026-12-17 15:05 UTC　Windows 截图授权与同步结果

- **修复密码同步误报。** `flutter/lib/models/{ab_model,mumudesk_password_sync}.dart` 在本次拉取和解密、写入、回读索引都成功后才确认。被禁用、跳过、正在拉取、账号重置及失败均不能沿用旧成功状态。`flutter/lib/utils/mumudesk_credentials.dart` 与 `desktop/mumudesk/mumudesk_{account,vault_dialog}.dart` 将弹窗绑定本次登录，入口只写「密码同步」。没有改服务端、FFI、存储格式和加密参数。原自动刷新及其他平台地址簿需随同回归。
- **证据。** 增补 `flutter/test/account_password_login_test.dart` 中跳过刷新和同账号重新登录两项用例，未执行。用隔离桥接类型声明分析这 6 个 Dart 文件，0 条诊断。`aa6089f9f` 在 Linux 上使用 Rust stable、LLVM-MinGW、编解码库头文件和临时桥接类型声明，Windows GNU 目标 `cargo check --locked --offline -p rustdesk --lib --tests --features flutter` 通过。未链接，未覆盖正式桥接、硬件编解码、MSVC 或真机。临时声明只在工作区外的检查目录。
- **截图订阅。** 继 `f651766aa` 后，按用户确认，在 `src/server/connection.rs` 核对已授权的连接类型、索引和实际订阅，再由 `src/server/video_service.rs` 逐人检查超时、断开和订阅，通过视频服务的订阅表锁定发送对象。屏幕或摄像头切换期间可能需要重试。原始帧编码并发预算为 33554432 像素，每份最少计 1048576 像素，非进程总内存限制。检查行跨度、带填充的 RGBA 顺序。`src/client/screenshot/windows.rs` 在解码或编码后再次确认窗口任务有效。未改消息结构、FFI、服务器或公钥。
- **验证边界。** Linux 和隔离 Windows GNU 两个目标的库与测试代码均已编译检查通过。后者仅含 `flutter` 功能及默认特性，临时声明限制同上。新增 Windows 订阅撤销、过期和正常交付用例，未运行。继续核对多屏及实际反馈，开发完再统一测试、手动非发布构建。其余约束及验收单沿用下条。

### 2026-12-17 14:54 UTC　从 `03f7c5b0f` 恢复 Windows 开发

用户已恢复开发，低额度优先推送存档。沿用 `main`、`[skip ci]`，不连业务服务、不发邮件、不发布。先完成开发，再统一测试和手动非发布打包。保留 [Windows 真机验收单](WINDOWS_ACCEPTANCE.md)，未验证的条目不勾选。下文的停工指令及历史测试数字属于旧版本。

- **截图和多屏合成已写入代码，尚未实测。** 原实现多个窗口共用一份缓存，保存时忽略窗口 ID。现由 `src/client/screenshot/windows.rs`、`src/client/screenshot.rs` 按窗口及每屏单次编号收件。`src/{flutter,flutter_ffi,ui_session_interface}.rs` 和 `src/client/io_loop.rs` 负责选取当前窗口已订阅的屏幕，清理断线、关窗和重连前的缓存。沿用既有请求与回包，没有改协议、FFI 签名或服务端接口。单屏和摄像头继续使用各自的屏幕索引。
- **行为和边界。** `src/server/video_service.rs` 合并同一被控屏的并发请求，每屏最多 8 个等待者。不同屏幕各自取帧，不保证同一时刻。最多合成 16 屏，画布单边不超过 32768 像素，总像素不超过 33554432，输入 PNG 合计上限 128 MiB。按远端坐标合成，空隙填黑。30 秒超时、缺图、尺寸不符均不保存部分结果。`src/clipboard.rs` 保留剪贴板归属标记并返回 Windows 写入结果。`flutter/lib/common/widgets/toolbar.dart` 与 `flutter/lib/models/model.dart` 接入合并模式、取消、操作期间防重复和失败重试。
- **仅做编译和静态检查。** Linux 下 `cargo check --offline --locked -p rustdesk --lib --tests --features linux-pkg-config` 通过，未运行新增的 3 条 Rust 用例。Flutter 3.24.5 锁定依赖已恢复。直接分析缺少正式桥接，隔离副本使用临时 Dart 类型声明分析两个文件仅 10 条 info。匹配的历史 Actions 桥接产物 `17127338878` 下载被云环境拦截（HTTP 403）。本工作区已恢复 Rust 1.75、Windows GNU 目标和 LLVM-MinGW，尚无本轮 Windows MSVC、安装版、便携版和成品哈希。
- **下一步。** 继续检查 Windows 核心功能与实际结果，重点关注多屏切换、剪贴板失败路径、跨账号同步及状态反馈。HDR 仍是独立预览，屏幕墙仅包含同一窗口已建立的远控标签，本机分组不跨机。统一阶段补上次中断的回归，以本轮最终提交手动运行 `mumudesk-windows.yml` 并选 `publish=false`，检查两份安装产物、SHA-256 和隔离冒烟，另按清单进行授权双机验收。不能用编译、模拟或工作流成功代替真机结果。

### 2026-12-17 14:37 UTC 历史停工存档（额度剩 6%）

**用户要求立即停工并推送全部。等待明确恢复。** 产品代码在 `ac229fd8c`。此次仅补充交接和 `flutter/test/cursor_replay_test.dart` 两处异步解码等待，保留原断言。没有连接业务服务器、发送真实邮件或发布。

- 本轮已推送至 main 的功能提交依次为 `53a9b7de6`、`517c4e210`、`216daddfe`、`dccc27e7d`、`473c74ef9`、`222c4fe10`、`991349723`、`ac229fd8c`。下文较早的「尚未测试」按本条更新。
- 云端 Linux 定向 Flutter 50 通过、4 项仅限 Windows 跳过，离线回环后端 13 通过。Windows GNU Rust 1.75 库与测试目标编译、MinGW C++ 语法检查通过。28 个 Dart 文件分析仅有 info。两项打印依赖和虚拟显示驱动的下载哈希、包内路径及打印 DLL 导出已核对。
- 附加回归首轮 141 通过、1 项仅 Web 跳过，2 项鼠标重放在 10 毫秒固定等待后失败。原文件单独复跑两次均 7/7 通过。改为等待解码通知后分析通过，两项在并发重跑中通过，整组按用户要求中止。Linux Rust 定向测试在编译期间停止。
- 已确认取消 [Windows #19](https://github.com/mumu922/mumudesk-client/actions/runs/50076594201)（`ac229fd8c`，手动 `publish=false`）。本轮没有可交付安装包，Windows MSVC、原生测试及安装检查未完成。恢复后先补全中断的回归，再手动运行非发布工作流并核对产物与证据。真实双机、HDR 及外设仍待 [真机验收](WINDOWS_ACCEPTANCE.md)。保持仅 Windows、不建测试分支、不连接业务服务。

本轮从 `b2a3eee4c` 继续，逐项进度按时间顺序记录。参见 [Windows 功能表](WINDOWS_FEATURES.md) 和 [Windows 真机验收单](WINDOWS_ACCEPTANCE.md)。真机项尚未勾选。

### 2026-12-17 Windows 继续开发（从 `b2a3eee4c` 快进接手）

用户已恢复开发。只做 Windows，保留原生路径。每个存档推送到 `main` 并带 `[skip ci]`。开发中只做必要的编译与静态检查，功能补齐再统一测试、打包。禁止连接业务服务器、发送真实邮件或发布。不推测试分支。

- **固定密码和安全设置。** `src/mumudesk/host.rs`、`src/mumudesk.rs`、`src/ipc.rs` 与 `src/flutter_ffi.rs` 通过现有通道查询被控进程生效的选项和密码类型。状态响应只含白名单选项与验证状态，不含密码、哈希、PIN 或密钥。`flutter/lib/models/server_model.dart`、`mumudesk_host.dart` 和 `desktop/pages/desktop_home_page.dart` 负责定时刷新和固定密码保存、移除后的确认。定制首页区分未设置、预设、本机密码和未响应。安全页按原生策略解锁，已有远程修改拦截继续生效。改为仅固定密码前需先设置，权限写入后按被控进程回读。需验证拒绝授权、远程撤权、预设密码回退、服务离线与版本不一致。
- **无人值守和开机自启。** `flutter/lib/desktop/mumudesk/mumudesk_{home_page,settings,service}.dart` 区分被控进程、Windows 服务控制管理器状态、启动类型与联网状态。操作沿用原生安装或移除服务，明确提示影响和管理员授权。无人值守逐项检查登录方式、主窗口限制、固定密码、二次验证和自启。需验证安装版重启、便携版、UAC 取消、手动启动、停用后会话以及另一台电脑真实连接。
- **游戏模式。** 修正 `src/client/game_mode.rs` 引用了同名本地配置类型而无法编译的问题。双机和清单复核仍待推进。Rust 1.75 Windows x64 GNU 交叉 `cargo check --locked --features flutter --lib` 通过，Dart 本次改动定向分析无错误，留有原生页面弃用提示。新增 `flutter/test/mumudesk_host_test.dart`，未执行测试。未验证 MSVC 链接或 Windows 运行。

### 游戏显示存档（接 `53a9b7de6`）

- **灰度编码。** 远控工具栏 → 显示 → 游戏模式 → 黑白极速。按会话、已订阅屏幕申请。先由编码器转换到 YUV，保留亮度并将色度置中。收到实际发送结果后才标记已发送灰度帧。为此暂时切到内存输入，其他观看者加入时恢复彩色，避免共享编码器串扰。旧端无能力回执时禁用。
- **HDR 范围。** 同面板增加独立只读 HDR 预览，最高 1280×720、10 帧/秒，带宽消耗较大。Windows 采集端仅从已授权的普通横屏 DXGI 桌面帧取线性 scRGB 半浮点数据，按请求发送。主控检查输出位深与色彩空间，通过 D3D11 浮点交换链显示。主控窗口、录制和输入保留原有 SDR 路径。全帧率可交互 HDR 主画面尚未实现，不能据此宣称已支持原生 HDR 游戏串流。
- **涉及路径。** `libs/base/protos/message.proto`、`src/client{.rs,/{game_mode,io_loop,hdr}.rs}`、`src/server/{connection,connection/game,video_qos,video_service}.rs` 处理兼容、回执、编码和订阅。采集在 `libs/scrap/src/{common/{mod,dxgi},dxgi/{mod,hdr}}.rs`，窗口在 `src/platform/windows_hdr.cc` 和 `build.rs`。面板在 `flutter/lib/desktop/mumudesk/mumudesk_game_{mode,feedback}.dart`。
- **证据边界。** 这批代码完成过 Windows x64 GNU Rust 1.75 库编译检查、MinGW C++ 语法检查、Dart 定向分析。后续补了等待超时与最小化提示。未执行统一测试或打包。需 Windows 两端核对实际帧率与目标值、切换/恢复、色度、第二会话、HDR/SDR 混合、多屏变更、窗口退出及驱动。正式 MSVC、hwcodec、vram 未验证。

### 白板和屏幕墙（接 `517c4e210`）

- `libs/base/protos/message.proto`、`src/whiteboard/{mod,client,client/annotations,server,windows}.rs`、`src/server/connection.rs` 增加笔迹版本及窗口绘制回执。仅在被控端对应图层提交成功后回复，撤权或断开时取消等待并移除本会话图层。旧端只能显示发送状态。仍需双机验证多会话叠加、撤权、移动/切换屏幕、UAC、图层透明合成及清屏。
- `src/{client/io_loop,ui_session_interface,flutter}.rs` 与 `flutter/lib/models/model.dart` 将设备回执独立于普通弹窗，采集每屏解码计数时同时清零。Windows 沐木版采样失效后隐藏旧画面。界面见 `flutter/lib/desktop/mumudesk/mumudesk_{whiteboard,screen_wall,game_mode}.dart`，屏幕墙复用本窗口已连接标签并跟踪重新挂接，不新建连接。静止桌面可为零帧，仍需双机实测多屏、断线、重连和后台标签渲染。
- 已完成本批 Dart 定向分析（原生页面保留提示）和 Windows x64 GNU 库编译检查。暂未运行统一测试或打包。

### 远程打印（接 `216daddfe`）

- **打包缺项。** `.github/workflows/mumudesk-windows.yml` 原来只带显示驱动，缺少打印 INF 和适配器 DLL。现按仓库原生构建流程的固定 SHA-256 下载两项依赖，`scripts/mumudesk-smoke.ps1` 增加安装目录检查。此处仅修改构建规则，尚未打包或验证驱动签名。
- **真实状态。** `libs/remote_printer/src/setup/setup.rs` 返回安装错误并检查 Windows 注册结果。`src/{server/printer_service,mumudesk/host}.rs` 和 `flutter/lib/models/mumudesk_host.dart` 分开回报被控进程加载适配器情况。`flutter/lib/desktop/{pages/desktop_setting_page,mumudesk/mumudesk_settings}.dart` 从沐木设置进入原生打印页，可安装、刷新、指定接收策略。保留远程修改限制与隐藏设置策略。
- **任务和回执。** `src/{client/io_loop,server/connection,ipc,platform/windows}.rs`、`src/platform/windows.cc`、`flutter/lib/{common,models/model,models/printer_model}.dart`。指定设备丢失不改用默认设备，避免回送远控打印机。只向唯一符合条件的 Windows 远控会话发送，有多个接收端时明确拒绝。待确认任务 60 秒后丢弃，取件时再检权限。按 Windows XPS 任务实际回执提示取消、失败或完成，不能保证纸张输出。补充 `flutter/test/mumudesk_printer_test.dart` 和 Rust 用例。
- **检查。** Windows GNU 库检查、MinGW C++ 语法检查、Dart 定向分析通过。尚需统一验证 Windows MSVC、安装/UAC、虚拟队列接收、撤权、断线、默认设备变化、取消与实际出纸。

### 虚拟显示器（接 `dccc27e7d`）

用户确认先完成云端可验证项，保留真机验收清单。全部功能开发后统一测试，通过仓库手动工作流 `publish=false` 打 Windows 非发布包。不得发布或连接业务服务器。

- `libs/base/protos/message.proto` 和 `src/{server/connection,server/connection/virtual_display,virtual_display_manager,ui_session_interface,client/io_loop}.rs` 新增自愿回执。手动增减虚拟屏在后台执行。校验权限、服务、隐私模式、索引、数量上限和活动显示枚举，撤权或断开时取消等待。随包使用的 Amyuni 驱动与隐私准备互斥，移除数量不超过被控进程记录的数量，保留最后一个活动显示器。驱动只提供增减，无法确认同类外部工具并发创建的屏幕身份。旧客户端继续使用原生错误提示。
- `flutter/lib/{common/widgets/toolbar,models/model,models/shortcut_model}.dart` 统一游戏面板、原生工具栏与快捷键入口，显示等待、已确认的活动数量、拒绝或超时。实际屏幕列表仍由被控端显示拓扑上报。新增 Windows 远端移除数量边界用例。
- Windows x64 GNU Rust 1.75 库检查、Dart 定向分析通过。待真机复核首次安装驱动、Windows 10 2004 版本门槛、隐私切换、四屏上限、无头机、拔出最后一屏、撤权、重连与显示布局恢复。

### USB/IP 与临时通道（接 `473c74ef9`）

- 将现有参数与上游 usbip-win2 `v.0.9.8.1` 的 list、attach、detach、port 和 usbipd-win `v5.3.0` 的 state 结构核对。共享前复查 Windows 设备实例、策略和占用状态，撤销或开启后重新查询。客户端复核总线、设备描述和当前临时通道对应的端口，驱动未确认时不报成功。相同类型的设备在同一总线口热替换仍需人工核对。
- `flutter/lib/native/win32.dart` 使用 Windows 已知目录中的固定工具。仅本机用户确认共享或取消共享时请求系统 UAC，参数限既定操作与数字总线 ID。不安装驱动、不更改防火墙，不自动停止已有系统级共享。共享端服务可能被其他能访问 TCP 3240 的主机使用，已加提示。两端仍需预装各自工具和驱动。
- `flutter/lib/{desktop/mumudesk/mumudesk_{tunnels,usb_host},utils/mumudesk_services}.dart`、`src/{flutter,flutter_ffi,ui_session_interface,port_forward}.rs` 回读本会话回环监听套接字是否已释放，不探测端口，也不将停止接受新连接等同于所有活动连接已结束。USB/IP 先安全弹出存储设备并断开，再停止监听。新增 `flutter/test/mumudesk_windows_test.dart` 和 Rust 回归用例。
- Windows x64 GNU 库检查和 Dart 定向分析通过，未实际连接 USB 设备。真机需核对 UAC 取消、无驱动、设备替换、占用、两会话、断链、重连以及停止监听后回环端口释放。

### 手柄和数位板（接 `222c4fe10`）

- `libs/base/protos/message.proto`、`src/{flutter,client/io_loop,server/connection}.rs` 与 `flutter/lib/models/{input_model,model}.dart` 增加单次开启编号，旧回执不能确认新设备。保留键盘权限、前台焦点、只读与断开检查。
- **手柄。** `src/server/gamepad.rs` 和 `flutter/lib/{models/game_input,common/widgets/game_controls}.dart`。ViGEmBus 的就绪等待移到独立线程，队列有上限。先发送中立报告，实际 update 成功才启用透传。新端对持续按键续发，输入中断约四秒后被控端释放，失焦、拔出或撤权立即请求解除。仍支持独立 XInput 键位映射，不捆绑 ViGEmBus。
- **Windows Ink。** `src/platform/windows_pen.cc`、`src/{ipc,server/input_service,server/portable_service}.rs` 及 `flutter/lib/models/windows_pen.dart`。被控端 Windows 合成笔 API 实际接受首次接触后回执，支持便携辅助进程按连接转发。确认失败或六秒超时后关闭接管。旧端只说明本机开启。能否产生正确压感仍需在支持 Ink 的绘图软件中确认。
- **检查。** Windows x64 GNU Rust 1.75 库和测试目标编译、MinGW 数位板语法检查、Dart 定向分析通过。新增 `flutter/test/mumudesk_device_test.dart`，同步 `flutter/test/mumudesk_windows_test.dart`，尚未执行测试。真机还需复核低权限桌面、服务切换、手柄和笔拔插、多个控制会话、不同 DPI、多屏负坐标与按键释放。

### HDR 首帧、静止更新与统一验证（接 `991349723`）

- 用户已确认云端先完成可验证项，另留真机清单。只允许本次 Windows 非发布打包。通过 `workflow_dispatch` 选择 `publish=false`，保留推送的 `[skip ci]`。不用业务服务，不发真实邮件，不发布。
- `libs/base/protos/message.proto`、`libs/scrap/src/{common/{mod,dxgi},dxgi/{mod,hdr}}.rs`、`src/{client/hdr,server/connection/game,server/video_service,server/video_qos}.rs` 对同一会话限速拉取和刷新静止首帧，复用已订阅采集。每屏在短期活动期间仅为对应请求者保留一份变化的 GPU 图像。`src/platform/windows_hdr.cc` 优先在前台 HDR 屏呈现，其次选择其他合规输出。最小化暂停，长时间暂停恢复后重新取帧。标题帧率按实际成功呈现计数。更新 `mumudesk_game_mode.dart` 及 [功能表](WINDOWS_FEATURES.md)。
- `.github/workflows/mumudesk-windows.yml` 在打包前按本包功能集运行 Windows Rust 定向测试、14 个 Flutter 测试文件。`scripts/mumudesk-smoke.ps1` 在启用出站阻断的临时 Windows 构建机上检查引导、服务、版本、驱动文件、权限选项关闭与恢复，不代表已完成驱动安装和双机交互。
- 当前 Linux 云端 Flutter 定向 50 项通过、4 项 Windows 专有限制跳过，本机回环后端测试 13 项通过。C++ MinGW 语法检查通过。最终 Windows 检查、统一打包和真机验收按后续记录为准。

### 2026-12-17 12:16 历史存档

**额度剩 8%，按用户最新指令立即停工存档。** 最新代码为 `79f33e3e3`，已推送至 `main`。本轮没有执行编译、测试或打包，没有连接业务服务器、发送邮件或发布。本文下方旧测试数字不适用于本轮代码。

- `a9aa2328a` 保存了剪贴板与文件传输撤权处理。随后 `79f33e3e3` 将修改本机 ID 的状态与通用 HTTP 任务分开。入口为首页和安全设置的修改 ID 弹窗。涉及 `flutter/lib/common/widgets/dialog.dart`、`flutter/lib/utils/mumudesk_api.dart`、`src/mumudesk/device_id.rs`、`src/flutter_ffi.rs`、`src/ipc.rs` 和 `src/ui_interface.rs`。仅在服务端接受、本机 IPC 回读及首页 ID 一致后显示成功。需验证拒绝、断网、超时、服务未运行、重复提交和改名后重新上线。
- **下次先做核心。** 刚读到 `mumudesk_home_page.dart` 固定密码模式会直接显示「已在安全设置中启用」，未核实是否设置。尚未修改。优先核对 `mumudesk_settings.dart` 安全页与原生设置解锁、远程修改限制的差异，再处理权限写入回读、服务启停、开机自启和无人值守状态反馈。核对语言与深色主题在定制页的覆盖。
- **尚未完成或验收。** PR #1 已合并，游戏模式的远端回执、真实帧率、切换与恢复仍缺 Windows 双机验证，HDR 和灰度未实现。打洞回退、账号与注册、凭据和跨机加密同步、文件与剪贴板权限均待验证。个人分组仅本机保存。继续按 [Windows 功能清单](WINDOWS_FEATURES.md) 逐项复核白板共享、屏幕墙、打印、虚拟显示器、USB/IP、手柄和数位板等实际链路与驱动依赖。清单是开发前基线，不能据此宣布全部可用。
- **统一阶段未启动。** 功能补齐后集中执行 Rust、Flutter、Windows 双机和驱动验收，修复后验证安装包及便携版。只允许不发布的构建，业务服务器与真实邮件仍未授权。

`5b0503034` 已加入地址簿条件写入、密码单独删除和解锁时只拉取密文。`ef1d08dcf` 拆开多屏切换的位置订阅与本地鼠标绘制。Windows 主控 `client/io_loop.rs` 和被控 `server/connection.rs`、连接管理 `ui_cm_interface.rs` 在收发时重新检查键鼠、文本与文件权限，清理当前连接的文件剪贴板，文件会话被撤权时结束传输并说明原因。`toolbar.dart` 回读开关。待统一验证双向复制、撤权后队列、只看模式、两窗口互不干扰和独立文件传输中断。未跑本轮测试，未出包。

核心开发已存档 `f73469692`（游戏回执），`0a83d22eb`（Windows 直连竞争与中转偏好重连），`006498b2a`（在线、离线、查询中及未知），`91d1e073d`（登录回读、临时会话与隔离）。新版地址簿写入优先 ETag 条件更新，旧服务无版本标记时对比写前写后 ID 与备注，无法替代原子并发校验。编辑设备可勾选仅移除地址簿密码。启用加密同步后删除会检查 revision，首次创建上传本机密码，解锁已有库默认只下载，编辑后才上传本机独有密码。原生手动记住的密码单独管理。待统一验证，尤其是双机同步、离线冲突、凭据读写和重连。

2026-12-17 已继续开发，仅 Windows。PR #1 `copilot/windows-game-mode-panel` 共 6 个提交，分支头 `d7545e421`，GitHub 已确认合并为 `5bf3897dc`。排除了分支中的 Linux DRM 改动。先开发，完成后统一测试与打包验证，不连接业务服务器、不发布。之前的停工说明与测试数字只代表历史版本。

- 游戏模式入口为远控工具栏 → 显示 → 游戏模式。`mumudesk_game_mode.dart`、`mumudesk_game_feedback.dart`、`client/game_mode.rs` 和 `server/connection/game.rs` 通过现有 FFI 与可选协议消息传递编号及结果。新版按回执应用预设、手动画质和帧率，本次锁帧，壁纸按实际可见状态反馈。帧率上限、编码器目标、实际帧率分列。旧端只发标准画质和帧率请求，显示未确认。144 FPS 需双方支持。渲染偏好按原生配置位置保存并回读。
- 分辨率按会话、显示器分别记忆，回读 Windows 实际模式，退出预设或手动恢复时检查是否有其他会话或本机后续改动。虚拟屏仍需兼容驱动和控制权限。HDR 传输、灰度编码未实现。待统一验证新旧端协商、拒绝、超时、锁帧、回退与恢复，不以合并或仅有 UI 判断可用。

### 2026-12-16 历史存档

**额度剩 10%，用户要求立即存档停工，不再开新功能。** 仅 Windows。未连业务服务器、未发真实邮件、未推测试分支、未打包或发布。保留原生功能入口、默认打洞优先失败回退、按设备强制中转、被控鼠标默认隐藏可切换、地址簿密码可选加密同步。

### 本次功能与回归范围

[Windows 逐项清单](WINDOWS_FEATURES.md) 的开发前基线为 `b147d97bc` 所记录的 40 项，36 项有代码路径，3 项部分实现，1 项缺失。以下四项已加入代码。当前版本 40 项均未完成 Windows 双机验收，未证实与各竞品所有版本等价。

| 存档 | 入口与行为 | 既有文件和需要复核的路径 |
| --- | --- | --- |
| `7f4810697` 个人分组 | 账号页支持新建、改名、移动、筛选、删除。本机按账号保存，普通地址簿仍只同步 ID 和备注，原生服务端分组另保留。 | `mumudesk_account.dart` 的设备网格与操作菜单，检查切换账号、重启和删除分组后设备保留。 |
| `dfadb5283` 游戏模式 | 显示菜单可选本次会话 60、90、120 FPS 上限，相对鼠标独立开关。实际帧率受网络和设备限制。 | `remote_toolbar.dart`、`src/client.rs`、`ui_session_interface.rs`、`flutter_ffi.rs` 处理画质、帧率和重连，检查关闭恢复与原生手动改画质。 |
| `e53b13f55` 连接记录 | 侧栏按当前 Windows 用户保存最近 200 次主控登录与被控授权，支持搜索、单删、清空。缺结束时间会明确显示。 | `mumudesk_shell.dart`、`src/mumudesk.rs`、`client/io_loop.rs`、`port_forward.rs`、`port_forward_mux.rs`、`ui_cm_interface.rs`、`flutter_ffi.rs` 记录会话生命周期，检查重连、并发及清空后断开。 |
| `e376f0546` 白板标注 | 控制菜单进入白板，默认本机绘制，可选共享、换色、调线宽、撤销和清空。共享需要新版 Windows 10 及以上被控端和控制权限。 | `mumudesk_screen_wall.dart`、`remote_toolbar.dart` 复用实时画面与输入释放，`libs/base/protos/message.proto`、`src/flutter.rs`、`server/connection.rs`、`whiteboard/{mod,client,server,windows}.rs` 增加可选笔迹消息、权限检查与覆盖层。重点验首次笔迹、多屏负坐标、只读、撤权及断开清理。 |

收尾提交修正分组和历史页的 Dart 分析提示，`libs/scrap/build.rs` 改为按 Windows 目标选择 DXGI，避免 Linux 交叉检查误选 X11。

### 本轮统一测试进度

- Linux 云机上 Flutter 3.24.5 定向用例 **200 通过、5 跳过**，其中 4 项 Windows 专用，1 项 Web 专用。后端临时数据库与回环 **13 通过**。Windows 数位笔 C++ 语法检查通过。清理提示后 Dart 复查无错误、无警告，保留原工具栏 26 条弃用提示。清理后的完整用例未重跑。
- 按停工指令中止 Windows GNU 交叉 `cargo check` 和本机 Rust 定向 `cargo test`，均仍在编译依赖，**未得出结果**。Wine 仅准备工具，未运行。Windows MSVC、真实凭据管理器、双机画面和输入、跨机密码同步、直连回退及外设均待验。
- 本云机已恢复 Flutter、锁定依赖及校验过的旧 CI 桥接文件，只改现有 FFI 函数体。环境临时文件在 `/workspace/scratch/mumudesk-setup`，未入库。获准继续后先用 `source /workspace/scratch/mumudesk-setup/check-env.sh` 再执行 `cargo +1.85.1 check --locked --target x86_64-pc-windows-gnu --lib --features flutter`。本机 Rust 测试另用新 shell 加载同目录 `linux-env.sh`，执行 `cargo +1.75.0 test --locked --lib --features flutter -- --test-threads=1 mumudesk::history:: client::game_mode:: whiteboard::ink:: client::retry_tests:: client::io_loop::tests:: flutter::mumudesk_device_tests::`。新云机需重新准备工具，旧环境草稿中的 FFI 文件哈希早于本轮修改。

### 19:29 UTC 历史存档

**Windows 工作已恢复，先存档，再统一测试。** 远端 `main` 的 `fef953949` 包含 `543c4498f` 的功能代码和停工交接。本次让普通远控与只看模式共用被控鼠标显示偏好，恢复原生可访问设备分组入口，并在同步密码写入前检查地址簿内容，避免覆盖其他电脑已移除的密码。分组数据仍依赖服务器提供原生分组接口，自动更新仍需沐木自己的发布渠道。保留固定服务器和公钥、按设备选择强制中转以及默认打洞失败后回退中转。

当前云机已恢复 `libs/hbb_common` 并安装 Rust 1.75.0 和 Windows GNU 目标。出站策略拦截了 Flutter SDK 的 `storage.googleapis.com`、GitHub 桥接产物的 `productionresultssa3.blob.core.windows.net`，以及 Rust 拉取 libwebm 所需的 `chromium.googlesource.com`。安装与启动说明及这三个域名已保存到云环境草稿，等待从设置应用。统一验收需覆盖 Windows 只看模式的光标开关、两台电脑之间的密码删除与冲突、分组入口及原表中的功能。业务服务、真实邮件、移动端和打包留在本次范围之外。

### 上次停工存档

**已按用户要求停工。** 代码存档 `543c4498f` 已推送到 `main`。收尾离线检查中 Flutter 20 项通过、1 项 Windows 凭据管理器专用用例在 Linux 跳过，后端临时库和回环用例 13 项通过。额外的 Rust 1.75 Windows 交叉检查按要求中止，未得出结果。云环境安装脚本已适配当前依赖并跑通，配置草稿已保存，未发布。待用户恢复工作后再继续，先补 Rust 1.75 和 Windows 真实凭据验证。

**只做 Windows。** 用户已选可选端到端加密同步。额度紧张，优先保存代码和交接，只收尾关键问题。暂停新功能、移动端和其他平台。统一验收，无需逐项截图。不推测试分支、不连业务服务器、不发真实邮件、不出包。部署与回滚归 Lux。

| 范围 | 本次代码 | 仍需验证 |
| --- | --- | --- |
| 地址簿 | 默认仅 Windows 凭据管理器按账号和设备保存。可选独立口令，Argon2id 派生密钥、XChaCha20-Poly1305 加密。新电脑首次解锁。普通地址簿仅传 ID、备注，使用 ETag 和 If-Match。另设 POST `/api/ab/vault/get` 和 `/api/ab/vault`，按 revision 校验密文写入。 | 两台 Windows 验证重启、用户切换、错误口令、离线、并发修改、删除和停用。409 或 412 先刷新，避免覆盖另一端。失去口令且无可解锁旧机时需重录密码。 |
| 注册和网络 | 仓库后端已接 POST `/api/client/register/send_code`、`/api/client/register`，保留网页验证。固定账号服务严格校验证书，避免重复提交。保留打洞优先、失败回退及按设备强制中转。 | 必须由 Lux 确认后端版本和数据库变更。按下文 P0-00 复测重连、取消、剪贴板和文件一致性。 |
| Windows 画面与输入 | 定制与原生界面切换、画质和多屏入口、同一窗口远控标签的屏幕墙、被控鼠标默认隐藏可切换。加入手柄、数位板与 Windows 触屏游戏键盘。 | 测试新旧端兼容、失焦释放、权限撤销、多屏 DPI 和笔压。手柄虚拟设备依赖被控端兼容 ViGEmBus，数位板需系统支持合成笔输入。 |
| 会话与外设 | 复用原生摄像头、端口映射、RDP 和终端，增加 CMD、Windows OpenSSH、USB/IP 入口及临时回环端口。 | 需相应服务、权限和系统工具。USB/IP 共享端需 usbipd-win，接入端需兼容的 usbip-win2 和驱动。关闭窗口后检查临时隧道释放，系统共享需单独取消。 |

**验证边界。** 已完成 Rust 1.85.1 Windows x64 GNU 交叉 `cargo check`（flutter 特性）、Linux 库及测试目标编译检查和 MinGW 合成笔 C++ 语法检查。Dart 定向分析无错误，仍有既有警告和提示。未验证 MSVC 链接、生产后端、真实 Windows 双机和硬件，不据此判定成品验收通过。新增离线用例见 [Windows 用例](flutter/test/mumudesk_windows_test.dart)、[账号用例](flutter/test/account_password_login_test.dart) 和 [后端用例](web/backend/tests/test_api.py)。后续优先处理密码安全与注册，再做 Windows 双机验收。

### 本次存档的既有路径和回归范围

下列 Flutter 路径相对 `flutter/lib/`，Rust 路径相对 `src/`。完整文件清单可用 `git diff --name-only d277c3474 HEAD` 查看。

- 账号、凭据与冲突处理涉及 `desktop/mumudesk/mumudesk_account.dart`、`models/{ab_model,user_model}.dart`、`utils/{http_service,mumudesk_credentials}.dart`、Rust `common.rs`、`hbbs_http.rs`、`hbbs_http/http_client.rs` 及 `web/backend/mumudesk/{api,db}.py`。测试夹具同步调整。
- 原生入口与会话分派涉及 `main.dart`、`common.dart`、`common/widgets/peer_card.dart`、`desktop/mumudesk/mumudesk_{nav,home_page,settings,shell}.dart`、`desktop/pages/desktop_{home,setting,tab}_page.dart`、`desktop/widgets/tabbar_widget.dart`、`utils/multi_window_manager.dart` 和文件、摄像头标签页。需回归定制与原生切换、旧会话和权限。
- 画面与外设输入涉及 `desktop/pages/remote{,_tab}_page.dart`、`desktop/widgets/remote_toolbar.dart`、`models/{input_model,model}.dart`、`{native,web}/win32.dart`（Web 仅接口占位）、Windows runner 的 CMake 和 `flutter_window.cpp`、Rust `server.rs`、`server/{connection,input_service}.rs`、`client/io_loop.rs` 及 `libs/base/protos/message.proto`。构建依赖见 Cargo、build.rs、pubspec 和锁文件。
- 转发与终端会话涉及 `desktop/pages/{port_forward,terminal}{,_tab}_page.dart`、`models/terminal_model.dart`、Rust `client.rs`、`port_forward.rs`、`server/terminal_{helper,service}.rs`。跨层参数与新输入由 `flutter.rs`、`flutter_ffi.rs`、`ui_session_interface.rs` 传递，需回归普通转发和默认终端。

## 上轮结论（截至 `1479a01`）和接手顺序

| 项目 | 通到哪里 | 没通或未测 |
| --- | --- | --- |
| 直连优先和回退 | Linux 隔离网络实测新配置 TCP、UDP、IPv6 P2P 均开，重启保留用户关闭项。真实客户端连本机模拟对端，分别选中 TCP、UDP、IPv6。TCP 失败、三路失败和强制中转均选中 Relay。网络页截图已通过。 | 公网 NAT、真实 IPv6 跨网和 Windows 双机未测。全部直连项关闭时原生仍可能尝试 TCP。直接 IP 监听仍默认关。 |
| 强制中转和重连 | 地址簿与工具栏均使用按设备保存的 `force-always-relay`，重新打开读取同一设置。两处开关和确认框截图已通过。取消不写配置、不重连，确认后回读一致才重连。修复原先关闭后仍强制中转的问题。 | 同一个 Rust Session 在回环依次选中 TCP、Relay、TCP、Relay、TCP，登录事件模拟，未建立真实远控桌面。代理、WebSocket 和登录前 `/r` 只测策略。没有实测双机重新验证和中断时长。 |
| 注册 | 用 Lux 提供的脱敏响应在本机跑了 10 次 POST。Gmail、QQ、发码 200、注册 201 以及 400、409、429、503 中文错误均有覆盖。沿用原生表单，未改线上接口。 | 未发真实邮件、未创建线上用户。既有 HTTP 层对 503 可能另试 TCP 代理，本轮未改重试策略。 |
| 地址簿 | 本机模型验证只同步 ID、备注，提交失败回滚，刷新保留本机信息。已有 Windows 凭据管理器按账号和设备保存连接密码，编辑留空保留原值。历史 Windows 测试看下文。 | 本轮 Linux 未实测 Windows 凭据、重启自动带密和跨机同步。720×500、文字 130% 下添加设备弹窗底部溢出约 35 像素，尚未修复。 |
| 安装包、便携版和 SHA-256 | 仅核对工作流、命名、版本和本地校验工具。 | 当前代码没有 Windows 产物、成品摘要或双机验收。缺 Windows 构建环境、正式原生桥接文件和两台 Windows 设备，获取 CI 桥接产物遇到 HTTP 403。 |

**证据边界。** 本轮 Linux 运行 Rust 定向测试及隔离回环，Flutter 3.24.5 使用临时测试桥接和模拟设备。工具栏常规和小窗 2 项、异常路径 9 项通过，账号等定向测试 9 项通过、4 项 Windows 专用跳过。界面读写另通过临时适配器连接实际 Rust 配置，未验证正式 Windows FFI。仓库保留 [重连回归测试](src/client.rs) 和 [注册与切换测试](flutter/test/account_password_login_test.dart)。临时测试夹具和截图未入库。最终空目录全新构建复跑按停工要求中止，不算通过。下文标注的历史验证不代表本轮成品。

## 上轮六项核心验收记录（截至 05e7c41）

| 项目 | 当前结论 | 证据和剩余卡点 |
| --- | --- | --- |
| 固定服务器、公钥及中转 | **隔离中转已通，生产未验** | [Windows 定制初始化](src/mumudesk.rs)固定 ID 服务器、中转服务器、API 地址和公钥，隐藏服务器配置并禁用通过深链改服。隔离网络中用独立测试密钥运行官方 hbbs/hbbr 1.1.16，设备注册成功，强制中转时 21117 有两端连接，画面和键鼠可用。未验证腾讯云 QClaw 的 21115–21119、生产密钥或打洞失败自动回退。 |
| 自定义 ID | **格式校验和中文映射已通，成功改名待验** | [改名调用](src/ui_interface.rs)走 RegisterPk。[定向测试](flutter/test/mumudesk_api_test.dart)覆盖重名、格式错误和设备身份错误。隔离客户端拒绝非法 ID，官方开源测试服务对合法改名返回 `server_not_support`，原 ID 保持不变。Lux 已说明定制端支持改名，尚缺该版本的成功、冲突和重启保留实测。 |
| 账号登录、原生注册、设备上报 | **客户端流程已通，真实邮件和线上账号未验** | [原生表单](flutter/lib/desktop/mumudesk/mumudesk_account.dart)已去掉浏览器注册及账号中心外链。模拟请求验证登录、二次验证、验证码、邀请码错误重试、成功后返回登录及拉取地址簿。Windows 模拟上报覆盖心跳、退出和 401。需核对实际响应格式、邮件投递及控制台在线状态。 |
| 地址簿同步及密码保存 | **本地读写、同步过滤和 Windows 凭据已通，跨机未验** | [客户端过滤](flutter/lib/models/ab_model.dart)和 [web 后端](web/backend/mumudesk/api.py)只同步 ID 和备注。隔离测试覆盖旧字段过滤、提交失败回滚、刷新保留本机哈希。Windows 实际凭据读写通过，普通远控和文件会话在调用原生接口时带入保存值。尚未用打包客户端重启重连或跨机同步。 |
| 真机远控 | **Linux 隔离会话已通，Windows 双机待验** | 两个 Xvfb 桌面通过回环直连验证画面、指针坐标、键入内容、双向文本剪贴板、双向文件逐字节一致。文件测试使用容器内的 Flatpak 会话标记。另用独立容器验证中转画面、键鼠。未在两台 Windows 真机跨网络复测，也未确认中转下的双向文件和剪贴板。 |
| 安装包、便携版、Release | **旧构建记录，当前版本未打包** | [旧运行](https://github.com/mumu922/mumudesk-client/actions/runs/49781116724/job/153368667574)把核心 1.5.5 与产品 1.0.0 混比导致失败。已改为分开检查并在冒烟启动前阻断外联。[修复后运行](https://github.com/mumu922/mumudesk-client/actions/runs/49843532871/job/153589161126)上轮记录到编译客户端阶段，基于 `e42441362`，早于密码保存提交。没有当前存档的 Release、安装冒烟通过记录或成品 SHA-256，旧运行当时已超过 20 分钟，缓存命中后的耗时待测。 |

## 问题卡与下一步

### P0-00　地址簿弹窗与核心验收准备（历史基线，最新状态见文首）

- **添加、编辑弹窗截图已确认。** 小窗收紧垂直间距，表单和错误提示可以滚动，取消和保存固定在底部。用 Flutter 正式页面和临时设备数据验证常规 820×580 和 720×500、130% 字号。旧版添加用例复现纵向溢出，修复后两个用例均通过，覆盖键盘焦点、只读设备 ID、密码遮挡，以及校验失败时仍可再次提交或取消。
- **本地验证。** 已按 SHA-256 核验并恢复与当前 FFI 输入匹配的 CI 桥接文件。Flutter 3.24.5 定向测试 20 项通过、4 项 Windows 专用跳过，另有 4 项截图检查和 10 项后端测试通过。转发控件测试覆盖取消、关闭和重新开启，检查每次确认仅重连一次及不同设备隔离。
- **地址簿密码待 Windows 双机验收。** 用测试账号保存设备 A 的密码，退出程序后重开，从地址簿分别发起普通远控和文件传输。验证编辑留空保留、替换后只有新密码可用、删除后本机凭据移除，设备 B 和另一账号不继承 A 的密码。用地址簿请求确认只同步 ID 和备注。可选加密同步已获确认，见文首。
- **注册待部署版联调。** 客户端按 Lux 的契约向 `/api/client/register/send_code` 和 `/api/client/register` 发送 JSON。当时网页后端只声明 `/api/register/...`，本轮已加入客户端路由。本地临时路由别名接入原处理函数，使用临时 SQLite 验证发码 200/600 秒、注册 201、非法邮箱和邀请码 400、频率限制 429、重复注册 409。邮件投递和部署版响应由 Lux 后续提供验收条件。
- **转发待 Windows 双机验收。** 用两个测试设备核对地址簿与工具栏读取同一设备设置。验证取消后当前会话持续，确认开启只重连一次并选中中转，确认关闭只重连一次并恢复 P2P 优先。另用隔离网络制造直连失败，确认自动回退中转并核对画面、键鼠、剪贴板及双向文件哈希。使用全新设备配置确认被控鼠标默认隐藏，工具栏可以显示再关闭。额外核对代理、WebSocket 与登录前显式中转的原生行为。
- **本轮约束。** 本地验证完成后继续保存工作区。测试分支推送、业务服务器联调和安装包验收留到功能开发完成且获得授权后。

### P0-01　恢复直连优先的出厂策略

**固定的是服务器和公钥。** 正常连接先走 P2P，直连失败回退到既定中转。保留按设备主动选用中转的能力。下表按全新 Windows 沐木客户端、未设置用户偏好、使用自建服务时的代码判断。

| 选项 | 当前默认值或入口 | 目标 |
| --- | --- | --- |
| TCP 打洞 | 开 | 保持开，允许修改 |
| UDP 打洞、IPv6 P2P | 沐木客户端均默认开 | 已有明确选择继续生效 |
| 按设备强制中转 | 默认关 | 保持关。验证正常连接打洞失败时才自动回退 |
| WebSocket、代理 | WebSocket 默认关，代理未配置。网络页入口已恢复 | 保留原生权限校验。启用任一项时原生逻辑会要求中转 |
| WebRTC、直接 IP 访问 | 自建服务下 WebRTC 默认关，直接 IP 访问默认关 | 保留原生选项，单独核对入口。直接 IP 访问与 TCP 打洞是两个开关 |
| 语言 | 默认简体中文，已有选择入口 | 保留选择，复查自定义中文文案是否随语言切换 |
| 主题 | [定制入口](flutter/lib/main.dart)强制浅色 | 恢复浅色、深色及跟随系统 |
| 远程会话键盘快捷键 | [无配置时关闭](flutter/lib/models/shortcut_model.dart)，已有配置入口 | 保留总开关和原生绑定 |
| 其他原生能力 | 定制设置含通用、安全、网络、显示、关于。分组面板、自动更新和检查更新受定制项限制 | 对照原生设置逐项核查打印、分组、更新、显示、权限和会话菜单，未完成全量核对 |

[沐木初始化](src/mumudesk.rs)通过 `DEFAULT_LOCAL_SETTINGS` 提供可覆盖的默认值。[网络设置](flutter/lib/desktop/mumudesk/mumudesk_settings.dart)恢复原生代理、传输和直连入口。固定服务器、公钥和深链限制不变。[共用开关](flutter/lib/desktop/mumudesk/mumudesk_relay_switch.dart)用于地址簿和 [远控工具栏](flutter/lib/desktop/widgets/remote_toolbar.dart)。[会话重连](src/ui_session_interface.rs)经 [连接配置](src/client.rs)重读设备偏好，保留登录前显式中转、代理及 WebSocket 约束。未改打洞算法、协议和桥接接口。

### P0-02　账号和地址簿的上线边界

- 账号 API 为 `https://desk.521015.xyz`。仅 Gmail 和 QQ 邮箱。原生注册发送验证码使用 `POST /api/client/register/send_code`，只传 `email`。提交使用 `POST /api/client/register`，只传 `email/code/password/invite_code`。没有网页、人机验证或外链入口。客户端当前按密码 8–128 位、HTTP 2xx 且 JSON 中 `ok` 为真处理成功，错误取 `error`，按 Lux 提供的部署版响应离线核对。发码成功为 200 且含 expires_in=600，注册成功为 201 且含 user，失败取 error。
- 地址簿添加和编辑保留设备 ID、备注名、连接密码。沿用 `POST /api/ab/get` 与 `POST /api/ab` 的 `data` 格式，每台只传 `id`、`alias`，空标签容器用于兼容。设备上报独立处理。
- [凭据索引](flutter/lib/utils/mumudesk_credentials.dart)按账号邮箱或用户名和设备 ID 区分。[Windows 凭据管理器](flutter/lib/native/win32.dart)以当前 Windows 用户、本机持久化方式保存。编辑留空沿用原值，输入新值替换。删除设备成功后尝试移除对应本机凭据。相同 Windows 用户下的其他程序也可能读取这些凭据。若以后同步密码，先提交加密方案并等用户确认。
- [会话入口](flutter/lib/models/model.dart)在新建普通远控或文件传输会话时读取本机凭据，不覆盖显式密码、共享密码或请求批准模式。原有密码记忆、账号登录状态、被控端固定密码及原协议保留。跨设备首次使用需另输连接密码。
- 控制台管理员建号接口 `POST /api/admin/users` 接收 `email/password/is_admin`。仅管理员可调用，校验邮箱域名、密码和重复，重名返回 409。管理员添加用户、首页、原生登录注册、地址簿添加和编辑截图均已确认。后续 UI 继续逐页确认。
- 网页由 Lux 合并部署。只合并 [管理员建号](https://github.com/mumu922/mumudesk-client/commit/00f17235c7876a32b152c063b71ce346f94aae79) 和 [地址簿过滤](https://github.com/mumu922/mumudesk-client/commit/80957368f046635e4fb95d92ca39346b0ed5ef5e) 的 `web/` 增量。仓库基线仍有旧注册和 Turnstile 代码，整目录覆盖会有回退风险。按 Lux 说明，客户端注册免 Turnstile，网页注册保留 Turnstile。线上数据状态以 Lux 为准。不要连接业务服务器、索取密码或自行部署。

### P0-03　Windows 成品与双机验收

1. 先查上表的运行记录和 `windows-smoke.json`，核对构建 SHA。当前存档跳过了 CI。后续对包含 [本机凭据提交](https://github.com/mumu922/mumudesk-client/commit/04f50e784d2f1febd61c1f4bc432f41ee4f7f5a6) 的待验版本使用 [Windows 工作流](.github/workflows/mumudesk-windows.yml)，手动检查先选 `publish=false`。非发布手动构建启用 Rust 和 vcpkg 缓存。发布构建不复用这些缓存。普通 main 推送会进入发布流程。
2. 检查 [离线冒烟](scripts/mumudesk-smoke.ps1) 的便携启动、静默安装、服务自启、版本、固定选项、快捷方式和非法 ID 拒绝。安装版和便携版由同一打包器按文件名选择行为，SHA-256 可以相同。对照 `SHA256SUMS.txt` 校验两份文件，记录总用时。只跑改动相关测试，不跑全量回归。
3. 在获授权的两台 Windows 测试设备上分别验证安装版和便携版。以测试账号核对注册登录、地址簿同步、本机重启后自动带密、改名冲突和重连。分别记录 P2P 与回退中转时的画面、键鼠、双向文件哈希及剪贴板。正式打包汇报只给 Release 链接、SHA-256 和冒烟结果。

### P1　核心跑通后再排期

继续逐页确认地址簿、设置分组及连接流程。核心验收后，向日葵对标按画质与多屏、屏幕墙、手柄与数位板及 USBIP 的顺序推进。SSH/RDP 多协议、摄像头、远程 CMD 和移动游戏键盘保留在待排清单。每项先核对可复用的原生能力和需 Lux 配合的部分。

## 历史验证证据和环境缺口（本轮结果见文首）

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

本次存档包含客户端改动、定向测试与交接文档。后续提交前检查差异、密钥、调试输出和测试数据，不把真实账号、密码或设备标识放进公共日志。
