# MuMuDesk 贡献节点与积分接口

本文区分仓库内可复测的 SQLite 接口与拟交给 Lux 的生产契约。当前仓库没有生产部署或真机结算证据。生产联调需记录服务端状态、计量 `connection_id`、双方流水和截图。

## 本地隔离接口

积分接口和贡献节点状态的成功响应标记 `source=local-isolated`。兑换成功仅表示测试账本已记账，不会发放公网中转流量或变更正式积分。贡献节点接口只在开发模式且监听回环地址时注册，使用 `GET/PUT /api/contributor/me` 和 `POST /api/contributor/heartbeat`、`/self-test`、`/stop`。`self-test` 返回 `probe_scope=loopback`，只测本机回环。

| 账号接口 | 隔离环境行为 |
| --- | --- |
| `GET /api/points/balance` | 返回 `balance_points`、`reserved`、`rule_version` 和 `rules`。新账号首次查询余额、成功兑换或调账时按 `initial_points` 补足一次，默认 100，设为 0 时不发放。 |
| `GET /api/points/ledger` | `items` 和 `ledger` 均为最近 500 笔流水，含 `ledger_id`、带符号的 `delta`、`balance_after`、`reason`、`route`、`created_at`。 |
| `GET /api/points/products` | `items` 和 `products` 返回相同商品列表，含 `product_id`、`name`、`points_cost`、`bytes`。1 GB 和 10 GB 商品默认分别为 100、800 分，独立于生产按量计费规则。 |
| `POST /api/points/redeem` | 提交 `product_id` 和非空 `request_id`。首次成功返回 201，再次提交同一请求返回 200 和 `idempotent=true`。积分不足或同号改换商品返回 409。 |

同一笔兑换重试时复用原请求号。回执中的 `points` 是实际扣分额，`balance_points` 是成交时余额，调价后重试仍返回原始记录。以下示例为零价兑换。

```json
{"ok":true,"source":"local-isolated","status":"settled","idempotent":false,"rule_version":2,"balance_points":100,
 "receipt":{"ledger_id":2,"request_id":"example-1","product_id":"relay-1gb","points":0,"balance_points":100,"created_at":1797723600}}
```

管理员通过 `GET /api/admin/rules` 读取规则，用 `PUT /api/admin/rules` 提交顶层字段，例如 `{"rule_version":1,"redeem_1gb_points":0,"redeem_10gb_points":650}`。旧规则缺失字段按默认值补齐，未提交字段保留原值。初始积分和两个商品价格须为非负整数，0 是有效值。保存后版本递增，旧版本写入返回 409。

`POST /api/admin/users/{id}/points` 接受非零整数 `delta`、`reason` 和 `request_id`。相同管理员重试同一笔调账返回原 `ledger_id` 和记账时余额，同号修改金额、原因或操作人返回 409。`GET /api/admin/points/ledger` 可核对最近 1000 笔流水。

SQLite 对非空请求号按 `(user_id, request_id, route)` 建立唯一索引。初始发放、余额检查和本次记账在同一写事务中完成。旧库若有重复号，初始化会停止，需先备份、人工核对原流水再迁移。迁移不会删除历史流水或重算余额。旧兑换缺少商品编号时只接受与原兑换原因完全匹配的商品，无法核实返回 409，缺失的规则版本返回 `null`。

在 `web/backend` 运行 `python -B -m unittest discover -s tests -v -k test_points` 可复测临时 SQLite 数据库和本机双线程 HTTP 请求。

## 生产结算要求

- 贡献开关默认关闭。用户主动开启后才允许本机成为中转节点，关闭后停止接受新会话并在已有会话安全结束后摘除。
- 客户端只能选择已验签服务器目录中的节点。贡献节点由目录下发，客户端没有自填地址、端口或密钥入口。
- 打洞直连免费。官方中转按 200 分/GB，贡献节点使用按 100 分/GB。贡献者得 80 分/GB，公共池得 20 分/GB。
- 双向流量以双方已确认字节数的较小值结算。两侧差异超过 Lux 配置的阈值时不发分，写入异常账本并保留连接审计。
- 1 GB 的换算由 Lux 固定为 1,000,000,000 字节，不能由客户端自行决定。所有扣分和入账请求必须带幂等键，重复请求不能重复计费。
- 积分不足时必须明确提示，并降级到打洞或拒绝中转。客户端不能静默扣成负数，也不能用前端显示代替账本结果。

## 客户端配置接口

客户端本地配置建议保存以下字段。服务端不得把用户的带宽、CPU 和时段限制当成计费事实，实际计量以中继端的受保护计量为准。

```json
{
  "enabled": false,
  "upload_limit_mbps": 0,
  "monthly_limit_bytes": 0,
  "schedule": {"timezone": "Asia/Shanghai", "windows": [{"weekdays":[1,2,3,4,5],"start":"09:00","end":"22:00"}]},
  "cpu_limit_percent": 0,
  "directory_revision": 0
}
```

上述资源限制字段中的 `0` 表示使用服务端允许的上限，不能表示无限制。设置页显示“占用上行、月上限、可用时段、CPU 上限、关闭后立即停止”，并显示服务端回执的在线状态。未收到回执时显示状态未知。

## Lux 生产 API 提案

所有接口使用 HTTPS、Bearer 账号令牌和服务端请求限流。设备心跳不复用账号令牌，使用设备公钥签名的短期注册凭据。以下路径是建议路径，Lux 确认后再实现客户端调用。

### 1. 贡献开关与配置

`GET /api/contributor/config`

返回当前账号设备的服务端限制和可用积分规则。

```json
{
  "enabled": false,
  "device_uuid": "…",
  "limits": {"max_upload_mbps": 10, "max_monthly_bytes": 100000000000, "max_cpu_percent": 30},
  "schedule": {"timezone":"Asia/Shanghai","windows":[]},
  "rules_revision": 4,
  "rules": {"gb_bytes":1000000000,"official_points_per_gb":200,"shared_user_points_per_gb":100,"contributor_points_per_gb":80,"pool_points_per_gb":20}
}
```

`PUT /api/contributor/config`

请求携带 `rules_revision`、`enabled`、本地限制和 `request_id`。服务端返回 `200` 的规范化配置和 `config_revision`。`409` 表示规则已变化，客户端重新读取后让用户确认，不覆盖本地选择。关闭成功的回执必须包含 `accepting_new_sessions:false`，否则界面显示关闭请求未确认。

### 2. 贡献节点注册、心跳和目录状态

`POST /api/contributor/register`

设备首次开启贡献时发送设备 UUID、公钥指纹、客户端版本、地区和能力。私钥不离开设备。服务端返回 `node_id`、短期 `node_token`、`heartbeat_interval_seconds:30` 和 `directory_revision`。注册失败不能显示“已上线”。

`POST /api/contributor/heartbeat`

请求使用 `node_token`，包含 `node_id`、单调序号、采样时间、上行自测结果、当前负载、当前会话数、累计收发字节和配置版本，并对规范化请求体签名。

```json
{
  "node_id":"contrib-…", "sequence":128, "observed_at":1797723000,
  "bandwidth_mbps":8.4, "rtt_ms":32, "cpu_percent":12.0,
  "active_sessions":1, "rx_bytes":1200000, "tx_bytes":2400000,
  "config_revision":9, "signature":"…"
}
```

返回 `200` 时才可标记在线，并返回 `online_until`、`directory_revision` 和 `score`. 两分钟没有有效心跳，目录应摘除节点。客户端看到 `offline`、`suspended` 或状态未知时不得继续接受新会话。带宽自测应由服务端挑战或中继回读验证，异常多次虚报应降权并给出原因，不得只信客户端上报。

`POST /api/contributor/disable`

幂等关闭。返回 `stopped_at`、`accepting_new_sessions:false` 和未结束连接数。服务端未确认前设置页显示“正在停止”，不显示已停止。

### 3. 目录节点字段

现有签名目录 `schema=2` 的 `nodes[]` 增加或复用以下字段。新增字段必须纳入签名载荷，旧客户端忽略未知节点并继续使用已知官方节点。

```json
{
  "node_id":"contrib-…", "kind":"contributor", "shared":true,
  "endpoint":"203.0.113.20:21117", "region":"华东", "carrier":"…",
  "bandwidth_mbps":8, "weight":40, "public_key":"…",
  "owner_account_ref":"opaque", "online_until":1797723300,
  "directory_revision":12
}
```

`owner_account_ref` 只能是不透明标识，不能向使用者暴露贡献者账号或设备身份。客户端连接信息可以显示节点名称、地区、官方/贡献节点和实际延迟，不显示当前连接的其他用户。

### 4. 计量与结算

中继在每条连接结束时生成不可变的 `meter_record`，由中继密钥签名并由 Lux 验证。客户端上报只能作为诊断，不能直接产生积分。

`POST /api/relay/meter`

建议请求体：

```json
{
  "connection_id":"opaque", "relay_id":"contrib-…", "route":"contributor",
  "started_at":1797723000, "ended_at":1797723600,
  "a_to_b_bytes":1000000000, "b_to_a_bytes":800000000,
  "metered_bytes":800000000, "meter_signature":"…",
  "left_device":"opaque", "right_device":"opaque", "meter_revision":3
}
```

`metered_bytes` 必须由服务端按两向取小重算，不能信任请求字段。达到最小结算阈值后再按 GB 结算，未达到阈值只保留明细。请求带 `connection_id` 和 `meter_revision` 幂等，重复提交返回原结果。

`POST /api/points/settle`

该接口只允许内部服务调用。返回扣分、贡献者入账、公共池入账和异常状态，禁止浏览器直接调用。

```json
{
  "ledger_id":"…", "connection_id":"…", "status":"settled",
  "route":"contributor", "metered_bytes":800000000,
  "debited_points":80, "contributor_points":64,
  "pool_points":16, "unit":"GB-decimal", "idempotent":true
}
```

示例数值按 0.8 GB 展示，仅用于说明结构。实际结算必须使用统一精度和舍入规则。官方中转的 200 分/GB 与贡献节点 100 分/GB 应由服务端规则表决定，客户端只显示服务端回执。

### 5. 余额与账本

`GET /api/points/balance`

返回 `balance_points`、`reserved_points`、`rules_revision` 和 `observed_at`。余额未知或请求失败时显示“积分状态未知”，不能显示旧余额为当前余额。

`GET /api/points/ledger?cursor=…`

每笔包含 `ledger_id`、时间、连接引用、方向、积分、原因、路线和结算状态。设备和对方账号均使用不透明引用。异常记录必须能看到原因和人工处理状态。

```json
{"items":[{"ledger_id":"…","at":1797723600,"kind":"debit","points":80,"route":"contributor","connection_id":"…","status":"settled"}],"next_cursor":null}
```

## 安全与防刷

- 节点注册凭据短期、可撤销、绑定设备公钥。心跳有单调序号、时间窗口和签名，服务端拒绝重放。
- 中继只转发端到端密文，不接触桌面、剪贴板、文件或密码。中继日志只保留脱敏连接引用和计量值。
- 带宽挑战由官方服务端或中继执行。连续虚报降权、暂停贡献并保留审计原因。
- 连接双方的字节计量必须来自中继两端或协议层可验证回执。客户端不可自行增加积分。
- 管理员手工调整、冻结、退回和兑换均写审计日志。积分不足、异常计量和节点下线必须可追溯。

## 验收口径

以下均需在隔离环境的两台授权真机和一个被控端完成，截图和脱敏回执缺一不可。Node 或本地模拟只能算专项参考。

1. A 在设置页打开贡献，设置 1 Mbps、月上限和时段。页面显示“请求中”，收到 `heartbeat` 和目录回执后才显示在线。关闭开关后新连接被拒，停止回执可核对。
2. B 选择目录中的 A 贡献节点连接 C。连接信息同时显示 `contributor`、A 节点名、目录版本和实际延迟。确认走的是中继而非打洞。
3. 连接结束后，B 的余额和账本出现按双方已确认字节数取小的扣分，A 的贡献账本出现 80/GB 入账，公共池出现 20/GB。管理员账本三处 `connection_id`、字节数和时间一致。
4. 人为停止 A 的心跳，最多两分钟后目录摘除，B 新连接不能再选 A。恢复心跳后需重新注册并由目录重新下发。
5. 发送重复计量回执、篡改字节数、超月上限、超过 CPU 限制、虚报带宽和积分不足。服务端保持幂等、拒绝或降级打洞，并在界面显示真实原因。

## 当前状态

本地隔离回归覆盖积分规则、账本、兑换和管理员调账。生产贡献节点、真实中转计量、积分扣发及流量权益到账仍需真机验收。正式客户端不能内置测试节点、测试密钥或模拟积分余额。
