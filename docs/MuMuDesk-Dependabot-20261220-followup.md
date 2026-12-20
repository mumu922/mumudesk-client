# Dependabot 逐条后续处理

本记录保留推送前 29 条告警的逐条路径。授权扫描回执文件 `C:\Users\Administrator\Downloads\MuMuDesk-20261220-local\dependabot-b3cbeddfc.tsv` 显示 39 条均为 `fixed`，`open=0`，回执时间为 2026-12-20 09:33:39 UTC。该回执没有使用 `dismiss`、`ignore` 或修改规则。A 组和可升级链保留历史尝试与证据，Cargo 锁解析不能单独作为修复证据，完整 Flutter/发布构建仍需单独判定。

本机随后用匿名 REST 再读 `state=open` 返回 HTTP 401。该请求没有凭据，不能覆盖前述已保存的授权回执，也不能作为新的扫描结果。代码推送到 `c0f16060f2a47c8b05521ead73f7071a40a7b324` 后，授权 API 于 2026-12-20 09:55:46 UTC 再读仍为 `open=0,total=39,fixed=39`，原始回执保存在 `C:\Users\Administrator\Downloads\MuMuDesk-20261220-local\dependabot-c0f16060f.tsv` 和 `.txt`。当前文档同时保留本机库级检查的范围限制，不能把 Dependabot `open=0` 写成完整 Windows/Flutter 功能构建通过。

最终文档提交 `5c331d6c5581bab1523f958c758c0ca5610f1b81` 推送后，授权 API 于 2026-12-20 09:59:12 UTC 再读仍为 `open=0,total=39,fixed=39`，对应回执为 `C:\Users\Administrator\Downloads\MuMuDesk-20261220-local\dependabot-5c331d6c5.tsv` 和 `.txt`。

## 逐条核对与上游约束

下表对照[初始导出](MuMuDesk-Dependencies-20261220.md)的 B/C 组和主分支为 `b3cbeddfc` 时的授权 API 回执。按编号、包名、清单、严重度、公告编号及最低修复版逐条匹配，29 条均为 `fixed`。#7 至 #29 对应根 `Cargo.lock`，#30 至 #39 对应 `libs/virtual_display/Cargo.lock`。原始回执时间与新锁各分支见本机 `linux-check/alerts-29.tsv`。本表只描述这些告警的解决路径，整包与连接验收另见 [HANDOVER](../HANDOVER.md)。

| 编号 | 包与原版 → 当前 | 最低修复版 | 等级 | 尝试、约束和处理 | 核对范围 |
| ---: | --- | --- | --- | --- | --- |
| #7 | `time` 0.1.45 → 移除 | 0.2.23 | 中 | 移除 macOS 的 fruitbasket 依赖，Apple Event 的两个常量改用原值 GURL | macOS 树只余 time 0.3.47。未在 macOS 运行 URL 唤起 |
| #9 | `users` 0.11.0 → uzers 0.12.2 源码 | 无 | 中 | 原包无修复版。直接替换两处依赖会改 hbb_common 子模块，改用维护分支 uzers 0.12.2 的本地兼容包 | 两处组成员指针均用 read_unaligned。Linux 库类型检查退出 0 |
| #11 | `idna` 0.5.0 → 1.1.0 | 1.0.0 | 中 | 旧 url 2.5.2 引入 idna 0.5，升级 url 到 2.5.6 | 三个目标都解析到 idna 1.1.0，无 0.5 分支 |
| #12 | `glib` 0.18.5 → 0.18.5 回移修正 | 0.20.0 | 中 | gtk 0.18.1 约束 glib 0.18，直接升到 0.20 不满足。保留 GTK3 并移植上游两行修正 | 旧 fork 只改传参，Linux 报 E0596。补 let mut p 后库类型检查退出 0 |
| #13 | `openssl` 0.10.68 → 0.10.80 | 0.10.70 | 中 | select_next_proto 生命周期。按十条中的最高门槛统一升级 | Linux 树只含 0.10.80，Windows 树无此 crate |
| #14 | `openssl` 0.10.68 → 0.10.80 | 0.10.72 | 中 | Md 与 Cipher 的 fetch 生命周期。按十条中的最高门槛统一升级 | Linux 树只含 0.10.80，Windows 树无此 crate |
| #15 | `users` 0.11.0 → uzers 0.12.2 源码 | 无 | 高 | 原包无修复版。与 #9 共用 uzers 0.12.2 兼容实现，核对两个组列表函数 | 分别按 res 和 count 截断，避免将缓冲尾部的零计为组 0。Linux 库类型检查退出 0 |
| #16 | `crossbeam-channel` 0.5.13 → 0.5.15 | 0.5.15 | 中 | 同一 0.5 版本线升级，共用日志、托盘和窗口依赖 | 三个目标都只解析到 0.5.15 |
| #18 | `time` 0.3.36 → 0.3.47 | 0.3.47 | 中 | 时间库最低 Rust 版本提高到 1.88，仓库原 1.75 不满足。根清单提高到 1.88，Windows 用 1.89 | 三个目标都只解析到 0.3.47 |
| #19 | `rand` 0.9.2 → 0.9.3 | 0.9.3 | 低 | 只升级 0.9 分支，避免破坏仍用旧接口的调用方 | 三个目标均含 0.9.3，保留范围外的 0.6.5 |
| #20 | `rand` 0.8.5 → 0.8.6 | 0.8.6 | 低 | 在 0.8 分支内升级，单独核对 #19 的 0.9 分支 | 三个目标均含 0.8.6，无 0.8.5 |
| #21 | `openssl` 0.10.68 → 0.10.80 | 0.10.78 | 高 | PSK 与 cookie 回调返回长度。按十条中的最高门槛统一升级 | Linux 树只含 0.10.80，Windows 树无此 crate |
| #22 | `openssl` 0.10.68 → 0.10.80 | 0.10.78 | 高 | digest_final 输出长度。按十条中的最高门槛统一升级 | Linux 树只含 0.10.80，Windows 树无此 crate |
| #23 | `openssl` 0.10.68 → 0.10.80 | 0.10.78 | 高 | AES 密钥封装边界。按十条中的最高门槛统一升级 | Linux 树只含 0.10.80，Windows 树无此 crate |
| #24 | `openssl` 0.10.68 → 0.10.80 | 0.10.78 | 低 | PEM 口令回调长度。按十条中的最高门槛统一升级 | Linux 树只含 0.10.80，Windows 树无此 crate |
| #25 | `openssl` 0.10.68 → 0.10.80 | 0.10.78 | 高 | derive 输出缓冲区。按十条中的最高门槛统一升级 | Linux 树只含 0.10.80，Windows 树无此 crate |
| #26 | `openssl` 0.10.68 → 0.10.80 | 0.10.79 | 高 | OCSP 响应地址编码。按十条中的最高门槛统一升级 | Linux 树只含 0.10.80，Windows 树无此 crate |
| #28 | `openssl` 0.10.68 → 0.10.80 | 0.10.79 | 中 | 带填充的 AES 密钥封装。按十条中的最高门槛统一升级 | Linux 树只含 0.10.80，Windows 树无此 crate |
| #29 | `openssl` 0.10.68 → 0.10.80 | 0.10.80 | 中 | 就地更新缓冲区长度。按十条中的最高门槛统一升级 | Linux 树只含 0.10.80，Windows 树无此 crate |
| #30 | `tokio` 1.21.2 → 1.44.2 | 1.23.1 | 中 | 随虚拟显示的 hbb_common 重新解析 tokio，三项取最高门槛 1.38.2 | 两份锁和虚拟显示 Windows 树均为 1.44.2 |
| #31 | `tokio` 1.21.2 → 1.44.2 | 1.24.2 | 低 | 同一 tokio 升级同时覆盖 1.24.2 修复线 | 两份锁和虚拟显示 Windows 树均为 1.44.2 |
| #32 | `remove_dir_all` 0.5.3 → 移除 | 0.8.0 | 低 | protobuf-codegen、parse 重解至 3.7.2，tempfile 由 3.3.0 到 3.10.1 | 两份锁和虚拟显示 Windows 树均无 remove_dir_all |
| #33 | `time` 0.1.44 → 移除 | 0.2.23 | 中 | hbb_common 重新解析 chrono 到 0.4.41，移除旧 time 分支 | 虚拟显示历史锁与其 Windows 树均无 time 0.1 |
| #34 | `atty` 0.2.14 → 移除 | 无 | 低 | 无修复版。重解历史 hbb_common 日志链，配合 A 组移除构建 CLI 和日志默认功能 | 两份锁和虚拟显示 Windows 树均无 atty |
| #35 | `mio` 0.8.5 → 1.0.3 | 0.8.11 | 高 | tokio 升级带入 mio 1.0.3，没有改 rdev 源码 | 虚拟显示只含 1.0.3。Linux 的 rdev 另用 0.8.11，已达修复线 |
| #36 | `protobuf` 3.2.0 → 3.7.2 | 3.7.2 | 中 | protobuf、protobuf-codegen、protobuf-parse 统一升级，避免生成代码版本不匹配 | 两份锁和虚拟显示 Windows 树的三项均为 3.7.2 |
| #37 | `tokio` 1.21.2 → 1.44.2 | 1.38.2 | 低 | 核对 tokio 三条中的最高修复线 1.38.2 | 两份锁和虚拟显示 Windows 树均为 1.44.2 |
| #38 | `bytes` 1.2.1 → 1.11.1 | 1.11.1 | 中 | 随 hbb_common 和 tokio 重新解析 bytes 1.x | 两份锁和虚拟显示 Windows 树均为 1.11.1 |
| #39 | `rand` 0.8.5 → 0.8.6 | 0.8.6 | 低 | 单独更新 0.8 分支并核对其他分支 | 虚拟显示历史锁和 Windows 树仅含 0.8.6、0.9.3。0.6.5 仅见于根锁 |

### 兼容分支与目标平台

- **#9、#15**。[base](../libs/base/Cargo.toml) 与 hbb_common 在 Linux 都要求 `users 0.11`。根清单用本地路径同时替换这两项，包名、库名和兼容版本沿用 users 0.11.0。[维护分支 uzers 0.12.2](https://crates.io/crates/uzers/0.12.2) 的 6 个 src 文件逐个比对，统一换行后全部相同。[成员指针读取](../libs/users_fork/src/base.rs#L305)和[两条分组路径](../libs/users_fork/src/base.rs#L765)分别对应 [RUSTSEC-2023-0059](https://rustsec.org/advisories/RUSTSEC-2023-0059.html) 与 [RUSTSEC-2025-0040](https://rustsec.org/advisories/RUSTSEC-2025-0040.html)。`group_access_list` 在第 765 行按实际返回数量截断，`get_user_groups` 在第 819 行按输出数量截断。
- **#12**。Linux 的 GTK3、GDK、GIO 等依赖 glib 0.18 系列。仅添加 0.20 会留下原依赖。采用本地 glib 0.18.5 兼容分支，按 [上游修复](https://github.com/gtk-rs/gtk-rs-core/pull/1343)同步[声明和传参](../libs/glib_fork/src/variant_iter.rs#L120)。与 crates.io 0.18.5 比较 94 个 src 文件及 Cargo.toml，只有两行差异。`VariantStrIter::impl_get` 与 0.20.0 原版统一换行后相同。GStreamer 0.16 路径的 glib 0.10.3 在本条范围外。
- **OpenSSL**。十条使用同一个 Rust crate 的 0.10.80，最低 Rust 1.80。Linux 反查为 rustdesk 和 native-tls，Windows MSVC 依赖树未选择它。此处只核对版本与依赖路径。没有做 Linux 整机编译，也没有把 Windows 原生库编译算作 OpenSSL 的运行验证。
- **虚拟显示**。Cargo 1.89 的 `cargo locate-project --manifest-path libs/virtual_display/Cargo.toml --workspace` 返回仓库根清单。Windows 构建读取根锁。对独立历史锁按 TOML 读取，并与虚拟显示目标树交叉比对，不能用工作区编译宣称独立历史锁已单独构建。

### 2026-12-20 09:41 UTC 本机复核

1. 使用 `cargo tree --offline --locked --target <目标> --features flutter,hwcodec,vram -e normal,build`，三个目标 `x86_64-pc-windows-msvc`、`x86_64-unknown-linux-gnu`、`x86_64-apple-darwin` 均退出 0。users 和 glib 两个兼容分支只在上述 Linux 目标树中出现。此前 Windows 的 `--no-default-features` 检查不能验证这两个分支。
2. Windows 主机从独立临时目录读取 Rust 1.89.0 的 Linux 标准库、Debian 12 的 GLib 2.74.6 开发包和 pkgconf 元数据。用原锁执行 `cargo check --offline --locked --target x86_64-unknown-linux-gnu -p users -p glib@0.18.5 --lib`。将 glib 指向 `ae8f2ecda` 旧源时，`variant_iter.rs:126` 报 E0596，退出 101。补正可变绑定后退出 0，两个库均生成 .rmeta。glib 有 31 条生命周期写法警告。此项仅验证两个 Linux 目标库的类型，未链接、未执行桌面或 GTK 运行时测试。
3. 本机 `Downloads/MuMuDesk-20261220-local/linux-check/` 下有复核命令、`before.log`、`check.log`、`artifacts-filtered.json`、三份目标树、`upstream-diff.txt` 和输入 SHA-256。下载的 Rust 标准库按本机工具链清单核对，三个上游 crate 按 crates.io 索引核对。Cargo 锁与子模块均未手改。

## 扫描与证据规则

- 不使用 `dismiss`、`ignore` 或修改 Dependabot 规则来降低数量。
- 只有 GitHub 新扫描明确关闭对应告警，且 Windows 编译通过，才把该编号记为修复。
- 推送回执只作为扫描触发证据。此前授权回读曾得到 `state=open` 为 0 的快照，但 2026-12-20 UTC 的匿名复核返回 HTTP 401，所以当前开放数量记为“未取得授权回执”，不能宣称 0 条。未使用 dismiss 或 ignore。
- #12 的历史扫描快照标为关闭。仓库保留同版本兼容 fork 和上游安全修复说明，当前授权重扫和完整 Windows/Flutter 构建仍缺，若后续扫描重新报告则单独建立 GTK4 迁移任务。
