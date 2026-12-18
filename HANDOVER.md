# 沐木远控 Windows 交接

更新于 2026-12-19 北京时间。Windows x64，产品 1.0.0，核心 1.5.5。

**统一验收未通过。桌面授权未得到确认，Win11 主控收到 0 帧，尚无远程画面截图。正式安装版和便携版未打包、未发布。**

提交 `725fc1470` 的标题把专项验证写成了补齐双端核心验收，表述有误。此处更正。早期流水记录已从本页移除，可在 [旧交接存档](https://github.com/mumu922/mumudesk-client/blob/725fc147023baa087b90c79c662fd23b7d030f3f/HANDOVER.md) 查阅。存档内的“当前交付”、旧任务状态、构建计数和待办顺序全部失效。以本页总表与 [验收单](WINDOWS_ACCEPTANCE.md) 为准。[功能表](WINDOWS_FEATURES.md) 只表示源码入口。

## 当前验收总表

| 验收项 | 判断与范围 | 证据、问题和下一步 |
| --- | --- | --- |
| Win11 主控 → VMware Win10 被控，真实桌面 | 未通过 | 主控 `desk.events` 依次为临时账号登录、`secure=true direct=true`、`prompt=wait-remote-accept-nook`、`prompt=error`、`frames=0`。没有收到 `peer_info`。来宾显示过“接受”按钮，未取得点击、CM 授权或首帧证据。错误具体原因尚未闭环。先抓两端同一轮事件、错误正文与时间线。 |
| 同一授权会话的文本、图片、双向文件、键鼠 | 未通过 | 上一步未建立可操作桌面。首帧与持续出帧确认后保留同一会话复测，记录文本与像素、回写次数、逐文件哈希和键鼠回显。 |
| 桌面内多屏、画质与游戏、鼠标延迟、截图、白板、屏幕墙、声音、快捷键、聊天语音、权限、历史、锁屏和隐私屏 | 未通过 | 缺授权桌面及实际操作证据。协议验证、测试图、旧构建回环不计入。 |
| CMD、SSH、RDP、端口映射、无人值守、开机自启 | 本机测不了 | 缺相应的已授权会话、系统服务及可重启安装环境。未使用用户登录密码。 |
| 摄像头、打印、虚拟屏、USB/IP、手柄、数位板 | 本机测不了 | 来宾枚举到 1 屏、0 摄像头、0 打印机、0 手柄，无 usbipd。缺虚拟显示驱动验收、可用外设和 Windows Ink 笔。 |
| 账号、地址簿、分组和密码同步的完整客户端流程 | 未通过 | 仅有隔离后端和独立验证程序的数据往返，尚缺两端客户端界面、凭据存储与使用同步密码连接的证据。 |
| 自定义 ID | 未通过 | 本地 hbbs 明确返回 NOT_SUPPORT，见下方 Lux 交接项。 |
| 不同真实网络打洞率、生产双中转切换 | 本机测不了 | Win11 与 Win10 同在 VMnet8 NAT。需异地网络和 Lux 的隔离联调。不得连接生产节点。 |
| 增量更新及安装后会话连续性 | 未通过 | 仅完成本机验签和包重组，未做真实活动会话中的升级与回读。 |

## 构建与交付状态

- 当前仅有隔离开发构建。已推代码基线 `725fc1470` 的 Windows 原生库、Flutter AOT 具备本机编译记录。此后未提交的鼠标反馈改动已暂停，不并入桌面诊断提交。其 Rust 开发库编译日志结束于 Finished dev，19 条编译警告。后续原生测试和 AOT 作业未取得完成回执，不推断成功。
- [Windows #27](https://github.com/mumu922/mumudesk-client/actions/runs/50278979618) 是 `5566891ac` 的历史构建，未发布，不代表本次工作树。不得把旧安装检查或 GitHub 注解数作为当前验收。当前已停止 GitHub Actions 功能测试。只在统一验收满足后正式打包。
- 本次只使用独立目录、非交互窗口站和测试网络。来宾操作前已有快照 `MuMuDesk-before-20261218-01a284f5`。禁止抢占宿主前台、关闭 JI、修改宿主现有远控配置、接入生产或发送真实邮件。自动审批曾拒绝包含静默安装、固定密码和完整 ID 回传的组合脚本，未执行。保留正常来宾确认。
- 录像跳过，HDR 仅预览。4 GiB 边界、极端断线续传、剪贴板标记和读取顺序实验后置。不扩展新功能。

## 真实桌面问题卡

1. **连接与授权弹窗**。区分账号登录、加密握手与来宾桌面授权。关联请求时刻、弹窗出现、普通接受按钮操作、允许或拒绝结果及 CM 到被控服务的授权消息。不记录口令、令牌、完整 ID 或个人桌面内容。
2. **会话与画面**。确认服务端授权、登录回执、显示器订阅、采集首帧与发送、主控收包、解码、渲染和后续帧数。主控旧日志另有纹理插件未找到，尚未证明与 0 帧有关。未到达的环节保持未验证。
3. **判定标准**。只接受同一真实授权会话的计数和主控实际画面截图。另记持续时间、分辨率、去敏截图摘要与对应来宾内容。没有这些证据就维持未通过。
4. **同一会话复测**。保留桌面会话，核对双向文字及图片无重复回写、文件收发完成和键鼠实际响应。若文件窗口另建子连接，单列其授权与关联关系，不把其他进程的独立结果当作桌面会话操作。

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
