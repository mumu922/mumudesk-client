# MuMuDesk 网页控制台

`web/` 目录包含 MuMuDesk 网页控制台的前后端源码，视觉与 MuMuDesk Windows 客户端保持统一的紫色/粉色猫咪品牌。

- **后端**：账号控制台使用 Python 标准库（`http.server.ThreadingHTTPServer` + `sqlite3` + `smtplib` + `urllib`）。Web 远控 Gateway 是明确可选的额外组件，启用时需要 `websockets` 和 `cryptography`，未满足依赖会保持 fail-closed。
- **前端**：原生 ES Module（无构建步骤、无 npm 依赖），由后端直接托管 `frontend/`。
- **接口**：保持与现有客户端兼容（`/api/login`、`/api/currentUser`、`/api/ab/get`、`/api/ab`、`/api/sysinfo`、`/api/heartbeat`、`/api/login-options`、`/api/logout`、`/api/devices/deploy`），另外新增控制台所需的接口。

> 本目录位于 `mumudesk-client` 仓库的 `web/` 下，部署由运维环境完成；上线前请先按文末「回滚方法」做好备份。

---

## 功能

| 页面 | 路径 | 说明 |
| --- | --- | --- |
| 登录 | `/login` | 邮箱（或用户名）+ 密码，支持 `?email=` 预填 |
| 注册 | `/register` | 邮箱验证码（仅 `gmail.com` / `qq.com`）+ 密码 + 邀请码 + Cloudflare Turnstile |
| 我的设备（仪表盘） | `/devices`（`/` 同页） | 按设备 ID 展示最近上报时间，前台每 15 秒刷新。在线设备显示真实 Web 远控入口并跳转 `/remote/?device=<ID>`，离线设备按钮置灰并说明原因。 |
| 连接记录 | `/connections` | Windows 中手动确认上传筛选内的已结束记录。按时间、线路、类型、设备尾号筛选，查看七日趋势、时长和方向。网页副本可独立清空。 |
| 共享中转 | `/relays` | 贡献者登记或撤回，管理员核准或暂停。上报的本机端口状态与累计转发流量分开显示。 |
| 地址簿 | `/ab` | 与客户端地址簿（`/api/ab/get`、`/api/ab`）同一份数据，支持增删改、分组、复制 ID 和 Web 远控入口。密码只走 Windows 加密密码库，网页不接收明文。 |
| 账户 | `/account` | 头像 / 昵称 / 邮箱、修改密码、个人邀请码的显示/复制/分享/重置 |
| 贡献节点 | `/contributor` | 读取并更新贡献开关、带宽/流量/CPU 上限、心跳状态和服务端统计。自检按钮不编造本机测量值。 |
| 积分中心 | `/points` | 读取服务端余额、流水、规则版本和可兑换产品。接口缺失时显示错误，不显示假余额。 |
| 管理员 | `/admin` | 仅管理员可见，包含用户、设备 freeze/ban/unbind/force-offline、积分账本、规则、目录、邀请码分配/批量生成/停用/删除、公告。所有动作等待服务端回执。 |

响应式：≤900px 侧栏变为抽屉，≤860px 表格转为卡片，≤560px 单列布局，手机浏览器无横向滚动。

---

## 目录结构

```
web/
├── backend/
│   ├── app.py                # 入口：HTTP 服务、静态文件、SPA 回退、管理员 bootstrap
│   ├── manage.py             # 命令行：create-admin / set-password / create-invite / list-users
│   ├── migrate.py            # 旧 SQLite 库 → 新库迁移脚本（只读旧库）
│   ├── mumudesk/
│   │   ├── config.py         # 环境变量配置（含简单 .env 读取）
│   │   ├── db.py             # SQLite 建表与连接
│   │   ├── security.py       # PBKDF2 密码哈希、token、验证码、邀请码、旧哈希校验
│   │   ├── mailer.py         # SMTP 发验证码邮件
│   │   ├── turnstile.py      # Cloudflare Turnstile siteverify
│   │   └── api.py            # 全部 JSON 接口
│   ├── requirements-web.txt  # Web Gateway 的可选 websockets/cryptography 依赖
│   └── tests/test_api.py     # 后端 unittest（API 全流程、Turnstile、迁移）
├── frontend/
│   ├── index.html
│   ├── assets/icon.svg       # 与客户端相同的猫/树 Logo
│   ├── css/app.css
│   └── js/{app.js,api.js}
├── tests/e2e_console.mjs     # 无依赖浏览器端到端测试（headless Chrome/Edge + CDP）
├── tools/build_web_device_directory.py # 校验受信导出并原子生成设备目录
├── .env.example
└── README.md
```

---

## 本地运行

要求：Python 3.10+（在 3.12 上测试）。账号控制台只用标准库，只有启用 Web Gateway 时才需要安装 `backend/requirements-web.txt` 中的可选依赖。

**最简单的方式（开发模式）：**

```powershell
cd web/backend
$env:MUMUDESK_DEV_MODE = "1"
$env:MUMUDESK_ADMIN_EMAIL = "admin@mumudesk.test"
$env:MUMUDESK_ADMIN_PASSWORD = "change-me-admin-password"
$env:MUMUDESK_BOOTSTRAP_INVITE = "MUMU-TEST-0001"
python app.py --host 127.0.0.1 --port 8080
```

Linux / macOS：

```bash
cd web/backend
MUMUDESK_DEV_MODE=1 MUMUDESK_ADMIN_EMAIL=admin@mumudesk.test \
MUMUDESK_ADMIN_PASSWORD=change-me-admin-password MUMUDESK_BOOTSTRAP_INVITE=MUMU-TEST-0001 \
python app.py --host 127.0.0.1 --port 8080
```

然后打开 `http://127.0.0.1:8080`。首次启动会自动建库、按环境变量创建管理员和一次性邀请码。

**开发模式（`MUMUDESK_DEV_MODE=1`）的行为：**

- 未配置 SMTP 时，验证码不真正发邮件：打印在服务端日志（`DEV MAIL ... code=123456`），并在 `POST /api/register/send_code` 的响应里附带 `dev_code`，页面会直接显示在提示框里。
- 未配置 Turnstile secret 时跳过人机校验，页面不渲染 Turnstile 组件。
- 生产环境（`MUMUDESK_DEV_MODE` 未开）**必须**配置 `MUMUDESK_TURNSTILE_SECRET_KEY`，否则注册接口 fail-closed 直接拒绝；未配置 SMTP 时发送验证码会报错。

也可以复制 `web/.env.example` 为 `web/backend/.env`（或 `web/.env`）填好后直接 `python app.py`，已有环境变量优先于 `.env`。

**常用命令行（`backend/manage.py`）：**

```bash
python manage.py --db /path/mumudesk.db create-admin --email admin@mumudesk.test --password '<强密码>'
python manage.py --db /path/mumudesk.db set-password --email admin@mumudesk.test --password '<新密码>'
python manage.py --db /path/mumudesk.db create-invite --note "给新同事" --max-uses 3 --count 1 --expires-days 30 --owner-email admin@mumudesk.test
python manage.py --db /path/mumudesk.db list-users
```

**测试：**

```bash
# 后端单元测试（8 项，覆盖兼容 API、注册/邀请码/权限、Turnstile stub、迁移往返）
cd web/backend && python -m unittest discover -s tests

# 浏览器端到端（需要 Node 24+ 与该机器上的 Chrome/Edge，无需 npm install）
cd web
node tests/e2e_console.mjs \
  --base http://127.0.0.1:8080 \
  --db /path/to/dev.db \
  --out <本地截图目录> \
  --admin-email admin@mumudesk.test --admin-password change-me-admin-password
```

`e2e_console.mjs` 会注册新用户（开发模式下从页面提示框读取 dev 验证码）→ 登录 → 模拟客户端 `sysinfo`/`heartbeat` 上报 → 校验设备卡片在线/离线 → 地址簿增删并回读 `/api/ab/get` → 账户页改名/改密码/重登 → 管理员页用户/设备/邀请码（创建、停用、删除）→ 移动端 390px 无横向滚动检查，并输出 `docs/screenshots/` 下 26 张截图。**每次运行需要全新的数据库**（测试用户邮箱、邀请码会冲突）。

---

## 环境变量清单

所有配置都从环境变量读取（或 `web/backend/.env`、`web/.env`），密钥不写死在代码里。

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `MUMUDESK_HOST` | `127.0.0.1` | 监听地址（生产应只监听回环，由 nginx 反代） |
| `MUMUDESK_PORT` | `8080` | 监听端口 |
| `MUMUDESK_DB` | `web/data/mumudesk.db` | SQLite 数据库路径 |
| `MUMUDESK_FRONTEND_DIR` | `web/frontend` | 账号控制台静态目录 |
| `MUMUDESK_REMOTE_DIR` | `web/remote` | Web 远控静态目录，必须与部署包一起提供 |
| `MUMUDESK_DEV_MODE` | `0` | `1/true/yes/on` 开启开发模式（见上） |
| `MUMUDESK_SITE_NAME` | `MuMuDesk` | `/api/config` 返回的站点名 |
| `MUMUDESK_PUBLIC_URL` | `https://mumudesk.example.com` | 对外地址 |
| `MUMUDESK_TURNSTILE_SITE_KEY` | 空 | Cloudflare Turnstile site key（前端渲染用） |
| `MUMUDESK_TURNSTILE_SECRET_KEY` | 空 | Cloudflare Turnstile secret key（服务端 siteverify 用） |
| `MUMUDESK_TURNSTILE_VERIFY_URL` | `https://challenges.cloudflare.com/turnstile/v0/siteverify` | 校验地址（测试可指向 stub） |
| `MUMUDESK_SMTP_HOST` | 空 | SMTP 服务器，如 `smtp.qq.com` |
| `MUMUDESK_SMTP_PORT` | `465` | SMTP 端口 |
| `MUMUDESK_SMTP_USER` | 空 | SMTP 用户名（通常为发件邮箱） |
| `MUMUDESK_SMTP_PASS` | 空 | SMTP 授权码/密码 |
| `MUMUDESK_SMTP_FROM` | 同 `SMTP_USER` | 发件人地址 |
| `MUMUDESK_SMTP_SSL` | `1` | 使用 SMTPS（端口 465） |
| `MUMUDESK_SMTP_STARTTLS` | `0` | 使用 STARTTLS（端口 587 等，与 SSL 二选一） |
| `MUMUDESK_REGISTER_DOMAINS` | `gmail.com,qq.com` | 允许注册的邮箱域名（逗号分隔） |
| `MUMUDESK_EMAIL_CODE_TTL` | `600` | 邮箱验证码有效期（秒） |
| `MUMUDESK_EMAIL_CODE_COOLDOWN` | `60` | 同一邮箱重发冷却（秒） |
| `MUMUDESK_EMAIL_CODE_MAX_ATTEMPTS` | `5` | 单个验证码最多校验次数 |
| `MUMUDESK_PASSWORD_MIN_LENGTH` | `8` | 密码最小长度 |
| `MUMUDESK_SESSION_DAYS` | `90` | 登录 token 有效天数 |
| `MUMUDESK_ONLINE_WINDOW` | `60` | 最近一次登录或认证上报距今不超过该秒数时，兼容字段 `online` 为真。客户端可达性需另行核验。 |
| `MUMUDESK_WEB_GATEWAY_ENABLED` | `0` | 启用回环 WSS Gateway。生产只应由 nginx 同源反代，未配置受信目录时仍拒绝会话。 |
| `MUMUDESK_WEB_GATEWAY_HOST` | `127.0.0.1` | Gateway 监听地址，生产保持回环。 |
| `MUMUDESK_WEB_GATEWAY_PORT` | `0` | Gateway 内部端口，生产可设为 `8090`，不可直接暴露公网。 |
| `MUMUDESK_WEB_DEVICE_DIRECTORY` | 空 | 部署方/hbbs 生成的只读可信设备目录 JSON。每项必须含 `id`、`uuid`、`peer_addr`、`signed_id_pk`。 |
| `MUMUDESK_ID_SERVER_PUBLIC_KEY` | 空 | ID 服务 Ed25519 公钥 Base64，用于验证 `signed_id_pk`。缺失时 Web 会话拒绝。 |
| `MUMUDESK_WEB_TICKET_TTL` | `120` | 浏览器授权与一次性票据有效秒数，范围限制为 15–300。 |
| `MUMUDESK_WEB_SESSION_TTL` | `3600` | 已创建 Web 会话最长秒数，范围限制为 60–86400。 |
| `MUMUDESK_ADMIN_EMAIL` | 空 | 启动时创建（或提升已有用户为）管理员 |
| `MUMUDESK_ADMIN_PASSWORD` | 空 | 上项管理员密码（仅在创建时使用） |
| `MUMUDESK_BOOTSTRAP_INVITE` | 空 | 启动时创建一次性邀请码（已存在则跳过） |
| `MUMUDESK_MAX_BODY_BYTES` | `4194304` | 请求体上限（字节，默认 4 MB，适配客户端地址簿上传） |
| `MUMUDESK_VERSION` | `1.0.0` | `/api/config` 返回的版本号 |

安全约束（已在代码中实现）：

- 密码：PBKDF2-SHA256，200,000 次迭代，随机盐；旧库导入的哈希在首次登录成功后自动升级。
- 登录 token：32 字节随机，数据库只存 SHA-256；默认 90 天过期。
- 验证码：6 位数字，只存加盐哈希；10 分钟有效、60 秒冷却、最多 5 次尝试、每 IP 每小时 30 条。
- 登录失败限流：同邮箱/IP 10 分钟内 10 次失败返回 429。
- 注册必须：允许的邮箱域名 + 邮箱验证码 + 有效邀请码（`BEGIN IMMEDIATE` 事务内原子消耗次数）+ Turnstile。
- 邀请码格式 `MUMU-XXXX-XXXX`（大小写不敏感），可设置次数、到期时间、归属用户、停用。
- 响应头带 CSP（仅允许 `self` 与 `https://challenges.cloudflare.com`）、`X-Content-Type-Options: nosniff`、`Referrer-Policy`、`X-Frame-Options: DENY`。
- 管理员不能禁用/降级自己，也不能降级最后一名管理员。

---

## 接口兼容说明

客户端（`docs/server-api-contract.md`）使用的旧接口全部保留、路径和响应格式不变：

| 接口 | 说明 |
| --- | --- |
| `POST /api/login-options` | 返回 `[]` |
| `POST /api/login` | body `{username, password, id, uuid, autoLogin, type, deviceInfo}`；成功 `{type:"access_token", access_token, user:{name, display_name, avatar, email, status, is_admin}}`；错误 `401 Wrong username or password` / `403 Account disabled` / `429` |
| `POST /api/currentUser` | Bearer；返回 user 对象（含 `name`、`username`、`is_admin` 等） |
| `POST /api/logout` | Bearer；删除当前 session |
| `POST /api/ab/get` | Bearer；返回 `{"data":"<地址簿JSON字符串>","licensed_devices":0}`，无地址簿时返回字面 `null` |
| `POST /api/ab` | Bearer，body `{data:"<地址簿JSON>"}`，写入并返回 `{"ok":true}`。读写时每个设备只保留 `id` 和 `alias`，保留空的 `tags` 和 `tag_colors` 容器。连接密码与哈希不参与同步 |
| `POST /api/sysinfo` | Bearer；记录/更新设备信息，返回纯文本 `SYSINFO_UPDATED` |
| `POST /api/heartbeat` | Bearer；更新设备 `last_seen`，返回 `{}` |
| `POST /api/ab/groups/get`、`POST /api/ab/groups` | Bearer。读取传空对象，写入传 `revision` 和 `groups`。旧版本或设备已移除返回 409。 |
| `POST /api/ab/vault/get`、`POST /api/ab/vault` | Bearer。独立版本的加密密码库，仅同步客户端生成的密文和解密校验所需的元数据。 |
| `POST /api/devices/deploy` | 需 Bearer。此控制台未接入 hbbs 的显式部署，返回 `{"result":"NOT_ENABLED"}`，不写入设备或变更 ID。设备清单由登录及认证上报维护。 |

新增接口（网页控制台使用，均返回 JSON）：

- `GET /api/health`、`GET /api/config`
- `POST /api/register/send_code`（别名 `/api/register/code`）、`POST /api/register`
- `GET /api/console/devices`
- `POST /api/account/profile`、`POST /api/account/password`、`GET /api/account/invite_codes`
- `GET /api/account/invite`、`POST /api/account/invite/reset`
- `GET /api/admin/users`、`POST /api/admin/users/<id>/status`、`POST /api/admin/users/<id>/password`、`POST /api/admin/users/<id>/admin`
- `POST /api/admin/users` 仅限管理员。提交 `email`、`password` 和可选布尔值 `is_admin`（默认 `false`）。沿用注册邮箱域名和密码长度限制，无需验证码或邀请码。成功返回 201 和用户信息，邮箱已占用返回 409。
- `GET /api/admin/devices`
- `GET|POST /api/admin/invite_codes`、`POST /api/admin/invite_codes/<code>/disable`、`DELETE /api/admin/invite_codes/<code>`
- `GET /api/contributor/me`、`PUT /api/contributor/me`、`POST /api/contributor/heartbeat`
- `GET /api/points/balance`、`GET /api/points/ledger`
- `GET|POST /api/admin/announcements`（由生产后端提供时启用，未返回回执时前端显示错误）

前端路由 `/login` `/register` `/` `/devices` `/ab` `/account` `/contributor` `/points` `/admin` 由后端 SPA 回退返回 `index.html`。`/remote/` 使用独立静态树。

### Web 远控部署检查

`web/remote/` 是独立的 ES-module 页面，必须随生产部署包一起放在 `MUMUDESK_REMOTE_DIR` 指向的目录。它不能依赖账号控制台的 SPA 回退。部署后先用未登录请求检查静态树：

```powershell
curl.exe -i https://mumudesk.example.com/remote/
curl.exe -i https://mumudesk.example.com/remote/src/page.js
```

两条请求都应返回 `200`，第一条正文应包含“远程桌面”页面标题，第二条应为 JavaScript。若远控树没有部署，后端会让 `/remote/` 返回 `503 Web remote bundle is not deployed`，缺失资源返回 `404`，不会把账号控制台首页伪装成远控页面。静态页面可打开仍不代表网关、被控代理或真实首帧已通过，必须继续取 WSS、授权、画面、输入和剪贴板证据。

### Web 远控 Gateway 部署契约

账号 API 和 WSS Gateway 是两个明确的本地监听点。账号进程的 HTTP 端口继续处理登录、地址簿、心跳及以下会话接口：

| 方法 | 路径 | 用途 |
| --- | --- | --- |
| `POST` | `/api/relay/authorize` | Bearer 登录态下按设备 ID 检查可信目录、在线窗口、策略和中转许可；记录一次短时授权。支持跨账号分享设备。 |
| `POST` | `/api/web/sessions` | 消费上一步授权，签发短时 `signal_ticket`、受信 `signed_id_pk` 和会话 ID。 |
| `POST` | `/api/web/sessions/{id}/relay` | 仅发起会话的浏览器控制者在直连失败后读取一次性中继票据。 |
| `DELETE` | `/api/web/sessions/{id}` | 仅发起会话的浏览器控制者可关闭会话并断开两条 WSS 配对。 |

启用 Gateway 前，先安装固定版本的可选依赖并核对安装来源。依赖清单也保存在 `backend/requirements-web.txt`：

```bash
cd web
python3 -m pip install -r backend/requirements-web.txt
```

`MUMUDESK_WEB_DEVICE_DIRECTORY` 必须指向 部署方/hbbs 维护的只读 JSON。它不是浏览器提交的数据，也不是账号用户可编辑的数据。最小结构如下，`signed_id_pk` 是 ID 服务对 RustDesk `IdPk` protobuf 的 Ed25519 签名，不能填设备自己生成的未签名公钥：

```json
{
  "revision": 7,
  "devices": [
    {
      "id": "设备 ID",
      "uuid": "客户端 UUID",
      "peer_addr": "203.0.113.10:443",
      "signed_id_pk": "ID 服务签发的 Base64 envelope",
      "relay": true
    }
  ]
}
```

浏览器内置的 `peer.js` 使用与 MuMuDesk 客户端一起编译的 ID 服务信任根。`MUMUDESK_ID_SERVER_PUBLIC_KEY` 必须与 `src/mumudesk.rs` 中编译的同一把公钥一致，否则后端会接受目录而浏览器会在身份握手阶段拒绝设备。更换 ID 服务时，必须由同一把根密钥重新构建客户端和远控静态文件，不能用目录内容绕过校验。

目录中的 `uuid` 必须等于客户端已通过 Bearer 心跳上报的 UUID，`peer_addr` 只能来自部署层确认的地址。任何已登录 Web 账号都可以凭设备 ID 发起授权和建会话，最终仍由被控端原生 CM 弹窗接受或浏览器提交正确的设备固定密码完成连接。设备所有者账号的在线心跳负责接收一次 `web_invitation`，控制者账号和设备所有者账号可以不同。后端会在每次授权/建会话时验证目录、设备 UUID、在线窗口、设备策略和 Ed25519 签名。缺目录、公钥、`cryptography`、匹配 UUID 或签名时返回明确的 `503/409`，不会返回假票据。

仓库提供了一个只验证、不猜测设备的目录生成器。部署方先从 hbbs/中转控制面导出包含 `revision` 和 `devices` 的 JSON，再在受信主机上用同一把 ID 服务公钥校验并原子替换目录。生成器不会创建签名，也不会接受浏览器提交的设备地址：

```bash
cd web
python3 tools/build_web_device_directory.py \
  /etc/mumudesk/hbbs-web-devices.export.json \
  /var/lib/mumudesk/web-devices.json \
  --id-server-public-key-file /etc/mumudesk/id-server-public-key.b64
```

输入项必须含 `id`、`uuid`、`peer_addr` 和 ID 服务签发的 `signed_id_pk`。命令会拒绝无效签名、未指定/回环/多播/保留地址、重复或格式错误的项目，并在全部校验完成后才替换输出文件。仓库没有 hbbs 管理 API 或数据库凭据，因此无法替部署方猜测导出接口；需要现场提供 hbbs/中转的受信导出方式和 ID 服务公钥。

Gateway 默认只监听回环。nginx 将信令和中继 WebSocket 升级单独转到 `8090`，其余同路径的 HTTP API 仍转到账号端口 `8080`：

```nginx
location ~ ^/api/web/sessions/[A-Za-z0-9_-]+/(signal|relay)$ {
    proxy_pass http://127.0.0.1:8090;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_read_timeout 3600s;
}
location / {
    proxy_pass http://127.0.0.1:8080;
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
}
```

Gateway 只允许同一会话的两个受票据保护的信令端点和两个中继端点配对。信令仅转发受限 JSON 类型，中继只转发双方建立后的二进制帧，第一帧仍由原生端到端加密握手验证。它不会接受浏览器指定的任意目标地址，也不会接收设备密码或可复用证明。跨账号会话的邀请只投递给设备所有者账号的匹配 ID 和 UUID 心跳，并且只投递一次。被控端仍必须经过原生普通“接受”、设备身份签名和本地权限检查。

---

## 数据库迁移（保留现有用户与地址簿）

新后端使用新的 SQLite 库（表结构见 `backend/mumudesk/db.py`）。若现有 `mumudesk.example.com` 上有旧 SQLite 数据，用 `backend/migrate.py` 迁移：

```bash
# 1) 先备份旧库（迁移脚本对旧库只读，但备份仍是必须的）
cp /path/old.db /path/old.db.bak-$(date +%F)

# 2) 查看旧库识别出的表结构（不写任何东西）
python backend/migrate.py --old-db /path/old.db --dump-schema

# 3) 先 dry-run 看探测/校验结果
python backend/migrate.py --old-db /path/old.db --new-db /path/mumudesk.db --dry-run

# 4) 正式迁移（新库必须是空库/不存在；已有用户的库会被拒绝）
python backend/migrate.py --old-db /path/old.db --new-db /path/mumudesk.db
```

- 自动探测旧库的 `users` 表（用户名/邮箱/密码/盐/昵称/头像/管理员/状态/创建时间等列）、地址簿（`users` 表内 JSON 列，或独立地址簿表）以及 `invite*` 邀请码表。
- 如果旧库结构特殊，可传 `--mapping mapping.json` 手动指定（键：`users`、`address_books`、`invite_codes`，格式同 `detect_users` / `detect_address_books` / `detect_invites` 的返回值，可只写 `{"users": {"table": "...", "username": "...", "password": "..."}}` 覆盖单项）。`--skip-invites` 可跳过邀请码。
- 旧密码哈希：支持常见格式（`pbkdf2_sha256$...`、`salt$hash` / `hash$salt`、加盐或不加盐的 sha256/sha512/sha1/md5），以 `legacy` scheme 导入；用户**首次成功登录时自动升级**为 PBKDF2。若旧库使用未知哈希算法，该用户无法登录，由管理员用 `manage.py set-password` 重置即可。
- **旧 token 无法沿用**（新的 session 表）：切换后客户端/网页需重新登录一次。
- **旧设备在线状态不迁移**：设备列表由客户端登录与 `mumudesk_account_reporter` 每 15 秒的 `sysinfo`/`heartbeat` 上报自动恢复（通常 15 秒内出现）。
- ⚠️ **注意**：本地环境中没有真实的旧后端源码与旧数据库，迁移脚本只在合成的旧库夹具上测试通过（`backend/tests/test_api.py::MigrationTests`）。在服务器上用旧库副本跑 dry-run 核对用户数、地址簿数无误后再正式切换。

---

## 部署步骤（供 部署方 参考）

以下为参考步骤（Ubuntu/Debian + systemd + nginx），目录与用户名可按现场调整：

1. **准备目录与代码**

   ```bash
   sudo useradd --system --home /opt/mumudesk-console --shell /usr/sbin/nologin mumudesk || true
   sudo mkdir -p /opt/mumudesk-console /var/lib/mumudesk /etc/mumudesk
   # 将本目录 web/ 下的 backend/、frontend/ 部署到 /opt/mumudesk-console/
   sudo chown -R mumudesk:mumudesk /opt/mumudesk-console /var/lib/mumudesk
   sudo chmod 600 /etc/mumudesk/mumudesk.env
   ```

2. **配置环境变量** `/etc/mumudesk/mumudesk.env`（`chmod 600`，属主 root）：

   ```ini
   MUMUDESK_HOST=127.0.0.1
   MUMUDESK_PORT=8080
   MUMUDESK_DB=/var/lib/mumudesk/mumudesk.db
   MUMUDESK_FRONTEND_DIR=/opt/mumudesk-console/frontend
   MUMUDESK_PUBLIC_URL=https://mumudesk.example.com
   MUMUDESK_TURNSTILE_SITE_KEY=<Cloudflare Turnstile site key>
   MUMUDESK_TURNSTILE_SECRET_KEY=<Cloudflare Turnstile secret key>
   MUMUDESK_SMTP_HOST=smtp.qq.com
   MUMUDESK_SMTP_PORT=465
   MUMUDESK_SMTP_USER=<发件邮箱>
   MUMUDESK_SMTP_PASS=<SMTP 授权码>
   MUMUDESK_SMTP_FROM=<发件邮箱>
   # 仅首次初始化时需要（建好管理员/邀请码后可删掉这两行）
   MUMUDESK_ADMIN_EMAIL=<管理员邮箱>
   MUMUDESK_ADMIN_PASSWORD=<管理员强密码>
   MUMUDESK_BOOTSTRAP_INVITE=<首个邀请码>
   ```

3. **迁移旧数据**（见上一节；先 `cp` 备份旧库，`--dry-run` 核对后再写入 `/var/lib/mumudesk/mumudesk.db`，并 `chown mumudesk:mumudesk`）。

4. **systemd** `/etc/systemd/system/mumudesk-console.service`：

   ```ini
   [Unit]
   Description=MuMuDesk网页控制台
   After=network.target

   [Service]
   User=mumudesk
   Group=mumudesk
   WorkingDirectory=/opt/mumudesk-console/backend
   EnvironmentFile=/etc/mumudesk/mumudesk.env
   ExecStart=/usr/bin/python3 /opt/mumudesk-console/backend/app.py --frontend-dir /opt/mumudesk-console/frontend --remote-dir /opt/mumudesk-console/remote
   Restart=on-failure
   RestartSec=3
   NoNewPrivileges=true
   PrivateTmp=true
   ProtectSystem=strict
   ProtectHome=true
   ReadWritePaths=/var/lib/mumudesk

   [Install]
   WantedBy=multi-user.target
   ```

   ```bash
   sudo systemctl daemon-reload
   sudo systemctl enable --now mumudesk-console
   curl -s http://127.0.0.1:8080/api/health
   curl -fsS http://127.0.0.1:8080/remote/ >/dev/null
   curl -fsS http://127.0.0.1:8080/remote/src/page.js >/dev/null
   ```

5. **nginx**（在现有 `mumudesk.example.com` 站点上把上游切到新服务；注意保留 HTTPS 与 `X-Forwarded-For`）：

   ```nginx
   server {
       listen 443 ssl http2;
       server_name mumudesk.example.com;
       # ssl_certificate ...（沿用现有配置）

       client_max_body_size 4m;

       location / {
           proxy_pass http://127.0.0.1:8080;
           proxy_http_version 1.1;
           proxy_set_header Host $host;
           proxy_set_header X-Real-IP $remote_addr;
           proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
           proxy_set_header X-Forwarded-Proto $scheme;
           proxy_read_timeout 30s;
       }
   }
   ```

   ```bash
   sudo nginx -t && sudo systemctl reload nginx
   ```

6. **上线后验证**

   - `curl -s https://mumudesk.example.com/api/health` 返回 `{"ok": true, ...}`。
   - 浏览器打开 `https://mumudesk.example.com/login`，用旧账号登录（或管理员登录进 `/admin` 查看用户数、地址簿是否完整）。
   - 在隔离环境中用客户端登录同一账号，确认「我的设备」出现相应 ID 和最近上报时间。停止上报后等待上报窗口及下一次刷新，确认状态变为「上报超时」。
   - 走一遍注册页确认 Turnstile 组件正常渲染、邮箱验证码能收到。
   - 备份数据库：`sqlite3 /var/lib/mumudesk/mumudesk.db ".backup '/var/backups/mumudesk-$(date +%F).db'"`。

---

## 回滚方法

切换前先备份：**旧后端代码目录**、**旧 SQLite 数据库文件**、**旧 nginx 配置**（`/etc/nginx/...`）与 **旧 systemd unit / 启动命令**。迁移脚本只读旧库，不会改动旧库本身。

**回滚到旧后端：**

1. `sudo systemctl stop mumudesk-console`（或停掉新服务），`sudo systemctl disable mumudesk-console`。
2. 恢复 nginx：把 `mumudesk.example.com` 的 `proxy_pass` / 站点配置换回切换前的备份（或旧后端自己的监听端口），`sudo nginx -t && sudo systemctl reload nginx`。
3. 启动旧后端服务（恢复旧 unit/启动脚本）。
4. 旧后端继续使用它原来的旧数据库文件（如切换后新后端产生的新注册/地址簿变更不会回到旧库；如确需保留，按旧库表结构手工处理或在旧后端重新录入）。
5. 验证 `https://mumudesk.example.com` 登录与客户端连接正常。
6. 新的 `mumudesk-console.service` 与旧服务不要同时占用 8080 端口；回滚完成后可保留新库文件备查。

**仅回滚前端：** 新后端的静态文件与 API 在同一进程里，若只是前端问题，可把 `MUMUDESK_FRONTEND_DIR` 指回旧前端目录并重启服务（旧前端调用的兼容接口均保留）。

**只回滚数据库：** 停服务 → 用切换前的 `old.db.bak-*` 覆盖旧库位置（旧后端没有任何新表，直接恢复即可）→ 启动旧服务。新库文件 `/var/lib/mumudesk/mumudesk.db` 可保留或移走。

---

## 已知限制与未验证项

- **旧库迁移**：本地没有真实旧后端与旧库，`migrate.py` 仅用合成夹具验证；上线前务必在旧库副本上 `--dry-run` 并由 部署方 核对数据量，必要时用 `--mapping` 调整。
- **旧密码哈希**：只覆盖常见格式；不认识的旧哈希需管理员 `set-password` 重置。**旧登录 token 全部失效**，用户需重新登录。
- **设备在线列表**：不迁移旧设备表数据，由客户端心跳/上报自然恢复；Web 端只展示带 Bearer 上报过设备信息的设备。
- **Turnstile**：前端按官方 `render=explicit` 接入、后端 `siteverify` 已用本地 stub 测试；本机没有真实 Cloudflare key，未对真实 `challenges.cloudflare.com` 做端到端验证。上线配置真实 site key / secret key 后请在注册页实测一次。
- **SMTP**：本地未连接真实邮件服务器验证投递，仅测试了 dev 模式验证码流程；上线请确认 SPF/DKIM 与 465/587 端口可达。
- **限流状态**：登录失败限流保存在进程内存，重启后清零（单进程运行即可；发送验证码的冷却与「每 IP 每小时 30 条」计数存在数据库 `email_codes` 表中，重启不丢）。
- 网页端注册仅支持 `gmail.com` / `qq.com` 邮箱（沿用原策略，可用 `MUMUDESK_REGISTER_DOMAINS` 调整）。
- **Web Gateway 当前边界**：本地代码提供票据、所有权、心跳投递和受约束的 WSS 配对实现，但没有连接生产 hbbs/部署方，也不会从本地猜测 `signed_id_pk`、设备地址或中继节点。必须由 部署方 部署可信设备目录、安装可选依赖并用真实两端验证直连、WSS 中继、首帧、键鼠、剪贴板和文件传输。单元测试或静态页面不能替代这项验收。
