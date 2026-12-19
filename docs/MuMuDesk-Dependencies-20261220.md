# 沐木远控依赖告警基线

GitHub 导出文件落盘于北京时间 2026-12-20 07:04:51。比对提交 `29a4108edd34026160192b2daf4ec60df10d6b58`，三个清单与取证时的工作树一致。该表记录修复前状态，不代表后续重扫结果。

- 共 39 条 open，12 条高、16 条中、11 条低。A 组 10 条，B 组 13 条，C 组 16 条。4 条未提供修复版本。
- 签名清单 6 条都仍命中。requests 固定 2.32.5，低于 2.33.0。urllib3 固定 2.6.3，最高要求 2.8.0。其余三个 Python 包在该导出中没有 open 项。
- 根 Cargo.lock 23 条，虚拟显示独立锁 10 条。按各记录给出的清单路径、包名、版本范围匹配，39 条均找到唯一命中版本。比较 Rust 版本号时忽略加号后的构建元数据，表中保留完整锁定值。
- 最低修复版按每条 GitHub 回执列出。同一包多条时应满足所有适用门槛。无修复版表示本次 GitHub 导出未给出版本，需要更换或移除实际依赖路径。表中约束来自仓库和本地 Cargo 索引，未经编译判定。
- 原始清单 `alerts-open.json` 的 SHA-256 为 `c37ff634876118fb3e41b1e8410d9fcce5c0e3c19966dc4fdc98bed641ea7202`。

## 按处理顺序核对

| 组 | 编号 | 包 | 锁定命中版 | 最低修复版 | 等级 | 清单 | GitHub 范围 | GHSA | 约束 |
| --- | ---: | --- | --- | --- | --- | --- | --- | --- | --- |
| A | #1 | `requests` | `2.32.5` | `2.33.0` | 中 | `.github/requirements/sign-files.txt` | `< 2.33.0` | `GHSA-gc5v-m9x4-r6x2` | 固定为 2.32.5，须连同 urllib3 校验 wheel 哈希 |
| A | #2 | `urllib3` | `2.6.3` | `2.7.0` | 高 | `.github/requirements/sign-files.txt` | `>= 1.23, < 2.7.0` | `GHSA-qccp-gfcp-xxvc` | 此文件的五条合并门槛为 2.8.0 |
| A | #3 | `urllib3` | `2.6.3` | `2.7.0` | 高 | `.github/requirements/sign-files.txt` | `>= 2.6.0, < 2.7.0` | `GHSA-mf9v-mfxr-j63j` | 此文件的五条合并门槛为 2.8.0 |
| A | #4 | `urllib3` | `2.6.3` | `2.8.0` | 高 | `.github/requirements/sign-files.txt` | `>= 1.26.0, < 2.8.0` | `GHSA-8988-9cw3-xx77` | 此文件的五条合并门槛为 2.8.0 |
| A | #5 | `urllib3` | `2.6.3` | `2.8.0` | 高 | `.github/requirements/sign-files.txt` | `>= 1.10.3, < 2.8.0` | `GHSA-vxq7-64xx-v4gw` | 此文件的五条合并门槛为 2.8.0 |
| A | #6 | `urllib3` | `2.6.3` | `2.8.0` | 中 | `.github/requirements/sign-files.txt` | `>= 2.6.2, < 2.8.0` | `GHSA-gh4c-6fx4-qh6g` | 此文件的五条合并门槛为 2.8.0 |
| A | #8 | `atty` | `0.2.14` | **无修复版** | 低 | `Cargo.lock` | `<= 0.2.14` | `GHSA-g98v-hv3f-hcfr` | bindgen 0.59 默认功能 → clap 与 env_logger 均引用 |
| A | #10 | `libgit2-sys` | `0.14.2+1.5.1` | `0.16.2` | 高 | `Cargo.lock` | `< 0.16.2` | `GHSA-22q8-ghmq-63vf` | 同一条 git2 构建链，须联动升级 |
| A | #17 | `git2` | `0.16.1` | `0.20.4` | 低 | `Cargo.lock` | `< 0.20.4` | `GHSA-j39j-6gw9-jw6h` | keepawake → shadow-rs 锁 0.16，需先改上游链 |
| A | #27 | `rpassword` | `2.1.0` | `7.5.0` | 低 | `Cargo.lock` | `<= 7.4.0` | `GHSA-2p6r-x3vv-xqm2` | scrap 示例 → quest 0.3，无法只换该包 |
| B | #7 | `time` | `0.1.45` | `0.2.23` | 中 | `Cargo.lock` | `>= 0.1.0, < 0.2.0` | `GHSA-wcg3-cvx6-7396` | 仅 macOS fruitbasket 0.10 引入，跨 minor，须移除旧链或迁移 |
| B | #16 | `crossbeam-channel` | `0.5.13` | `0.5.15` | 中 | `Cargo.lock` | `>= 0.5.12, < 0.5.15` | `GHSA-pg9f-39pc-qf8g` | flexi_logger、muda、tao、tray-icon 共用，0.5.15 支持 Rust 1.60 |
| B | #18 | `time` | `0.3.36` | `0.3.47` | 中 | `Cargo.lock` | `>= 0.3.6, < 0.3.47` | `GHSA-r6v5-fh4h-64xc` | 0.3.47 需 Rust 1.88，当前 1.75 不足 |
| B | #30 | `tokio` | `1.21.2` | `1.23.1` | 中 | `libs/virtual_display/Cargo.lock` | `>= 1.21.0, < 1.23.1` | `GHSA-7rrj-xr53-82p7` | 旧锁三条合并门槛 1.38.2，根锁已为 1.44.2 |
| B | #31 | `tokio` | `1.21.2` | `1.24.2` | 低 | `libs/virtual_display/Cargo.lock` | `>= 1.21.0, < 1.24.2` | `GHSA-4q83-7cq4-p6wg` | 旧锁三条合并门槛 1.38.2，根锁已为 1.44.2 |
| B | #32 | `remove_dir_all` | `0.5.3` | `0.8.0` | 低 | `libs/virtual_display/Cargo.lock` | `< 0.8.0` | `GHSA-mc8h-8q98-g5hr` | 旧 protobuf-codegen/parse → tempfile 3.3.0 |
| B | #33 | `time` | `0.1.44` | `0.2.23` | 中 | `libs/virtual_display/Cargo.lock` | `>= 0.1.0, < 0.2.0` | `GHSA-wcg3-cvx6-7396` | 旧 hbb_common → chrono，按当前依赖图重解 |
| B | #34 | `atty` | `0.2.14` | **无修复版** | 低 | `libs/virtual_display/Cargo.lock` | `<= 0.2.14` | `GHSA-g98v-hv3f-hcfr` | 旧 hbb_common → env_logger 引入，联动 A 组 |
| B | #35 | `mio` | `0.8.5` | `0.8.11` | 高 | `libs/virtual_display/Cargo.lock` | `>= 0.7.2, <= 0.8.10` | `GHSA-r8w9-5wcg-vfj7` | 旧 tokio 引入，根锁 0.8.11 不在本条范围 |
| B | #36 | `protobuf` | `3.2.0` | `3.7.2` | 中 | `libs/virtual_display/Cargo.lock` | `< 3.7.2` | `GHSA-2gh3-rmm4-6rq5` | 与 codegen/parse 同步，根锁已为 3.7.2 |
| B | #37 | `tokio` | `1.21.2` | `1.38.2` | 低 | `libs/virtual_display/Cargo.lock` | `>= 0.2.5, < 1.38.2` | `GHSA-rr8g-9fpq-6wmg` | 旧锁三条合并门槛 1.38.2，根锁已为 1.44.2 |
| B | #38 | `bytes` | `1.2.1` | `1.11.1` | 中 | `libs/virtual_display/Cargo.lock` | `>= 1.2.1, < 1.11.1` | `GHSA-434x-w66g-qw3r` | 旧锁 1.2.1，根锁已达 1.11.1 |
| B | #39 | `rand` | `0.8.5` | `0.8.6` | 低 | `libs/virtual_display/Cargo.lock` | `>= 0.7.0, < 0.8.6` | `GHSA-cq8v-f236-94qc` | 旧 hbb_common 的依赖，根锁也需升 0.8 分支 |
| C | #9 | `users` | `0.11.0` | **无修复版** | 中 | `Cargo.lock` | `<= 0.11.0` | `GHSA-jcr6-4frq-9gjj` | Linux 的 base 与 hbb_common，需两处协同替换 |
| C | #11 | `idna` | `0.5.0` | `1.0.0` | 中 | `Cargo.lock` | `< 1.0.0` | `GHSA-h97m-ww89-6jmq` | 由 url 2.5.2 引入，升级 url 并核对 ICU 依赖 |
| C | #12 | `glib` | `0.18.5` | `0.20.0` | 中 | `Cargo.lock` | `>= 0.15.0, < 0.20.0` | `GHSA-wrw7-89jp-8q8g` | GTK 0.18 系列，0.10.3 不在本条范围 |
| C | #13 | `openssl` | `0.10.68` | `0.10.70` | 中 | `Cargo.lock` | `>= 0.10.0, < 0.10.70` | `GHSA-rpmj-rpgj-qmpm` | 同包最高门槛 0.10.80，需 Rust 1.80 |
| C | #14 | `openssl` | `0.10.68` | `0.10.72` | 中 | `Cargo.lock` | `>= 0.10.39, < 0.10.72` | `GHSA-4fcv-w3qc-ppgg` | 同包最高门槛 0.10.80，需 Rust 1.80 |
| C | #15 | `users` | `0.11.0` | **无修复版** | 高 | `Cargo.lock` | `>= 0.8.0, <= 0.11.0` | `GHSA-m65q-v92h-cm7q` | Linux 的 base 与 hbb_common，需两处协同替换 |
| C | #19 | `rand` | `0.9.2` | `0.9.3` | 低 | `Cargo.lock` | `>= 0.9.0, < 0.9.3` | `GHSA-cq8v-f236-94qc` | 仅升级本条命中的同一 minor，未命中 0.6.5 |
| C | #20 | `rand` | `0.8.5` | `0.8.6` | 低 | `Cargo.lock` | `>= 0.7.0, < 0.8.6` | `GHSA-cq8v-f236-94qc` | 仅升级本条命中的同一 minor，未命中 0.6.5 |
| C | #21 | `openssl` | `0.10.68` | `0.10.78` | 高 | `Cargo.lock` | `>= 0.9.24, < 0.10.78` | `GHSA-hppc-g8h3-xhp3` | 同包最高门槛 0.10.80，需 Rust 1.80 |
| C | #22 | `openssl` | `0.10.68` | `0.10.78` | 高 | `Cargo.lock` | `>= 0.10.39, < 0.10.78` | `GHSA-ghm9-cr32-g9qj` | 同包最高门槛 0.10.80，需 Rust 1.80 |
| C | #23 | `openssl` | `0.10.68` | `0.10.78` | 高 | `Cargo.lock` | `>= 0.10.24, < 0.10.78` | `GHSA-8c75-8mhr-p7r9` | 同包最高门槛 0.10.80，需 Rust 1.80 |
| C | #24 | `openssl` | `0.10.68` | `0.10.78` | 低 | `Cargo.lock` | `>= 0.9.0, < 0.10.78` | `GHSA-xmgf-hq76-4vx2` | 同包最高门槛 0.10.80，需 Rust 1.80 |
| C | #25 | `openssl` | `0.10.68` | `0.10.78` | 高 | `Cargo.lock` | `>= 0.9.27, < 0.10.78` | `GHSA-pqf5-4pqq-29f5` | 同包最高门槛 0.10.80，需 Rust 1.80 |
| C | #26 | `openssl` | `0.10.68` | `0.10.79` | 高 | `Cargo.lock` | `>= 0.9.7, < 0.10.79` | `GHSA-xp3w-r5p5-63rr` | 同包最高门槛 0.10.80，需 Rust 1.80 |
| C | #28 | `openssl` | `0.10.68` | `0.10.79` | 中 | `Cargo.lock` | `>= 0.10.0, < 0.10.79` | `GHSA-xv59-967r-8726` | 同包最高门槛 0.10.80，需 Rust 1.80 |
| C | #29 | `openssl` | `0.10.68` | `0.10.80` | 中 | `Cargo.lock` | `>= 0.10.50, < 0.10.80` | `GHSA-phqj-4mhp-q6mq` | 同包最高门槛 0.10.80，需 Rust 1.80 |

## 处理边界

- A 组覆盖签名和根锁的构建、示例依赖。保留安装时的哈希校验。签名工具链改动后需要验证实际锁定 wheel 能完整安装。
- B 组包含虚拟显示独立锁的全部记录。根锁中两条 time 分开处理，#7 跨 minor 且来自 macOS，#18 需先解决 Windows Rust 版本门槛。它们不能靠单次同版本线更新同时消除。
- C 组按实际触发的分支修复。glib 0.10.3、rand 0.6.5、mio 0.8.11、protobuf 3.7.2 及根锁中 bytes 1.11.1、tokio 1.44.2 均未命中本次相应条目。不要为同名不同分支扩大 Windows 核心改动。
- Cargo 1.75 的 locate-project --workspace 对 libs/virtual_display 和 libs/portable 都返回根 Cargo.toml。Windows 现用根锁，虚拟显示的独立历史锁不参与该工作区构建。若需保留独立锁，在仓库外按现有相对路径及真实上游补丁构造仅含显示库和其 dylib 的临时工作区，使用 Cargo 解析生成并以 --locked 回读。禁止手改版本号。
- 核对依据为 Cargo.toml 第 9、221–222 行、.github/workflows/mumudesk-windows.yml 第 20 行，以及 hbb_common 子模块 4aa4ed26519b15ede45ca3fa5b955c687b4cd3ae。修复结果需另取正式分支重扫回执和分组构建、连接测试证据。
