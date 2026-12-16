# 沐木远控 Windows 功能核对

以用户列出的 Windows 项目为核对范围。开发前基线为 `main` 的 `8a1973f4e`，逐项查看了入口、代码路径和依赖。表中的「已实现」表示存在可调用的代码路径。「部分」表示还缺表中列明的操作。「未实现」表示找不到对应功能。**基线各项均未完成当前版本 Windows 双机验收**。已有的历史用例见 [交接记录](HANDOVER.md)。竞品版本、商业版服务和性能指标未做实机对比。

下表中 Dart 路径相对 `flutter/lib/`，Rust 路径相对 `src/`。每行最后一列是需要验收的行为。

| Windows 功能 | 开发前 | 入口或实现依据 | Windows 验收要点 |
| --- | --- | --- | --- |
| 远程桌面 | 已实现 | `desktop/mumudesk/mumudesk_connect.dart`、`desktop/pages/remote_page.dart` | 两机授权、画面、键鼠、断线恢复 |
| 文件传输 | 已实现 | `desktop/pages/file_manager_page.dart`、`client/io_loop.rs` | 双向传输、目录、暂停与文件哈希 |
| 剪贴板同步 | 已实现 | `common/widgets/toolbar.dart`、`clipboard.rs` | 双向文字、图片和文件，关闭及撤权 |
| 远程 CMD | 已实现 | `models/terminal_model.dart`、`server/terminal_helper.rs` | 授权后打开 CMD，旧端兼容和退出 |
| SSH | 已实现 | `desktop/mumudesk/mumudesk_tunnels.dart` | 调用 Windows OpenSSH，需对端服务和登录授权 |
| RDP | 已实现 | `desktop/pages/port_forward_page.dart`、`port_forward.rs` | 系统远程桌面客户端及对端 RDP 权限 |
| 端口映射 | 已实现 | `desktop/pages/port_forward_page.dart`、`port_forward.rs` | TCP 映射、端口占用、撤销和关闭清理 |
| 屏幕墙 | 已实现 | `desktop/mumudesk/mumudesk_screen_wall.dart` | 同窗口已连接标签的只读预览、布局、切换与失焦 |
| 多屏 | 已实现 | `desktop/widgets/remote_toolbar.dart` 的监视器菜单 | 单屏、全屏幕、分窗口及混合 DPI |
| 画质模式 | 已实现 | `desktop/mumudesk/mumudesk_settings.dart`、`common/widgets/toolbar.dart` | 最佳、均衡、低延迟、自定义及回读 |
| 真彩 | 已实现 | `common/widgets/toolbar.dart`、`server/video_service.rs` | 编解码双方支持时验证 4:4:4 及不兼容回退 |
| 高帧率 | 已实现 | `common/widgets/setting_widgets.dart`、`server/video_qos.rs` | 自定义上限为 120 FPS，实测帧率受硬件、网络和并发影响 |
| 游戏模式 | 部分 | 已有相对鼠标、手柄、屏幕键盘和自定义帧率，缺统一游戏预设 | 切换预设，验证帧率、输入捕获和恢复 |
| 远程摄像头 | 已实现 | `desktop/pages/view_camera_page.dart`、`server/video_service.rs` | 摄像头权限、切换和释放 |
| 远程打印 | 已实现 | `desktop/pages/desktop_setting_page.dart`、`models/printer_model.dart`、`server/connection.rs` | 需驱动，打印任务确认、拒绝、输出 |
| 远程声音 | 已实现 | `server/audio_service.rs`、`common/widgets/toolbar.dart` | 播放、静音及设备切换 |
| 开机自启 | 已实现 | `platform/windows.rs` 的 Windows 自动启动服务、设置中本机服务 | 安装后重启及手动停用，便携版另验 |
| 无人值守 | 已实现 | `desktop/mumudesk/mumudesk_settings.dart` 安全页及原生身份验证 | 仅在所有者已配置访问授权时验证，含撤权 |
| 锁屏控制 | 已实现 | `desktop/widgets/remote_toolbar.dart`、`common/widgets/toolbar.dart` | 立即锁定及结束时锁定 |
| 隐私屏和黑屏 | 已实现 | `common/widgets/toolbar.dart`、`privacy_mode/` | 原生隐私模式的许可、兼容性和退出恢复 |
| 录像 | 已实现 | `desktop/widgets/remote_toolbar.dart` 的录制菜单 | 允许录制、停止、播放和撤权 |
| 截图 | 已实现 | `common/widgets/toolbar.dart`、`client/io_loop.rs` | 单屏保存与复制，原生合并多屏限制 |
| 白板标注 | 未实现 | `whiteboard/mod.rs` 只有光标、清除和退出事件，缺画笔输入和笔迹 | 标注坐标、双方可见、撤销、清空及退出 |
| 文字聊天 | 已实现 | `desktop/widgets/remote_toolbar.dart`、`models/chat_model.dart` | 双向文字、中文和新消息提示 |
| 语音 | 已实现 | 同一聊天菜单、`server/connection.rs` | 请求、接听、拒绝、切换麦克风、挂断 |
| 快捷键 | 已实现 | `desktop/pages/desktop_keyboard_shortcuts_page.dart`、`models/shortcut_model.dart` | 总开关、改键、冲突及焦点 |
| 虚拟显示器 | 已实现 | `common/widgets/toolbar.dart`、`libs/virtual_display`（仓库根目录） | Windows 显示驱动、增删、调整分辨率及断开 |
| USB/IP | 已实现 | `desktop/mumudesk/mumudesk_usb_host.dart`、`desktop/mumudesk/mumudesk_tunnels.dart` | 需 usbipd-win 和兼容接入驱动，验共享、接入和卸载 |
| 手柄映射 | 已实现 | `common/widgets/game_controls.dart`、`utils/game_keys.dart` | XInput、按键映射、释放和虚拟手柄驱动 |
| 数位板 | 已实现 | `models/windows_pen.dart`、`platform/windows_pen.cc` | Windows Ink、压感、侧键、不同 DPI 和失焦 |
| 地址簿 | 已实现 | `models/ab_model.dart`、`models/mumudesk_password_sync.dart` | ID 与备注同步，密码默认本机保存，可选独立口令加密同步 |
| 分组 | 部分 | `models/group_model.dart` 依赖服务端可访问设备接口，定制地址簿缺可管理的个人分组 | 创建、改名、移动、筛选、删除分组及账号隔离 |
| 账号登录 | 已实现 | `desktop/mumudesk/mumudesk_account.dart`、`models/user_model.dart` | 登录、二次验证、登出和过期 |
| 注册 | 已实现 | 同一账号页面和仓库内 `web/backend/mumudesk/api.py` | 发码、邀请码、注册和限流，部署及真实邮件待验 |
| 设备在线状态 | 已实现 | `desktop/mumudesk/mumudesk_account.dart`、`desktop/mumudesk/mumudesk_home_page.dart` | 批量查询、心跳、上线及离线变化 |
| 连接记录 | 部分 | `models/peer_tab_model.dart` 已有最近设备，缺按次查看的本机历史 | 成功会话方向、类型、时间、时长、断开、清除 |
| 权限管理 | 已实现 | `desktop/mumudesk/mumudesk_settings.dart`、`server/connection.rs` | 模式和单项开关、会话内撤销、只读限制 |
| 强制中转开关 | 已实现 | `desktop/mumudesk/mumudesk_relay_switch.dart`、`ui_session_interface.rs` | 地址簿与会话同一设备偏好，取消和确认重连 |
| 打洞优先 | 已实现 | `mumudesk.rs`、`client.rs` | 全新配置 TCP、UDP、IPv6 优先，直连失败回退，代理和显式中转例外 |
| 被控鼠标开关 | 已实现 | `models/model.dart`、`common/widgets/toolbar.dart`、`client.rs` | 默认隐藏，检查只看模式、显式显示和多屏跟随 |
