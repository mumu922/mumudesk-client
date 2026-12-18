# 沐木远控 Windows 功能核对

本表记录 Windows 客户端代码和依赖。**「已实现」表示有可调用的代码路径，所有双机、显示和外设项目仍待真机验收。** 云端结果与版本见 [交接记录](HANDOVER.md)。竞品版本、商业版服务和性能指标未做实机对比。

下表中 Dart 路径相对 `flutter/lib/`，Rust 路径相对 `src/`。每行最后一列是需要验收的行为。详细步骤和结果记录见 [Windows 真机验收单](WINDOWS_ACCEPTANCE.md)。

| Windows 功能 | 代码状态 | 入口或实现依据 | Windows 验收要点 |
| --- | --- | --- | --- |
| 远程桌面 | 已实现 | `desktop/mumudesk/mumudesk_connect.dart`、`desktop/pages/remote_page.dart` | 两机授权、画面、键鼠、断线恢复 |
| 双向文件传输 | 收发检查、终态保护和被控端会话内记录已接入，双机待验 | `client/io_loop.rs`、`server/connection.rs`、`ui_cm_interface.rs`、仓库根目录 `libs/base/src/fs.rs` 及 `fs/download.rs`、`models/file_model.dart`、`models/cm_file_model.dart`、`desktop/pages/file_manager_page.dart` 和 `server_page.dart` | 上传与下载逐文件 SHA-256，空文件、同名冲突、跳过、取消、续传、落盘失败及迟到消息 |
| 剪贴板同步 | 已实现 | `common/widgets/toolbar.dart`、`clipboard.rs` | 双向文字、图片和文件，关闭及撤权 |
| 远程 CMD | 已实现 | `models/terminal_model.dart`、`server/terminal_helper.rs` | 授权后打开 CMD，旧端兼容和退出 |
| SSH | 已实现 | `desktop/mumudesk/mumudesk_tunnels.dart` | 调用 Windows OpenSSH，需对端服务和登录授权 |
| RDP | 已实现 | `desktop/pages/port_forward_page.dart`、`port_forward.rs` | 系统远程桌面客户端及对端 RDP 权限 |
| 端口映射 | 已实现 | `desktop/pages/port_forward_page.dart`、`port_forward.rs` | TCP 映射、端口占用、撤销和关闭清理 |
| 屏幕墙 | 已实现 | `desktop/mumudesk/mumudesk_screen_wall.dart`、`client/io_loop.rs` | 同窗口已授权标签只读预览，按窗口、屏幕核对采样。缺图时每屏最多每 5 秒刷新一次，退出停止。需实测切屏和重连 |
| 多屏 | 已实现 | `desktop/widgets/remote_toolbar.dart` 的监视器菜单 | 单屏、全屏幕、分窗口及混合 DPI |
| 画质模式 | 已实现 | `desktop/mumudesk/mumudesk_settings.dart`、`common/widgets/toolbar.dart` | 最佳、均衡、低延迟、自定义及回读 |
| 真彩 | 已实现 | `common/widgets/toolbar.dart`、`server/video_service.rs` | 编解码双方支持时验证 4:4:4 及不兼容回退 |
| 高帧率 | 已实现 | `desktop/mumudesk/mumudesk_game_mode.dart`、`server/video_qos.rs` | 游戏面板按远端能力最高可请求 144 FPS。目标、编码反馈和实际解码帧率分别核对 |
| 游戏模式 | 已实现 | `client/game_mode.rs`、`server/connection/game.rs` | 画质预设、临时帧率、锁帧、壁纸、分辨率、相对鼠标与退出恢复 |
| 黑白极速 | 已实现 | `server/video_service.rs`、`server/video_qos.rs` | 单会话指定屏幕，编码前色度归中。核对编码回执和第二个会话加入后的彩色恢复 |
| HDR | 只读预览 | `client/hdr.rs`、`platform/windows_hdr.cc`、仓库根目录 `libs/scrap/src/dxgi/hdr.rs` | 两端开启 HDR，单屏 scRGB 独立窗口，最高 1280 × 720、10 帧/秒。主窗口、输入和录制沿用 SDR 路径 |
| 远程摄像头 | 已实现 | `desktop/pages/view_camera_page.dart`、`server/video_service.rs` | 摄像头权限、切换和释放 |
| 远程打印 | 已实现 | `desktop/pages/desktop_setting_page.dart`、`models/printer_model.dart`、`server/connection.rs` | 需驱动，打印任务确认、拒绝、输出 |
| 远程声音 | 已实现 | `server/audio_service.rs`、`common/widgets/toolbar.dart` | 播放、静音及设备切换 |
| 固定密码 | 已实现 | `mumudesk/host.rs`、`models/mumudesk_host.dart`、`models/server_model.dart` | 从被控进程区分未设置、预设、本机密码与未响应，设置、清除和重启后回读 |
| 开机自启 | 已实现 | `desktop/mumudesk/mumudesk_service.dart`、`platform/windows.rs` | 比对系统服务状态和启动类型，安装后重启、UAC 取消、手动、停用、便携版 |
| 无人值守 | 已实现 | `desktop/mumudesk/mumudesk_settings.dart` 安全页及原生身份验证 | 有效验证方式、主窗口限制、二次验证、服务、网络和实际授权连接分别核对 |
| 锁屏控制 | 已实现 | `desktop/widgets/remote_toolbar.dart`、`common/widgets/toolbar.dart` | 立即锁定及结束时锁定 |
| 隐私屏和黑屏 | 已实现 | `common/widgets/toolbar.dart`、`privacy_mode/` | 原生隐私模式的许可、兼容性和退出恢复 |
| 录像 | 入口保留，已知假状态，按用户要求跳过 | `client/io_loop.rs` 的 `update_record_state`、`client.rs`、仓库根目录 `libs/scrap/src/common/record.rs` | 开始提示早于首帧写入，失败可能未反馈。未修、未验，不据此判断文件可播放 |
| 截图 | Windows 单屏及合并多屏已接入，待实测 | `common/widgets/toolbar.dart`、`models/model.dart`、`client/screenshot/windows.rs` | 各窗口独立接收 PNG，按屏幕原点拼接。非同步采样，缺屏拒绝保存。确认保存、剪贴板占用、重试和断线清理 |
| 白板标注 | 已实现 | `desktop/mumudesk/mumudesk_whiteboard.dart`、`whiteboard/{client/annotations,windows}.rs` | 标注坐标、图层提交回执、撤销、清屏、撤权和断开清理 |
| 文字聊天 | 已实现 | `desktop/widgets/remote_toolbar.dart`、`models/chat_model.dart` | 双向文字、中文和新消息提示 |
| 语音 | 已实现 | 同一聊天菜单、`server/connection.rs` | 请求、接听、拒绝、切换麦克风、挂断 |
| 快捷键 | 已实现 | `desktop/pages/desktop_keyboard_shortcuts_page.dart`、`models/shortcut_model.dart` | 总开关、改键、冲突及焦点 |
| 虚拟显示器 | 已实现 | `common/widgets/toolbar.dart`、`libs/virtual_display`（仓库根目录） | Windows 显示驱动、增删、调整分辨率及断开 |
| USB/IP | 已实现 | `desktop/mumudesk/mumudesk_usb_host.dart`、`desktop/mumudesk/mumudesk_tunnels.dart` | 需 usbipd-win 和兼容接入驱动，验共享、接入和卸载 |
| 手柄映射 | 已实现 | `common/widgets/game_controls.dart`、`utils/game_keys.dart` | XInput、按键映射、释放和虚拟手柄驱动 |
| 触屏游戏键盘 | Windows 端有入口 | `common/widgets/game_controls.dart`、`desktop/pages/remote_page.dart` | 触摸按键、失焦与按键释放。未覆盖移动端 |
| 数位板 | 已实现 | `models/windows_pen.dart`、`platform/windows_pen.cc` | Windows Ink、压感、侧键、不同 DPI 和失焦 |
| 地址簿 | 已实现 | `models/ab_model.dart`、`models/mumudesk_password_sync.dart` | ID 与备注同步，密码默认本机保存，可选独立口令加密同步 |
| 分组 | 本机及可选云端分组 | `desktop/mumudesk/mumudesk_groups.dart`、`models/mumudesk_group_sync.dart` | 创建、改名、移动、筛选、删除、切回本机、Web 同步、账号隔离及冲突回读 |
| 账号登录 | 已实现 | `desktop/mumudesk/mumudesk_account.dart`、`models/user_model.dart` | 登录、二次验证、登出和过期 |
| 注册 | 已实现 | 同一账号页面和仓库内 `web/backend/mumudesk/api.py` | 发码、邀请码、注册和限流，部署及真实邮件待验 |
| 设备在线状态 | 已实现 | `desktop/mumudesk/mumudesk_account.dart`、`desktop/mumudesk/mumudesk_home_page.dart` | 批量查询、心跳、上线及离线变化 |
| 修改本机 ID | Windows 有入口，隔离 hbbs 1.1.16 返回不支持 | `mumudesk/device_id.rs`、`common/widgets/dialog.dart` | 需 Lux 提供支持 RegisterPk 改名的版本后复核服务回读与首页一致性 |
| 连接记录 | 本机历史与可选单次上传 | `desktop/mumudesk/mumudesk_history.dart`、`mumudesk/history/store.rs`、`web/backend/mumudesk/connections.py` | 本机方向、类型、时间、时长。网页只收手动确认的已结束记录，隐藏网络地址，按账号去重，清除与本机互相独立 |
| 权限管理 | 已实现 | `desktop/mumudesk/mumudesk_settings.dart`、`server/connection.rs` | 模式和单项开关、会话内撤销、只读限制 |
| 强制中转开关 | 已实现 | `desktop/mumudesk/mumudesk_relay_switch.dart`、`ui_session_interface.rs` | 地址簿与会话同一设备偏好，取消和确认重连 |
| 双中转与共享 | 目录、自报流量与 TCP 测速已接入 | `mumudesk/relay.rs`、`client/mumudesk_relay.rs`、`web/backend/relay_meter.py` | 共享需双方选择。试验已验证节点停服后新连接换节点，共享入口双向字节数及撤回。持续桌面切换仍待验 |
| 加密与账号隔离 | 按 ID 连接校验签名和会话加密 | `client.rs`、`server.rs`、`ui_session_interface.rs` | 账号令牌只用于控制台，直接 IP 没有同等的身份保障 |
| 增量更新 | 签名清单、分块复用、空闲安装入口 | `mumudesk/update.rs`、`desktop/mumudesk/mumudesk_update.dart`、`web/backend/prepare_windows_update.py` | 需发布端配置签名。真实原生桥重组历史包且复查命中缓存，未验证活动会话内直接安装 |
| 打洞优先 | 已实现 | `mumudesk.rs`、`client.rs` | 全新配置 TCP、UDP、IPv6 优先，直连失败回退，代理和显式中转例外 |
| 被控鼠标开关 | 已实现 | `models/model.dart`、`common/widgets/toolbar.dart`、`client.rs` | 默认隐藏，检查只看模式、显式显示和多屏跟随 |
