# 沐木远控 Windows · Lux 联调单

本单按仓库源码核对。Lux 负责隔离服务部署、联调与回滚。本轮不访问生产、不发真实邮件。实际部署版本、数据库结构、hbbs 和 hbbr 版本均待 Lux 回填。仓库包含控制台和账号服务，hbbs、hbbr 需另行提供。

## 交付与隔离

### 本轮新增的联调项

- 客户端包可配置 `MUMUDESK_SECONDARY_RELAY`，值为第二个官方 IPv4 地址和端口。内置主节点始终保留，第二个官方节点优先采用 HTTPS 目录，在目录不可用时采用打包参数。未配置时，目录故障期间只有内置主节点。隔离客户端只接纳私网测试节点，生产包拒绝私网目录项。不要在测试构建中使用生产地址。
- Windows 会话连接不再将账号 Bearer 附加到打洞、申请中转或保活消息。普通账号登录使用 HTTPS，远控认证独立进行。切换控制权时要求加密信令，旧 hbbs 不满足时须明确拒绝。Lux 须单独核对是否存在依赖旧账号令牌的定制授权逻辑。
- 新增 `GET /api/console/connections`、同路径 POST 与 DELETE，均需账号授权。POST 提交 `records` 数组，限 1 至 200 条。每条仅允许 32 位十六进制记录编号 key、设备末四位或空串 tail、类型 kind、被控布尔值 incoming、可空布尔值 direct、开始时间 started（毫秒）、已结束时长 seconds。每账号按编号去重保留最近 200 条，响应回读记录。DELETE 仅清空当前账号的网页副本，未在客户端开启自动上报。代理需放行 `/connections` 单页路由，后端启动创建 `connection_history` 表。客户端本机历史按 Windows 用户保留，上传前须核对记录归属。

共享中转升级须同时更新账号后端与计量程序。启动时 init_db 为旧 relay_nodes 表补充可空的 hbbr_reachable。计量程序每 20 秒探测同机 hbbr 数据端口，上报布尔值 hbbr_reachable 与累计 transferred。无探测结果的旧上报仍可记账，节点退出目录。只有已核准、账号启用、最近 90 秒上报且 TCP 可达的共享节点可供选择。控制台区分未检测、上报过期、可连接和连接失败。该值来自节点本机，公网连通和加密配对仍由客户端核实。客户端目录缓存最长 30 秒。

1. 隔离环境通过 MUMUDESK_OFFICIAL_RELAYS 填入最多两个逗号分隔的 IPv4:端口，GET /api/relay/nodes 返回 nodes 数组，每项含 endpoint、shared。客户端保留内置首选地址，目录缓存 30 秒。Lux 需验证两端目录一致、hbbs 允许指定中继、各 hbbr 接受同一测试公钥。分开记录直连、强制中转、首节点停服重连和会话中途断开。生产腾讯与华为节点由 Lux 另行联调。
2. 贡献者在 /api/console/relays 登记、撤回，管理员在 /api/admin/relays 审批或暂停。只向节点维护者提供一次性显示的上报凭证。用环境变量 MUMUDESK_REPORT_TOKEN 注入 [计量进程](web/backend/relay_meter.py)，配置 --bind、--port、--hbbr-port、--console、--node、--state。仅公开计量入口，限制后端 hbbr 端口，禁止使用回环管理口。上报 POST /api/relay/nodes/{id}/usage 采用累计 transferred 字节，计量文件须持久化。审批通过且 90 秒内上报才进目录，客户端默认关闭共享。自报下行量不能用于结算，仍缺独立审计、滥用限流和每会话流量归属。撤回不强制切断已有 TCP 连接。
3. 更新需离线 Ed25519 签名。构建配置 MUMUDESK_UPDATE_PUBLIC_KEY 和递增 MUMUDESK_BUILD_NUMBER。用 [制包工具](web/backend/prepare_windows_update.py) 传入新包、--previous 旧包、--key 离线密钥路径、--build 新构建号、--output 发布目录。仅将公开清单和分块部署到 MUMUDESK_UPDATE_DIR。核对 /api/updates/windows/manifest.json 和分块路由。测试夹具用历史 #26 至 #27 包重组，完整 26793984 字节，差量 18394109 字节。活动会话只允许准备更新，实际空闲安装、签名密钥轮换与回退恢复仍需联调。请勿将私钥放入源码、站点或客户端。

- 交付同一提交的 [Web 前端](web/frontend)、[账号后端](web/backend) 和 [回环测试](web/backend/tests/test_api.py)。在 `web/backend` 执行 `python -B -m unittest discover -s tests -v`。测试使用回环、临时 SQLite 和邮件替身。部署参数见 [Web 说明](web/README.md) 和 [config.py](web/backend/mumudesk/config.py)。
- Windows 的注册服务器、中转、公钥和 HTTPS 地址由 [src/mumudesk.rs](src/mumudesk.rs) 固定。双机联调前先封禁生产出口。使用隔离测试构建与匹配的测试密钥、有效证书和测试路由。若更换域名，须同步核对 [HTTP 校验](flutter/lib/utils/http_service.dart)、[地址簿模式](flutter/lib/models/ab_model.dart) 和 [冒烟脚本](scripts/mumudesk-smoke.ps1) 中的部署判断。禁止关闭证书校验、复制生产私钥或将测试构建用于发布。
- Web 和 API 同源，由 HTTPS 反代到本机服务。覆盖外部传入的 `X-Forwarded-For`，后端读取首段 IP 限流。透传 `Authorization`、`If-Match`、`ETag`、原状态码和响应体。禁缓存账号数据。隔离库只放合成账号，SMTP 仅投递至本地捕获器，禁用外发。关闭开发模式，密钥和凭据留在部署环境。

## 已有 HTTP 契约

以 [API 路由及处理器](web/backend/mumudesk/api.py)、[控制台请求](web/frontend/js/app.js) 和 [请求封装](web/frontend/js/api.js) 为准。下表路径均以 `/api/` 开头。登录后使用 Bearer，管理员接口另验角色。

| 功能 | 方法与路径 | 联调验收 |
| --- | --- | --- |
| 基线 | GET `health`、`config` | 健康检查返回 `ok=true`。核对域名白名单 Gmail、QQ、验证码 TTL 600 秒、开发模式关闭及 Web 验证配置。 |
| Windows 注册 | POST `client/register/send_code`、`client/register` | 前者仅传 `email`，200 返回 `ok=true, expires_in=600`。后者严格传 `email, code, password, invite_code`，201 返回 `ok=true, user`。失败读 `error`。核对 [注册页](flutter/lib/desktop/mumudesk/mumudesk_account.dart)。 |
| Web 注册 | POST `register/send_code`、`register` | Web 保留可配置 Turnstile 分支。与原生端共用冷却，验证码按用途隔离。验过期、次数上限及并发使用最后一份邀请额度。 |
| 会话 | POST `login-options`、`login`、`currentUser`、`logout` | 选项为 `[]`。账号登录 `type=account`，成功返回 `type=access_token, access_token, user`。当前用户直接返回用户对象。验退出、失效 401、禁用 403 和普通拒绝，网络错误不等同退登。见 [user_model.dart](flutter/lib/models/user_model.dart)。 |
| 设备 | POST `sysinfo`、`heartbeat`，GET `console/devices` | [Windows 上报](flutter/lib/utils/mumudesk_account_reporter.dart) 带登录态和 `id, uuid`，系统信息回纯文本 `SYSINFO_UPDATED`，心跳回 JSON 对象。改 ID 后核对新旧两条记录的上报时间。旧 ID 停止上报超过 60 秒后，前台在下一次刷新显示「上报超时」。UUID 可能重复，不能据此合并设备。远控可达性另测。 |
| 显式部署 | POST `devices/deploy` | 仓库后端没有 hbbs 部署确认能力。未登录返回 401，登录后返回 `result=NOT_ENABLED`，不写设备。若 Lux 的 hbbs 强制显式部署，须先对齐部署授权、设备公钥和 ID 归属回执，不能让控制台代报成功。常规自定义 ID 继续走 RegisterPk。 |
| 地址簿 | POST `ab/get`、`ab` | 空簿返回 JSON null，也须带 ETag。非空 `data` 为 JSON 字符串，只保存设备 ID、备注。读后用原 ETag 作 If-Match 写入。Web 和 Windows 各读一次，再先后改同条，后写收到 412，应刷新再操作。旧端省略 If-Match 仍可覆盖，需同步更新前端。 |
| 个人分组 | POST `ab/groups/get`、`ab/groups` | 读取传 `{}`，初始返回 `{"revision":0,"groups":{}}`。写入传当前整数版本及分组名到设备 ID 字符串数组的映射。成功返回 200、版本加一及完整内容。过期或地址簿已移除该设备返回 409，重复归属和非法名称返回 400。设备删除同时清除归属，空组保留。 |
| 密码库 | POST `ab/vault/get`、`ab/vault` | [同步实现](flutter/lib/models/mumudesk_password_sync.dart) 独立解锁。空库 `revision, vault` 均为 null。写入携带原 revision 及密文库 `version=1, salt, check, entries`。回读新版本，旧版本冲突 409。跨账号不可见，移除地址簿设备同时清密文。不得记录解锁口令和明文密码。 |
| 个人与管理 | POST `account/profile`、`account/password`，GET `account/invite_codes`。管理员 GET/POST `admin/users`、`admin/invite_codes`，GET `admin/devices` | 管理员 POST `admin/users/{id}/{status,password,admin}`、`admin/invite_codes/{code}/disable`，DELETE `admin/invite_codes/{code}`。验普通用户被拒、账号禁用后旧会话失效。 |

### 同账号设备入簿

1. 在两台隔离 Windows 上用同一个普通测试账号登录，保持地址簿为空。对照 Web 和[账号页设备列表](flutter/lib/desktop/mumudesk/mumudesk_account_devices.dart)。Windows 仅列出本机和地址簿以外的设备，按 ID 区分，上次上报时间取 last_seen（Unix 秒）。即便 UUID 相同也要保留不同 ID。
2. 选择「加入地址簿」，取消后另一会话仍应读到空簿。再次选择并保存，检查 If-Match 和回执 ETag。在另一会话刷新地址簿，确认设备只出现一次，原窗口的候选列表已去重。测试见[账号窗口用例](flutter/test/account_password_login_test.dart)。
3. 网络故障时手动刷新，检查候选列表显示读取失败，已登录账号和原地址簿保留。切换账号后再返回旧请求的结果，检查旧设备没有出现。远控在线状态和能否建立连接要分别验收。

## 自定义 ID（未通过，服务端阻塞待 Lux）

2026-12-19 05:07:36 北京时间，在 VMnet8 的隔离 TCP 36116 复测 RustDesk Server OSS 1.1.16。用合成新旧 ID 和一次性 UUID 发送 `RegisterPk`。应答体 `82 01 02 08 06` 解码为 `RegisterPkResponse.result=6`（NOT_SUPPORT）。前后设备 ID 集合一致。隔离版 `src/rendezvous_server.rs` 的 TCP RegisterPk 分支固定返回此值。此结果不推断生产环境行为。

复核时将隔离服务的 TCP 分支与本地保存的 OSS 1.1.16 源码包逐行比对。两份 `src/rendezvous_server.rs` 第 548–556 行相同，收到任意 TCP RegisterPk 即返回 NOT_SUPPORT。原包中该源文件的 SHA-256 为 `f73608ebdf5bc35fbc77dadb4abe970df6fd63e0a6aa81e9c7bfaf07365271d4`。UDP 注册成功不能证明这个 TCP 接口支持改名。

| 应答字节 | 按本仓库 rendezvous.proto 解读 |
| --- | --- |
| `82 01` | 外层字段 16，类型 2，对应 register_pk_response |
| `02` | 内层消息长度为 2 字节 |
| `08 06` | 字段 1 的枚举值为 6，对应 NOT_SUPPORT |

2026-12-15 的自建服务历史记录曾出现 OK、ID_EXISTS、INVALID_ID_FORMAT 和 UUID_MISMATCH。当时的服务版本和改动尚未确认。请 Lux 优先核对当时的 hbbs 版本与补丁，在隔离环境重现。交接包根目录的 `hbbs-id-response.json` 仅包含本轮 OSS 回包及前后比对结果。

| 交接范围 | 所需动作 |
| --- | --- |
| Lux 提供服务 | 在隔离 hbbs 支持 [RendezvousMessage](libs/hbb_common/protos/rendezvous.proto) 的 TCP 改名。请求为 RegisterPk，含 old_id、id 和 uuid。应答为 RegisterPkResponse。必须独立验证设备所有权，不能只凭自报的 UUID 改名。如果现有部署还需签名挑战，请先回传扩展契约。无需新增账号 HTTP 改名接口。 |
| 回执与一致性 | 支持 OK、UUID_MISMATCH、ID_EXISTS、TOO_FREQUENT、INVALID_ID_FORMAT、NOT_SUPPORT、SERVER_ERROR。服务提交后才能报 OK，保证冲突时不覆盖其他设备。核对新 ID 可寻址、旧 ID 失效、服务重启后保持和旧 ID 不会因心跳重新启用。 |
| 客户端请求 | [change_id_shared_ 和 check_id](src/ui_interface.rs) 通过 TCP 发送 old_id、id、uuid。此请求未携带签名或设备公钥，不能当作设备所有权证明。NOT_SUPPORT 映射到 server_not_support，[错误文案](flutter/lib/utils/mumudesk_api.dart) 为「服务器不支持修改 ID」。 |
| 客户端确认 | [Windows 请求状态](src/mumudesk/device_id.rs) 按目标 ID 区分请求，服务端返回 OK 后从本机服务最多回读 5 次，一致才返回 id_saved。[桥接入口](src/flutter_ffi.rs) 通过 mumudesk-id-status 查询。[修改窗口](flutter/lib/common/widgets/dialog.dart) 再刷新本机 ID 并核对相等后才显示「本机 ID 已更新」。此次仅核对代码路径，没有成功改名的端到端记录。 |
| Lux 回传 | 提供隔离服务版本、成功与冲突应答码、重启结果和脱敏日志。不发送真实设备号、生产密钥、登录口令或邀请信息。 |

## 注册、中转与其他缺口

| 组件 | 需 Lux 确认 |
| --- | --- |
| hbbs | 用 [协议定义](libs/hbb_common/protos/rendezvous.proto) 对照版本。默认 TCP 21115 供 NAT 辅助和 OnlineRequest，TCP/UDP 21116 注册与打洞。验 RegisterPeer、RegisterPk 改名、ID 冲突、限频、不支持、服务回读。改 ID 无需新增 HTTP 路由。见 [ui_interface.rs](src/ui_interface.rs)、[device_id.rs](src/mumudesk/device_id.rs)。 |
| hbbr | 默认 TCP 21117，按需核对 WebSocket 21118/21119。两端使用同一预设部署，验证 TCP、UDP、IPv6 直连、直连失败中转、设备强制中转及 `/r`。每次记录实际传输路径与双方会话结果。拒绝跨服 ID 和未授权中转。见 [主控](src/client.rs)、[被控](src/rendezvous_mediator.rs) 和 [端口定义](libs/hbb_common/src/config.rs)。 |
| 企业目录与共享 | 仓库无 GET `device-group/accessible`、`users`、`peers`，也无共享地址簿 `ab/personal`、`ab/settings`、`ab/shared/profiles` 等。Windows 关闭上游企业目录，个人分组独立使用 [分组接口](flutter/lib/models/mumudesk_group_sync.dart)。 |
| 账号扩展 | 仓库登录仅支持账号密码。无账号登录二次验证挑战、OIDC auth/auth-query。注册验证码与远控会话的二次验证需分别验收。无 `sysinfo_ver` 及 `switch-grant`。Windows 已停用[旧匿名心跳](src/hbbs_http/sync.rs)，切换控制权的服务端授权需与 Lux 单独确认。 |

## 回滚与回执

分组升级先运行后端 `init_db`，检查新增表 `address_book_groups` 后再切换前端。Windows 默认保留本机分组，开启同步时只有云端版本为零才导入本机数据，已有云端分组优先读取。关闭同步返回本机副本。回滚旧后端时暂停地址簿写入，避免旧版删除设备后留下过期归属。恢复服务后先核对归属、密文版本和设备清单，再开放写入。

隔离升级已用 `9a94f01c1` 建库后切换 `ca780693d`。两次重启后用户、中文备注、地址簿 ETag 和未删除设备的密文保持一致。旧版本写入返回 409，删除后重新添加同一 ID 未恢复旧归属或旧密文。SQLite 完整性和外键检查通过。以上仅覆盖合成数据。

1. Lux 在隔离环境记录 Web、数据库、hbbs、hbbr 与客户端版本，保存服务配置和数据库一致性备份，先演练恢复。逐项核对 [迁移脚本](web/backend/migrate.py) 和 [密码校验](web/backend/mumudesk/security.py)。已有用户转换逻辑由 Lux 保留，用旧格式合成账号验证登录，勿整目录覆盖现有部署。
2. 联调失败先停写，保留失败现场，恢复对应版本和配置。涉及数据回退时先核对新增记录并确认恢复点，再恢复配套数据库。复查登录、地址簿版本、密文库和注册中转。
3. 交回提交号、服务版本、隔离环境、每项通过或失败、脱敏响应码和客户端回读。不要附完整 ID、令牌、验证码、密钥、密码或真实用户数据。双机和外设结果逐项登记在 [Windows 真机验收单](WINDOWS_ACCEPTANCE.md)。
