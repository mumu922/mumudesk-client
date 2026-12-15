# MuMuDesk 验收记录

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
