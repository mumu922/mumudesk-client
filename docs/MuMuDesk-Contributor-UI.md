# MuMuDesk 贡献节点与积分 UI 设计交接

状态：接口契约仍待 Lux 真机联调。Windows 设置页已实现 `MuMuContributorCard`，调用 `/api/contributor/me`、`/api/contributor/self-test`，提供开关、上行/流量/CPU 限制、可用时段编辑和 30 秒状态轮询。缺接口时显示“状态未知”并禁用写入。任何本地演示仍必须显示“本地模拟 · 未连接真实服务”。

## 现有插入点

- 设置中心的网络页是 `flutter/lib/desktop/mumudesk/mumudesk_settings.dart` 中 `_NetworkTab`。当前页面先显示 `MuMuDirectoryCard`，再显示直连方式和 `allow-mumudesk-shared-relay`。贡献开关应放在目录卡之后、直连方式之前，单独使用“贡献节点”卡片，不能复用“允许使用朋友共享的中转”开关。
- 现有 `mumudesk_directory_card.dart` 负责目录来源、revision、刷新和节点延迟。贡献卡只读目录返回的贡献状态，不能允许用户填写服务器地址、公钥或权重。
- 账号页 `flutter/lib/desktop/mumudesk/mumudesk_account.dart` 的 `_buildDashboard` 已有地址簿、密码同步和账户信息卡。贡献统计可以作为独立“贡献与积分”卡片放在地址簿卡之后，登录态才展示，未登录只显示登录提示。
- `mumudesk_theme.dart` 提供紫色猫猫风格的 `MuMuPalette` 和 `muMuText`。贡献卡沿用圆角卡片，不复用上游 RustDesk 设置行。

## 最小客户端状态模型

```text
ContributorState
  source: unknown | cache | live | mock
  enabled: false | true | unknown
  effective: stopped | starting | online | limited | offline | frozen | unknown
  bandwidth_limit_mbps: integer|null
  monthly_limit_bytes: integer|null
  schedule: {weekdays: [0..6], start_minute, end_minute}|null
  cpu_limit_percent: integer|null
  today_bytes: integer|null
  month_bytes: integer|null
  today_points: integer|null
  month_points: integer|null
  active_users: integer|null       # 只显示数量，不显示对方身份
  last_heartbeat_at: integer|null
  error_code: string|null
  revision: integer|null
```

UI 必须区分 `enabled=true` 与服务端已经登记的 `effective=online`。打开开关后先显示“正在自测与申请上线”，服务端回执确认前不显示在线和赚分。目录摘除、心跳超时、服务端拒绝、冻结和普通离线分别显示原因。关闭开关收到停止回执后才显示已停止，超时显示状态未知并继续轮询。

## 设置卡片

1. 顶部显示开关、当前有效状态、最近心跳时间和错误原因。
2. 限制项包括上行带宽上限、每月流量上限、可用时段和 CPU 上限。每项有单位和当前生效值，保存采用版本号并显示服务端回执。
3. 下方显示今日和本月贡献流量、今日和本月积分、当前使用人数。金额和用户身份不在客户端推断，积分以服务端账本回执为准。
4. 关闭按钮必须说明“关闭后立刻停止新连接并摘除目录，已建立连接按服务端回执结束”。
5. 没有接口时只显示模拟标识和禁用保存按钮，不得显示“已上线”“赚取积分”或虚构节点。

## 账号页卡片

- 未登录：显示“登录后查看贡献与积分”，不读取本地伪造余额。
- 已登录：显示积分余额、今日/月度贡献、账本刷新时间、贡献节点状态和“查看账本”入口。
- 账本行包含时间、连接代号脱敏值、方向、计费字节、用户扣分、贡献者得分、公共池分成、异常状态。余额和分成只能来自服务端签名或鉴权响应。

## Lux 接口依赖

| 方法 | 用途 | 客户端不得假设 |
| --- | --- | --- |
| `GET /api/contributor/me` | 读取配置、在线状态、统计和 revision | `enabled` 不等于 `online` |
| `PUT /api/contributor/me` | 提交带 revision 的开关和限制 | 202 只表示排队，不表示已上线 |
| `POST /api/contributor/self-test` | 带宽、延迟和 CPU 自测 | 自测结果未入目录前不能用于选路 |
| `POST /api/contributor/stop` | 关闭并摘除节点 | 没有 stopped 回执就显示 unknown |
| `GET /api/points/balance` | 读取余额和汇总 | 余额为 null 时显示未知，不显示 0 |
| `GET /api/points/ledger` | 分页账本 | 账本顺序由服务端 cursor 保证 |

建议响应带 `revision`, `request_id`, `server_time`, `status`, `error_code`。积分账本的计费规则由服务端配置返回，客户端不得写死兑换价格或扣分倍率。服务端必须保证心跳 30 秒、两分钟无心跳摘除，双向流量取小值，对账差异记异常且不发积分。

## 本地 mock 验收

仅允许独立数据目录和 mock HTTP handler。至少覆盖：

- 首次读取为空，打开开关后 202 排队，客户端保持 starting。
- 服务端回 `online` 后显示在线和统计。心跳过期变为 offline，目录列表移除。
- 关闭成功变为 stopped。停止超时变为 unknown，不显示停止成功。
- 旧 revision 更新返回 409，保留用户草稿，不覆盖限制项。
- 余额、账本和异常对账展示服务端值。网络失败保留最后成功快照并标记 cache，不把缓存写成在线。

这些 mock 结果只能记作“本地组件专项”，不能替代 A/B/C 真机节点验收。真实验收需要 A 开贡献、B 经 A 连接 C，同时提供 B 扣分、A 得分、管理员账本三处同一 `request_id` 的截图和脱敏回执。
