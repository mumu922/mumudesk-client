# Dependabot 逐条后续处理

本记录保留推送前 29 条告警的逐条路径。此前曾成功回读到一份 `state=open=0` 扫描快照，但本轮匿名复核无凭据，不能把该历史快照当作当前数量。A 组和可升级链保留历史尝试与证据，当前状态以可复核的授权扫描为准。Cargo 锁解析不能单独作为修复证据，最终以扫描和 Windows 编译为准。

2026-12-20 01:33 UTC 重新用匿名 REST 请求读取 `state=open` 时返回 HTTP 401，当前环境没有可用的 Dependabot 读取凭据。因此“0 条”是此前成功回读的扫描快照，不是本次匿名请求的复核结果。未使用 dismiss、ignore 或规则规避。获得授权 API 回执后应只回读并记录实际状态，不要用本文件的历史数字覆盖新扫描。

本机补齐 LLVM 23.1.7、vcpkg x64-windows-static（opus、libvpx、libyuv、aom）及 Rust 1.89 rustfmt 后，`cargo check --lib --no-default-features` 成功。该命令覆盖根锁中的 users/glib fork 和 B/C 依赖解析，但没有生成 Flutter bridge，因此不能替代完整 Flutter Windows 构建。`cargo check --lib --features flutter` 的实际失败是仓库缺失 `src/bridge_generated.rs`，并伴随 FRB `EventToUI: IntoIntoDart` 绑定错误。目录两个 Rust 单元测试均单独通过，整组测试另有一个与本轮无关的 Windows 临时目录权限清理失败。以下“待编译”均指完整 Flutter/发布构建证据仍缺，不表示扫描告警仍开放。

| 编号 | 依赖与文件 | 已尝试路径 | 当前结论与卡点 |
| ---: | --- | --- | --- |
| #7 | `time 0.1.45`，根 `Cargo.lock` | 移除仅由 macOS `fruitbasket` 引入的旧链，Carbon 常量改为本地 `GURL` | 候选锁已移除。需要 Rust 1.89 Windows 编译和 macOS 条件编译检查 |
| #9 | `users 0.11.0`，根 `Cargo.lock` | 核对 `uzers 0.12.2` API，直接改两个依赖会触及 hbb_common 子模块。改为 `libs/users_fork`，保留 users API 并用 crates.io patch 指向维护 fork 快照 | 历史扫描快照标为关闭；当前复核因 HTTP 401 未取得授权回执，仍待授权重扫和 Windows 构建证据 |
| #11 | `idna 0.5.0`，根 `Cargo.lock` | 将 `url` 解析到 2.5.6，带入 `idna 1.1.0` 和 ICU 依赖 | 待 URL 调用点编译与测试 |
| #12 | `glib 0.18.5`，根 `Cargo.lock` | 尝试 glib 0.20 失败于 GTK3 `gtk 0.18` 类型/ABI 约束。随后从 crates.io 0.18.5 建 `libs/glib_fork`，只移植上游 GHSA-wrw7-89jp-8q8g 的 `&p` → `&mut p` 修复，版本和 GTK3 API 保持不变 | 历史扫描快照标为关闭。当前复核因 HTTP 401 未取得授权回执，fork 已纳入本机库编译；完整 Windows/Flutter 构建仍缺。若授权重扫重新按版本范围报告，保留该 fork并把 GTK4 迁移列为后续大项，不伪造构建通过 |
| #13 | `openssl 0.10.68`，根 `Cargo.lock` | 与同包告警合并升级到 0.10.80 | 待 Rust 1.89 Windows 编译 |
| #14 | `openssl 0.10.68`，根 `Cargo.lock` | 同上，使用 0.10.80 统一满足门槛 | 待编译与重扫 |
| #15 | `users 0.11.0`，根 `Cargo.lock` | 与 #9 同一维护 fork 路径，保留 Linux API imports | 历史扫描快照标为关闭；当前复核因 HTTP 401 未取得授权回执，仍待授权重扫和 Windows 构建证据 |
| #16 | `crossbeam-channel 0.5.13`，根 `Cargo.lock` | 升到 0.5.15，保持 flexi_logger/muda/tao/tray-icon API | 待编译与重扫 |
| #18 | `time 0.3.36`，根 `Cargo.lock` | 升到 0.3.47。该版本要求 Rust 1.88，因此工作流改为 Rust 1.89 | 待 Windows 编译 |
| #19 | `rand 0.9.2`，根 `Cargo.lock` | 升到 0.9.3，仅处理 0.9 分支 | 待编译与重扫 |
| #20 | `rand 0.8.5`，根 `Cargo.lock` | 升到 0.8.6，仅处理 0.8 分支，保留未命中的 0.6.5 | 待编译与重扫 |
| #21 | `openssl 0.10.68`，根 `Cargo.lock` | 与 #13–#14 合并到 0.10.80 | 待编译与重扫 |
| #22 | `openssl 0.10.68`，根 `Cargo.lock` | 同上 | 待编译与重扫 |
| #23 | `openssl 0.10.68`，根 `Cargo.lock` | 同上 | 待编译与重扫 |
| #24 | `openssl 0.10.68`，根 `Cargo.lock` | 同上 | 待编译与重扫 |
| #25 | `openssl 0.10.68`，根 `Cargo.lock` | 同上 | 待编译与重扫 |
| #26 | `openssl 0.10.68`，根 `Cargo.lock` | 同上 | 待编译与重扫 |
| #28 | `openssl 0.10.68`，根 `Cargo.lock` | 同上 | 待编译与重扫 |
| #29 | `openssl 0.10.68`，根 `Cargo.lock` | 同上，满足最高 0.10.80 门槛 | 待编译与重扫 |
| #30 | `tokio 1.21.2`，`libs/virtual_display/Cargo.lock` | 独立锁按工作区重新解析到 1.44.2 | 待虚拟显示 Windows 编译 |
| #31 | `tokio 1.21.2`，`libs/virtual_display/Cargo.lock` | 同上 | 待虚拟显示 Windows 编译 |
| #32 | `remove_dir_all 0.5.3`，`libs/virtual_display/Cargo.lock` | 重新解析 protobuf-codegen/parse/tempfile 链，旧包从候选锁消失 | 待虚拟显示编译与重扫 |
| #33 | `time 0.1.44`，`libs/virtual_display/Cargo.lock` | 重新解析旧 hbb_common/chrono 链，旧 time 从候选锁消失 | 待虚拟显示编译与重扫 |
| #34 | `atty 0.2.14`，`libs/virtual_display/Cargo.lock` | A 组已移除根构建链，独立锁重新生成后不再包含 atty | 待虚拟显示编译与重扫 |
| #35 | `mio 0.8.5`，`libs/virtual_display/Cargo.lock` | 跟随 tokio 重新解析到 mio 1.0.3，未手改锁版本 | 待虚拟显示编译与重扫 |
| #36 | `protobuf 3.2.0`，`libs/virtual_display/Cargo.lock` | 重新解析到 3.7.2，与 codegen/parse 同步 | 待虚拟显示编译与重扫 |
| #37 | `tokio 1.21.2`，`libs/virtual_display/Cargo.lock` | 同 #30，独立锁到 1.44.2 | 待虚拟显示编译与重扫 |
| #38 | `bytes 1.2.1`，`libs/virtual_display/Cargo.lock` | 重新解析到 1.11.1 | 待虚拟显示编译与重扫 |
| #39 | `rand 0.8.5`，`libs/virtual_display/Cargo.lock` | 重新解析到 0.8.6，保留 0.6.5 未命中分支 | 待虚拟显示编译与重扫 |

## 扫描与证据规则

- 不使用 `dismiss`、`ignore` 或修改 Dependabot 规则来降低数量。
- 只有 GitHub 新扫描明确关闭对应告警，且 Windows 编译通过，才把该编号记为修复。
- 推送回执只作为扫描触发证据。此前授权回读曾得到 `state=open` 为 0 的快照，但 2026-12-20 UTC 的匿名复核返回 HTTP 401，所以当前开放数量记为“未取得授权回执”，不能宣称 0 条。未使用 dismiss 或 ignore。
- #12 的历史扫描快照标为关闭。仓库保留同版本兼容 fork 和上游安全修复说明，当前授权重扫和完整 Windows/Flutter 构建仍缺，若后续扫描重新报告则单独建立 GTK4 迁移任务。
