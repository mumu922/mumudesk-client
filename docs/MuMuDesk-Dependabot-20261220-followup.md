# Dependabot 29 条后续处理

本记录对应推送前仍开放的 29 条告警。A 组已经合入，当前表格不把 Cargo 锁解析或版本区间映射当成修复证据。每条都要等 GitHub 重新扫描和 Windows 编译结果确认。

| 编号 | 依赖与文件 | 已尝试路径 | 当前结论与卡点 |
| ---: | --- | --- | --- |
| #7 | `time 0.1.45`，根 `Cargo.lock` | 移除仅由 macOS `fruitbasket` 引入的旧链，Carbon 常量改为本地 `GURL` | 候选锁已移除。需要 Rust 1.89 Windows 编译和 macOS 条件编译检查 |
| #9 | `users 0.11.0`，根 `Cargo.lock` | 核对 `uzers 0.12.2` API，直接改两个依赖会触及 hbb_common 子模块。改为 `libs/users_fork`，保留 users API 并用 crates.io patch 指向维护 fork 快照 | 待 Windows 编译和扫描。不能只改锁文件 |
| #11 | `idna 0.5.0`，根 `Cargo.lock` | 将 `url` 解析到 2.5.6，带入 `idna 1.1.0` 和 ICU 依赖 | 待 URL 调用点编译与测试 |
| #12 | `glib 0.18.5`，根 `Cargo.lock` | 尝试单独升级到 glib 0.20，GTK 0.18 的类型体系不兼容。核对 GTK3 上游已归档 | 保留告警。安全修复需要完整 GTK4 迁移，涉及 gtk/gdk/gio/cairo/pango 和多个平台文件，不能伪造小版本升级 |
| #13 | `openssl 0.10.68`，根 `Cargo.lock` | 与同包告警合并升级到 0.10.80 | 待 Rust 1.89 Windows 编译 |
| #14 | `openssl 0.10.68`，根 `Cargo.lock` | 同上，使用 0.10.80 统一满足门槛 | 待编译与重扫 |
| #15 | `users 0.11.0`，根 `Cargo.lock` | 与 #9 同一维护 fork 路径，保留 Linux API imports | 待编译与重扫 |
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
- 推送回执只作为扫描触发证据。当前已知回执仍为 29 条，7 高、14 中、8 低。
- #12 保留为明确未修复项。若后续要处理，单独建立 GTK4 迁移任务，不和 Windows 核心连接改动混合。
