# MuMuDesk 客户端与服务端历史接口约定（已归档）

> 以下是早期客户端适配记录。账号、分组、密码同步、设备上报和改名的现行接口以 [Lux 联调单](../LUX_INTEGRATION.md) 和当前源码为准。验收范围见 [交接总表](../HANDOVER.md#当前验收总表)。旧部署地址不可用于隔离验收。

客户端固定使用 `https://desk.521015.xyz`。本文件区分客户端已适配的接口、仍需真实账号联调的响应，以及需要服务端配合设计的设备上报认证。没有修改现有服务端。

## 账号与个人地址簿

账号密码只用于 HTTPS 登录请求，登录后的账号接口使用 `Authorization: Bearer <access_token>`。登录本身和公开登录选项查询不要求已有账号 Token。

| 接口 | 客户端请求 | 预期响应 |
| --- | --- | --- |
| `/api/login-options` | POST，JSON `{}` | JSON 数组；没有第三方登录时为 `[]` |
| `/api/login` | POST，JSON，含 `username`、`password`、`id`、`uuid`、`autoLogin`、`type` | 成功返回 `{"type":"access_token","access_token":"…","user":{"name":"…"}}`；失败返回适当 HTTP 状态和 `{"error":"…"}` |
| `/api/currentUser` | POST，Bearer，JSON `id`、`uuid` | 用户对象，至少有 `name`；可含 `display_name`、`avatar`、`status` |
| `/api/logout` | POST，Bearer，JSON `id`、`uuid` | 成功状态；客户端随后清除本地登录状态 |
| `/api/ab/get` | POST，Bearer，JSON `{}` | `{"data":"{\"tags\":[],\"peers\":[]}"}`；`data` 也可直接是 JSON 对象，空地址簿可返回 JSON `null` |
| `/api/ab` | POST，Bearer，JSON `{"data":"…"}` | 成功 HTTP 200，可为空、`null` 或无 `error` 字段的 JSON 对象 |
| `/api/devices/deploy` | 显式设备部署操作才调用，POST，Bearer，JSON `id`、`uuid`、`pk` | `{"result":"OK"}` 或官方协议中的错误结果 |

个人地址簿使用上游 Legacy 模式，保留联系人添加、删除、别名修改、标签修改和同步；不要求实现 `/api/ab/personal`、`/api/ab/settings`、共享地址簿或设备分组接口。服务端继续验证地址簿访问的账号 Token 和所有权。

2026-12-15 的未登录只读检查结果：

- GET `/api/login-options`：HTTP 404，HTML 页面。
- POST `/api/login-options`：HTTP 200，`[]`。
- POST `/api/ab/get`：HTTP 401，`{"error":"Invalid token"}`。
- POST `/api/ab/personal`：HTTP 401，`{"error":"Invalid token"}`；这不能证明带 Token 后是否支持该接口，因此客户端不依赖它。

真实登录、联系人双向同步及退出后的 Token 撤销仍需普通测试账号联调。上述未登录检查不代表这些验收已通过。

## 设备在线状态与远控

设备注册和改 ID 通过 ID 服务器协议进行，与账号 API Token 独立。改 ID 使用 TCP `RegisterPk`，携带当前设备 UUID、旧 ID、新 ID；界面校验 6–16 位、英文字母开头，允许字母、数字、下划线和连字符。`ID_EXISTS`、`INVALID_ID_FORMAT` 等结果显示中文提示。

联系人在线状态保留上游 rendezvous 查询：客户端连接 `124.220.192.148:21115`，发送 `OnlineRequest`，解析 `OnlineResponse` 状态位。该路径不依赖 `/api/heartbeat`；必须在真实设备上下线时核对状态，不能用 API 请求成功代替验证。

## 后台设备心跳与系统信息：需服务端确定独立认证

上游 Windows 后台服务会独立运行于 SYSTEM 账户，包括交互用户未登录的阶段。账号 Token 保存在交互用户配置中，不应复制给 SYSTEM 服务，或作为所有无人值守设备上报的长期凭据。

当前客户端沿用上游设备上报格式：

- POST `/api/sysinfo`：JSON 含 `id`、Base64 编码的 `uuid`、`version`、`hostname`、`os`、`cpu`、`memory` 等。上游成功响应为纯文本 `SYSINFO_UPDATED`；设备不存在为 `ID_NOT_FOUND`。
- POST `/api/heartbeat`：JSON 含 `id`、Base64 编码的 `uuid`、数值版本 `ver`、`modified_at`，有活动连接时附 `conns`。响应为 JSON，可含上游策略字段；没有附加指令时可为 `{}`。

保留的上游后台请求不携带账号 Bearer，也没有设备签名。如果现有服务端对这两个接口强制要求账号 Bearer，后台请求会被拒绝；下方 GUI 适配仅在用户登录期间携带账号 Bearer。当前不能声称控制台设备信息或 API 心跳已经联调通过。核心远控注册和客户端联系人在线查询仍使用独立的 rendezvous 协议，是否正常需分别实测。

建议由服务端为设备接口定义独立认证机制，例如经过验证的设备部署流程下发限定设备、限定接口且可撤销的凭据，或利用已注册设备公钥校验带时间戳、随机数及请求内容摘要的签名，并设计防重放与密钥轮换。待协议明确后由客户端适配。`id`、UUID 和公钥都不是秘密，不能仅因字段匹配就视为强认证；不建议取消认证或直接信任未验证上报。

在双方确认设备接口认证方案前，保留现有上游设备上报路径，不擅自改变服务端认证策略。

## 已审查的改 ID 传输边界

`src/ui_interface.rs` 的 `change_id_shared_` 先用 `hbb_common::is_valid_custom_id` 校验 ID，再用与日常设备注册一致的 `hbb_common::get_uuid()` 获取身份，向实际配置的 ID 服务器发送 `RegisterPk { old_id, id, uuid }`。收到 `OK` 后才通过本机 IPC 保存新 ID；连接失败、服务端拒绝或保存失败不能作为修改成功。`UUID_MISMATCH` 保留为稳定错误码，界面显示“设备身份校验失败，无法修改 ID，请确认当前设备的注册信息”；真实服务端拒绝场景仍需按下方验收步骤核对。

这条改名链路使用 RustDesk 的 TCP 帧协议，当前没有 TLS 或 `secure_tcp` 握手。不能把配置服务器公钥等同于改名 TCP 已加密：公钥还用于其他协议路径中的签名校验和会话密钥协商。官方 [rustdesk-server 1.1.16 的 TCP 实现](https://github.com/rustdesk/rustdesk-server/blob/1.1.16/src/rendezvous_server.rs) 使用直接读取 TCP 帧的方式，原版 TCP `RegisterPk` 返回 `NOT_SUPPORT`；用户服务端 fork 增加的改名逻辑需要沿用其实际约定。

当前客户端 `secure_tcp` 会先等待服务端发来 `KeyExchange`；旧服务端不发送此消息时会超时。不能直接给改名链路加入强制握手并假定仍兼容 1.1.16。若服务端未来增加加密改名通道，需要双方明确握手支持、降级策略及认证规则后再适配。UUID 校验本身不提供传输机密性或防重放保证。

安装版的 ID 卡片目前位于上游“解锁安全设置”权限锁内。需要区分“普通账号可使用改 ID 功能”和“Windows 标准用户无需管理员凭据即可修改系统服务的设备 ID”；后者仍需单独调整界面权限范围，并验证服务端本机 IPC 的访问规则。不能仅凭改名按钮存在宣称标准用户验收通过。

## GUI 登录期间使用 Bearer 上报（已实现，待运行联调）

`flutter/lib/utils/mumudesk_account_reporter.dart` 只在交互用户的 Windows 主窗口进程启用，不把账号 Token 复制给 SYSTEM。此适配覆盖登录后的账号设备关联与信息上报；GUI 退出或 Windows 用户尚未登录时不提供账号上报。后台远控注册仍由原有服务承担，无人值守的 API 上报仍需要独立设备凭据。

入口与限制：

- `flutter/lib/main.dart` 的 `runMainApp` 已在初始化后调用 `refreshCurrentUser`。恢复已有 Token 时，只有 `/api/currentUser` 返回 HTTP 200、成功解析用户信息且当前 Token 未改变，才启动报告循环。只在 Windows 主窗口启用，避免远控子窗口、连接管理窗口重复上报。
- `flutter/lib/common/widgets/login.dart` 在密码或验证码登录成功、`access_token` 持久化完成后启动；OIDC 分支沿用 Rust 侧已经保存的 Token。不能直接挂在 `userName.listen`：用户名更新时 Token 可能尚未保存。
- 现有 `mainGetMyId`、`mainGetUuid`、`mainGetVersion` 和 `versionToNumber` 构造心跳身份与版本字段。请求通过既有 `http_service.post`，携带 JSON Content-Type 和当前交互用户 LocalConfig 中的 Bearer。
- 在已有异步 `mainGetCommon` 中增加 Windows 专用 key `mumudesk-account-sysinfo`，返回 `crate::get_sysinfo().to_string()`；保留原有 FFI 签名，不新增依赖。Dart 调用异步入口，避免在界面线程使用同步入口。

已实现的生命周期：

1. 用户 Token 恢复验证成功、或交互登录 Token 持久化完成后，启动一次串行报告循环；重复启动保持幂等。先尝试系统信息，再发送心跳；本轮请求完成后等待 15 秒才开始下一轮，避免慢请求重叠。失败后不创建并行请求或即时重试。
2. 系统信息使用现有 Rust 结果，加上 `id`、Base64 UUID 和 `version`；首次登录、设备 ID 改变或重新启动 GUI 时重新上报。成功响应按现有 `SYSINFO_UPDATED` 处理，普通失败等待至少 120 秒再尝试系统信息，避免每次心跳重复采集。
3. 心跳使用当前 `id`、Base64 UUID、`ver = versionToNumber(version)` 及本地 `strategy_timestamp`。GUI 未掌握完整后台连接清单时省略可选 `conns`，不要伪造活动连接。此轻量账号上报不另行执行上游 SYSTEM 心跳的策略下发逻辑。
4. 每轮读取 Token，并在每次请求前及响应后核对 Token 仍有效且未改变。Token 为空、退出账号时停止报告；`reset`/`logOut` 取消后续定时任务。已经发出的请求可能完成，其结果不会用于恢复已退出的登录状态。新增上报日志只记录接口名、HTTP 状态或异常类型，不记录请求头、Token 或完整响应。
5. HTTP 401 停止报告并通过现有 `reset(resetOther: true)` 清除登录状态；连接超时和 5xx 不自动清除用户 Token。若服务端返回不同 sysinfo 成功格式或心跳字段，先以一次实际登录响应确认后适配。

回归测试位于 `flutter/test/mumudesk_account_reporter_test.dart`，使用已有桥接替身验证请求 Bearer 与身份字段、串行与重复启动、停止上报、系统信息失败不随每次心跳重试及 HTTP 401 退出。该测试仅在 Windows VM 运行；本机缺少 Flutter SDK 和 CI 生成的桥接文件，尚未执行，不能把测试源码作为通过证据。CI 生成桥接后可运行 `flutter test test/mumudesk_account_reporter_test.dart`。

真实账号的系统信息成功、心跳成功、登出停止及重启恢复仍待手动登录联调。服务端须继续验证 Bearer 所属账号是否有权关联或更新所报设备；不能让任意有效账号通过填写其他设备 ID/UUID 夺取其信息。

## CI 与真实设备的改 ID 验收

协议自动化与 GUI 验收需要分别保留证据。2026-12-15 已从开发机使用两套随机测试身份实际注册，UDP 注册 A、B 均返回 `OK`，TCP A 改名返回 `OK`，B 改为 A 的新 ID 返回 `ID_EXISTS`，B 提交 `1bad` 返回 `INVALID_ID_FORMAT`，B 使用不同 UUID 改名返回 `UUID_MISMATCH`。所有请求只引用此次生成的名称与 UUID，运行日志隐藏身份字段。两条临时注册记录可能持久化，在线状态会在停止发包后过期。以下步骤同时保留 GUI、连接与重启的后续验收要求。

| 步骤 | 操作与断言 | 证据 |
| --- | --- | --- |
| 注册 | 为测试设备 A、B 分别生成不同密钥和 UUID，按正常 UDP 注册路径提交公钥并确认 `OK`；名称限定为此次运行所有 | 运行提交 SHA、runner 镜像、协议结果，日志隐藏 UUID 和测试密码 |
| 成功改名 | A 使用其已登记 UUID，通过 TCP `RegisterPk` 将旧 ID 改为另一个符合正则的测试 ID | `OK`，新 ID 可查询/连接；客户端保存新 ID 并重启后仍使用新 ID |
| 占用 | B 尝试改成 A 的新 ID | `ID_EXISTS`；A 不被替换，B 仍可用原 ID；GUI 显示“该 ID 已被占用” |
| 格式 | 协议测试直接提交数字开头、过短或含非法字符的 ID | `INVALID_ID_FORMAT`，原注册不变；GUI 单独验证提交前中文校验提示 |
| UUID | 对 A 的改名请求使用与登记记录不符的测试 UUID | 服务端拒绝，A 的 ID 不变；拒绝码按 fork 实际实现记录 |
| 在线状态 | 把 A 加入账号地址簿，先保持注册，再停止测试设备并等待服务端过期 | `OnlineRequest/OnlineResponse` 与 GUI 在线/离线状态一致，不能用 API 心跳成功代替 |

协议脚本可以使用仓库既有 rendezvous protobuf 和帧编解码，不能用普通 HTTP 调用冒充。若以测试程序发送协议报文，其通过仅证明协议兼容；必须继续用构建出的 MuMuDesk 安装版实际走改 ID 对话框、持久化、标准用户权限与重启流程，才能完成客户端验收。服务端如没有注销接口，测试记录清理需要事先约定，不能假称停止注册就已删除设备记录。

账号联调同时核对以下响应约定：`/api/currentUser` 当前期望顶层用户对象，而不是 `{"user":{…}}` 包装；地址簿拉取当前接受顶层 `data` 中的字符串或对象，联系人 ID 使用字符串，`tags`/`peers` 为数组。`licensed_devices` 可以缺省或为数值；没有真实响应证据时不猜测其他字段结构。首次手动登录后应按实际响应再决定是否需要新增兼容分支。
