# MuMuDesk 客户端与服务端接口约定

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

## 设备心跳与系统信息：需服务端确定独立认证

上游 Windows 后台服务会独立运行于 SYSTEM 账户，包括交互用户未登录的阶段。账号 Token 保存在交互用户配置中，不应复制给 SYSTEM 服务，或作为所有无人值守设备上报的长期凭据。

当前客户端沿用上游设备上报格式：

- POST `/api/sysinfo`：JSON 含 `id`、Base64 编码的 `uuid`、`version`、`hostname`、`os`、`cpu`、`memory` 等。上游成功响应为纯文本 `SYSINFO_UPDATED`；设备不存在为 `ID_NOT_FOUND`。
- POST `/api/heartbeat`：JSON 含 `id`、Base64 编码的 `uuid`、数值版本 `ver`、`modified_at`，有活动连接时附 `conns`。响应为 JSON，可含上游策略字段；没有附加指令时可为 `{}`。

当前上游请求不携带账号 Bearer，也没有设备签名。如果现有服务端对这两个接口强制要求账号 Bearer，两者会被拒绝；此时不能声称控制台设备信息或 API 心跳已经联调通过。核心远控注册和客户端联系人在线查询仍使用独立的 rendezvous 协议，是否正常需分别实测。

建议由服务端为设备接口定义独立认证机制，例如经过验证的设备部署流程下发限定设备、限定接口且可撤销的凭据，或利用已注册设备公钥校验带时间戳、随机数及请求内容摘要的签名，并设计防重放与密钥轮换。待协议明确后由客户端适配。`id`、UUID 和公钥都不是秘密，不能仅因字段匹配就视为强认证；不建议取消认证或直接信任未验证上报。

在双方确认设备接口认证方案前，保留现有上游设备上报路径，不擅自改变服务端认证策略。
