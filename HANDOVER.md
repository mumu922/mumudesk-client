# 沐木远控 Windows 交接

更新于 2026-12-19 北京时间。Windows x64，产品 1.0.0，核心 1.5.5。

**本机真实授权会话 652 已验证首帧、持续绘制、双向文本和图片、会话内双向文件复制及键鼠。统一验收未通过，未制作或发布正式安装版和便携版。**

提交 `725fc1470` 的标题把专项验证写成了补齐双端核心验收，表述有误。[旧交接存档](https://github.com/mumu922/mumudesk-client/blob/725fc147023baa087b90c79c662fd23b7d030f3f/HANDOVER.md) 的交付、构建状态和任务顺序已失效。本页只将实际客户端会话的结果列为本机真实验收。历史失败用于复现，独立验证程序的结果见末尾专项索引。[验收单](WINDOWS_ACCEPTANCE.md) 保留后续完整步骤，[功能表](WINDOWS_FEATURES.md) 只表示源码入口。

## 当前验收总表

| 验收项 | 判断与范围 | 证据、问题和下一步 |
| --- | --- | --- |
| Win11 主控 → VMware Win10 来宾，普通授权、真实首帧与持续绘制 | 已真实通过（本机 VMnet8 会话 652） | 主控收到 peer_info 后 631 ms 绘制首帧，2558 × 1360。8 分 39.334 秒内至少绘制 2190 帧。主控保存第 30、80、992 和 1700 帧。 |
| 双向中文文本、图片、无重复回写 | 已真实通过（同一会话 652） | 双向文字逐字一致，两张图片各 713 个像素匹配。4 次复制合计 8 次序号检查均稳定，观察时间为每次源端 2.2 秒、目标端 3.35 秒。 |
| 双向文件复制粘贴 | 已真实通过（同一会话 652，桌面文件通道） | Win11 → Win10 为 1048599 字节，反向 1572905 字节。双端落盘 SHA-256 分别匹配。独立文件管理窗口和冲突处理另验。 |
| 鼠标移动、左键和键盘输入 | 已真实通过（同一会话 652） | 主控走现有 Flutter 输入处理，来宾测试框收到一次左键和六个按键，回显 mumu72。第 992 帧可见。未测物理鼠标到屏幕刷新的完整延迟。 |
| 独立文件管理窗口、并发复制和断线恢复 | 未通过 | 650 的首轮文件读取阻塞后断线。652 的正常顺序收发未复现。独立窗口尚缺验收，不能用桌面文件通道代替。 |
| 画质与游戏、截图工具、白板、屏幕墙、声音、快捷键、聊天语音、权限撤销、历史、锁屏和隐私屏 | 未通过 | 本轮只做指定的同会话项目。主控绘制截图用于首帧取证，不代表产品截图功能已验。其他功能按验收单另验。 |
| 账号、地址簿、分组和密码同步的完整客户端流程 | 未通过 | 已有隔离后端和独立程序的数据往返。尚缺两端客户端界面、系统凭据存储与使用同步密码建立会话的证据。 |
| 自定义 ID | 未通过 | 隔离 hbbs 的 TCP 改名请求返回 NOT_SUPPORT，服务端阻塞待 Lux，详见下方单独交接项。 |
| CMD、SSH、RDP、端口映射、无人值守、自启及升级时会话连续性 | 未通过 | 尚缺对应授权会话和安装后回读，本轮不扩展测试或执行正式安装。 |
| 物理多屏、摄像头、打印、虚拟屏、USB/IP、手柄、数位板 | 本机测不了 | 来宾枚举到 1 屏、0 摄像头、0 打印机、0 手柄，无 usbipd。需可用的外设、驱动和 Windows Ink 笔。 |
| 不同真实网络打洞率、生产双中转切换 | 本机测不了 | 两端同在 VMnet8 NAT，缺独立外网和 Lux 部署的联调环境。不访问生产节点。 |

## 构建与交付状态

- 仅在本机编译隔离诊断版。基线 `725fc1470` 加本轮 Windows 位图修复。Win11 和 Win10 使用相同原生库、Flutter AOT 和配套 Flutter 3.24.5 引擎。原生开发库编译有 19 条警告。4 个定向组件回归用例均成功，覆盖请求确认、剪贴板许可、图像尺寸与重复颜色掩码。没有启动 GitHub Actions 功能测试或正式打包。
- 本轮未提交的鼠标反馈功能已单独保存并移出测试工作树。诊断日志、测试操作和截图触发代码只在隔离副本。正式客户端不含这些测试入口。上一版 [Windows #27](https://github.com/mumu922/mumudesk-client/actions/runs/50278979618) 仅对应历史提交 `5566891ac`，不能替代本次验收。
- 原生桌面测试使用 Win11 独立窗口站，来宾已做快照 `MuMuDesk-before-20261218-01a284f5`。不抢宿主前台，不关闭 JI，不修改宿主原有远控配置。不接入生产，不发真实邮件。自动审批曾拒绝包含静默安装、固定密码和完整 ID 回传的组合脚本，未执行。使用蓝色普通“接受”，未提权、未放行防火墙弹窗。
- 暂停新功能。录像跳过，HDR 仅预览。4 GiB 边界、极端断线和剪贴板格式对照后置。只有完整统一验收满足要求后才制作正式安装版和便携版。

**清理未通过（宿主机）**。源码修复与真实会话证据对应 `4996ab353`。来宾测试版、临时配置和测试目录已移除，保留启动前的快照。宿主测试进程和测试监听端口复核均为 0。自动审批以 “blocked by policy” 拒绝整目录清理与随后限定到本次生成文件的清理。宿主临时测试目录约 25.8 GiB，仍含隔离测试密钥、临时账号库、构建缓存与诊断包，另有两个独立的测试配置目录。清理需在允许删除这些测试文件的环境中进行。不要复用其中的密钥或运行其中的诊断版，不要分发临时目录。测试材料未提交，Lux 源码包也不含这些文件。

本次代码回归面限于 Windows 剪贴板。Cargo.toml 和 Cargo.lock 直接引用锁文件内已有的 clipboard-win 5.4.0。src/clipboard.rs 在读取有效内容后调用 [位图处理](src/clipboard/windows_bitmap.rs)，只对沐木 Windows 客户端的重复颜色掩码布局重建像素。重新读取前核对剪贴板序号，避免把另一轮的图片混入本次复制。没有修改授权、采集、渲染、输入或文件传输的生产逻辑。诊断副本里的阶段日志、只针对测试框的固定输入及截图操作不随产品交付。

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

## 历史复现与修复依据（不作为当前状态）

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

**未通过（服务端阻塞）**。隔离 RustDesk Server OSS 1.1.16 在 TCP 36116 收到含合成新旧 ID 和测试 UUID 的 RegisterPk，回包 `82 01 02 08 06`，即 RegisterPkResponse.result=6（NOT_SUPPORT）。数据库 ID 集合未变。本地服务源码的 TCP RegisterPk 分支固定返回该值。

- Lux 需要提供支持 TCP RegisterPk 改名的兼容 hbbs，校验设备归属、ID 格式、冲突和限频，成功后使旧 ID 失效并让新 ID 可重新注册。需提供隔离服务版本与脱敏回执。不要求提供生产密钥或更改生产配置。
- 客户端已有 [check_id 与 change_id_shared_](src/ui_interface.rs) 和 [服务回读](src/mumudesk/device_id.rs)。NOT_SUPPORT 映射为 server_not_support，只有本地服务回读目标 ID 后才确认保存。详见 [Lux 联调单](LUX_INTEGRATION.md)。源码已准备，未确认 Lux 收件或部署。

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

三条 Node 20 注解分别来自桥接 checkout、窗口辅助程序 setup-msbuild、Windows checkout 与 LLVM 安装。前两种动作已分别固定 Node 24 的 v7.0.1 和 v3。LLVM 安装动作正式版仍用 Node 20，改为 PowerShell 下载官方 LLVM 15.0.6，按 WinGet 清单核验 SHA-256 后解压。

一条 libyuv 注解。#22 日志显示选择 clang-cl 和 x86_64-pc-windows-msvc。[RustDesk 上游配方](https://github.com/rustdesk/rustdesk/blob/master/res/vcpkg/libyuv/portfile.cmake) 对 MSVC 桌面目标强制 clang-cl，末尾却重新读取默认工具链。[微软上游配方](https://github.com/microsoft/vcpkg/blob/master/ports/libyuv/portfile.cmake) 将 MSVC 提示附在 usage。当前改用实际 CMake C++ 编译器记录，未切换成功则报错，保留真实 MSVC 分支的告警。

四条 vcpkg 替换警告由 #22 调用栈及固定版本配方定位。[重跑日志](https://github.com/mumu922/mumudesk-client/actions/runs/50129233260/job/154572475129) 记录了替换前的 Libs，仅在目标存在时替换。缓存恢复 13 个包。libyuv 的 Release 和 Debug 均实际使用 VS 2022 自带的 clang-cl 19.1.5，目标 x86_64-pc-windows-msvc。独立安装的 LLVM 15.0.6 不是这两个配置所选的编译器。MSVC 告警误报，未做帧率或 SIMD 性能实测。

| 文件（相对各自包目录） | #22 配方行 | 意图与未生效原因 |
| --- | --- | --- |
| AOM `lib/pkgconfig/aom.pc` | aom/portfile.cmake 62 | Release 去除 Windows 无需的独立数学库。实际只有 -L 和 -laom，无 -lm。 |
| AOM `debug/lib/pkgconfig/aom.pc` | aom/portfile.cmake 64 | Debug 去除独立数学库，实际只有 -L 和 -laom，无 -lm。 |
| FFmpeg `lib/pkgconfig/libavutil.pc` | ffmpeg/portfile.cmake 540 | Release 去掉重复的 Cygwin -libpath。实际为规范的 Windows 路径 -libpath:C:/vcpkg/installed/x64-windows-static/lib，没有 pkgconfig/../../lib 分量。 |
| FFmpeg `debug/lib/pkgconfig/libavutil.pc` | ffmpeg/portfile.cmake 540 | Debug 去掉重复的调试库路径，实际为 -libpath:C:/vcpkg/installed/x64-windows-static/debug/lib，没有 pkgconfig/../../lib 分量。 |
