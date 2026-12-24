# 沐木远控交接

## v1.1.13-rc15 源码候选（2026-12-24）

本候选基于 `v1.1.13-rc9` 的干净提交继续修复。rc9 标签保留不覆盖，本轮因新增代码改动递增为 rc15。尚未生成或发布二进制资产，真机和生产验收仍未完成。

### 本轮代码与本机验证

- GitHub Actions 路径扫描改用 `-Allowlist`，便携包先复制到只含单个文件的隔离目录再扫描，避免递归扫描整个 release 目录。发布前扫描只允许固定哈希的第三方文件，不对白名单外的自有文件放行。
- 后端 `ServerHarness.call_raw` 返回真实响应头，静态安全头测试已纳入完整套件。`cd web/backend && python -B -m unittest discover -s tests -v` 结果为 28/28。
- Web 网关返回 404 时显示“生产 Web 远控网关未配置，无法连接”，不使用 fake gateway 伪造可用状态。Node 会话测试包含该错误路径。
- Windows 视频代码记录实际 `dmDisplayFrequency`，目标 FPS 按显示器实际刷新率封顶。静态屏 ABR 增加保守恢复日志。Texture/RawImage 缩放默认改为 `FilterQuality.medium`。当前默认虚拟显示实现是 Amyuni，驱动分支会忽略高刷 modes，本候选不宣称 120/144/165/240Hz 支持，实际模式必须以 Windows 回读为准。
- 打包路径清洗覆盖单文件虚拟显示 DLL 和便携自解压 packer，新增单文件清洗回归测试。视频 QoS 将请求帧率按当前显示刷新率封顶，捕获预算在绝对定拍完成后立即计算，避免 HDR/显示检查消耗本帧预算。
- rc7、rc8、rc9 标签均已保留且未覆盖。rc9 没有独立二进制资产，本候选不会补造 rc9 包。
- Web Gateway 路由尚未在后端实现，Web 页面保持明确的“生产 Web 远控网关未配置，无法连接”状态，不使用 fake gateway，也不宣称 Web 可用。
- 路径扫描现在输出 `SCAN_FILES` 和 `EXIT_CODE`，并继续对分发目录、MSI 管理员提取目录、隔离 portable 三处执行实际扫描。
- 研究结论保留：CrossDesk 仅作 144Hz/MiniRTC 参考，Airhand 仅作 QUIC/在途字节上限参考，Selkies 仅作 Linux Web 参考，cortendesk/rdweb 仅作 hbbs WebSocket bridge 参考，SudoVDA/MttVDD 仅作虚拟显示驱动参考。它们的代码、驱动和协议未直接复制，当前决定仍是 Web Gateway 未配置、Amyuni 高刷不宣称。

### 未验证

- 尚未完成 Windows MSI/便携包构建、SHA256SUMS、GitHub Pre-release 和安装生命周期验证。
- 双机性能、Web 首帧/键鼠/剪贴板、UAC 安全桌面、被控浮条、贡献节点真实流量积分、生产部署、热切换、手柄、文件落盘、权限撤销、无人值守均未真机验证。
- 系统代理仍只支持配置的 SOCKS/HTTP 代理，未证明读取 Windows 系统代理。
- 本机 Rust 视频定向测试未能编译到断言阶段，环境缺少 `VCPKG_ROOT`，`magnum-opus`/`scrap` build.rs 直接失败。该结果是构建环境阻断，不代表源码测试通过。

### 当前资产

未生成 `MuMuDesk-1.1.13-rc15-windows-x86_64-install.msi`、便携包或 `SHA256SUMS.txt`。README 不把这些未生成文件当作可下载资产。

### 本轮已验证

- 版本源为 `1.1.13-rc15`，Windows 数字版本为 `1.1.13.615`。MSI 尚未生成，因此 MSI 属性未验证。
- Python 版本/路径清洗回归 10/10，Web 定向测试 17/17，后端完整测试 28/28。
- Rust 视频测试未进入断言阶段，因环境缺少 `VCPKG_ROOT` 被 `magnum-opus`/`scrap` build.rs 阻断。

### 仍未通过或未验证

- 未创建 rc10 Release。rc11 bridge 已通过，但 Windows 构建在路径清洗命令处失败，原因是 build.py 通过 os.system 拼接带引号的 Python 命令导致 Windows 路径语法错误。本轮改用 subprocess 参数数组，并将构建期扫描限制为实际打包的 librustdesk.dll，发布后的 dist/MSI/portable 仍做完整扫描。rc13 已完成编译和便携打包，但 WiX v7 因未显式接受 OSMF EULA 报 WIX7015，未生成 MSI。rc14 在 WiX build 命令加入 -acceptEula wix7，已真实生成并校验 MSI，但 release verifier 因 preprocess.py 修改 tracked WiX 源文件而拒绝脏工作树。本轮在 verifier 前恢复这些构建期修改，再递增为 rc15。rc10 的 GitHub Actions 已启动，但 bridge 生成因 Cargo.lock v4 与 Rust 1.75 不兼容而 exit 101，Windows 因等待 bridge 失败跳过打包。本轮已把 bridge 工具链升到 Rust 1.89，等待 rc11 构建回读。Windows 干净安装、覆盖升级、配置/地址簿保留、自动重启、失败回滚、卸载和便携替换没有在独立 Windows 环境完成。
- 双机拖动/滚动/视频/游戏性能指标，生产 Web 首帧键鼠剪贴板、贡献节点真实流量积分、UAC 安全桌面和被控浮条均没有新的真机证据，不能写成通过。
- 视频动态 FPS 热重配、ABR clamp 详细遥测和失败退避仍未在本轮修改，继续保留未通过状态。
- 仓库隔离 SQLite 的积分兑换接口返回 `source=local-isolated`，不能替代 Lux 生产积分、贡献和目录回执。生产部署没有在本轮执行。
- 更新器会使用 MuMuDesk 配置中的 SOCKS/HTTP 代理，当前没有证明它会读取 Windows 系统代理设置。本轮未完成“直连失败、仅系统代理可用”环境的实测，因此不宣称系统代理支持；需要系统代理支持时应继续单独实现和验证。

## v1.1.13-rc4 Windows 预发布（2026-12-23）

[构建提交 46942f9a3](https://github.com/mumu922/mumudesk-client/commit/46942f9a3291e8265add5f3d400b6429a18f242c) · [GitHub Pre-release](https://github.com/mumu922/mumudesk-client/releases/tag/v1.1.13-rc4) · 构建时间为北京时间 2026-12-23 16:23。产品版本为 `1.1.13-rc4`，协议基准保持 `1.5.1`。GitHub 标记为 `prerelease=true`、`draft=false`，Latest 保持 `v1.1.12`。本轮未发布稳定版。

**rc3 只有代码提交 `14c8982fe`，没有可交付的候选包，也没有创建预发布。rc4 已取代 rc3，未补造或覆盖任何旧包。**

### 交付文件与构建证据

候选目录为 `C:\Users\Administrator\Downloads\MuMuDesk-1.1.13-rc4-stage`。本机核对记录位于同级 `MuMuDesk-1.1.13-rc4-evidence`。发布资产仅以下三件。MSI 和便携启动器均未做代码签名。

| 资产 | 字节数 | SHA-256 |
| --- | ---: | --- |
| [MuMuDesk-1.1.13-rc4-windows-x86_64-install.msi](https://github.com/mumu922/mumudesk-client/releases/download/v1.1.13-rc4/MuMuDesk-1.1.13-rc4-windows-x86_64-install.msi) | 65077248 | `07f9107d9987da12ec6180c63412349e8f140c56f264e30608c583c345d4e969` |
| [MuMuDesk-1.1.13-rc4-windows-x86_64-portable.exe](https://github.com/mumu922/mumudesk-client/releases/download/v1.1.13-rc4/MuMuDesk-1.1.13-rc4-windows-x86_64-portable.exe) | 66092544 | `1416920509de91d8a0e907591e127a901e84d66a0999c690d5f05d060bc8c34c` |
| [SHA256SUMS.txt](https://github.com/mumu922/mumudesk-client/releases/download/v1.1.13-rc4/SHA256SUMS.txt) | 227 | `7d5c02b91ca64bf3a23864a61629b3d4945d672cd0f900a77514b2f62b2b2c92` |

- 北京时间 16:34:38 公开预发布。再次从三个公开直链下载，均为 HTTP 200。逐一核对字节数、本地与下载文件 SHA-256、GitHub 资产摘要，再用下载的清单核对两个包，全部一致。留存 `github-release.json`、`public-roundtrip.log`、`public-manifest-check.log`、`public-product-audit.log`。
- WiX 生成的安装包经 `msiexec /a` 管理员提取，退出码为 0。分发目录、MSI 提取目录、便携包解压内容各有 123 个应用文件、127842568 字节，三个来源的相对路径、文件长度及 SHA-256 逐一一致。核对了 37 项必需组件及 3 个驱动安装器的固定哈希。包含多窗口 DLL、虚拟显示、ViGEmBus、USB/IP、OpenSSH、打印驱动与适配器、许可文件。安装映射未引用打包机绝对路径、带引号路径或父目录，未发现 SED 或 IExpress。部分二进制有编译调试路径文本，未改写二进制。见 `payload-verification.log`。
- `msi-properties-tables.log` 对照了已发布 rc2 与 rc4 的 Windows Installer 数据库。开始菜单、桌面快捷方式为 MuMuDesk，服务显示名为 MuMuDesk Service。旧版移除位于安装事务内，启动操作位于提交后。数据库检查无法证明实际覆盖升级或回滚成功。
- 本机 Flutter 调用 rc4 Release DLL 与公开 GitHub 联调。首次预发布回读仍返回 rc2，随后重查已返回 rc4。复查时正式通道返回 v1.1.12，RC 返回 v1.1.13-rc4，Beta 无包且明确显示检查阶段原因。一次检查从发起至确认取消为 9 ms。点击取消、收到回执、再点检查均可见反馈。见 `ffi-post-first-read.log`、`ffi-post-release.log`、`ffi-click-live.log`，截图为 `ui-01-checking.png`、`ui-02-result.png`、`ui-03-cancelling.png`、`ui-04-cancelled.png`。截图范围为组件和实际 DLL 联调，未安装覆盖当前客户端。
- 从已发布 rc2 的 MSI 提取旧版核心，使用原版更新接口查询 RC 通道。发布前返回 rc2，发布后返回 `available`、`v1.1.13-rc4`、66092544 字节和与上表一致的便携包摘要。测试宿主走便携路径，未实际执行更新。见 `rc2-precheck.log` 和 `rc2-detects-rc4.log`。

### 版本与更新

- 旧版显示问题已定位。使用与 GitHub 摘要相符的 rc2 MSI 回读，主程序和核心均含 rc2，界面文件 `data/app.so` 中只有 rc1。旧界面用 rc1 作为缺省值。rc4 从 `MUMUDESK_VERSION` 注入版本，原生元数据作为回退。界面分别列出运行版本和更新通道。通道初始值为正式版，用户可切换至 RC 或 Beta，切换本身不改变已安装版本。
- 本轮核对了更新器原生版本、Flutter 构建参数与 AOT、设置和关于页共用的版本来源、主 EXE、便携 EXE、MSI 和 GitHub 标签。PE 的 FileVersion 与 ProductVersion 字符串均为 `1.1.13-rc4`，四段数值均为 `1.1.13.604`。关于页的构建提交为 `46942f9`，北京时间由构建时生成，缺字段标出原因。
- MSI 使用 WiX 7.0.1。传入基础版本 `--version 1.1.13`，应用名、制造商均指定为 `MuMuDesk`，输入文件为 `MuMuDesk.exe`。成品数据库回读的 ProductName 和 Manufacturer 均为 `MuMuDesk`，ProductVersion 为纯数字 `1.1.13604`，UpgradeCode 为 `{4F4E3C75-2A65-4E9D-9CB7-4CE5D5C03F33}`，与已发布 rc2 一致。完整版本另存为属性 `MUMUDESK_PRODUCT_VERSION=1.1.13-rc4`。
- Windows Installer 仅按三段数字排序。第三段采用补丁号 × 1000 加序号。Beta 使用 1–499，RC 使用 601–998，正式版使用 999。rc2 的历史值 `1.1.13` 小于 rc4 的 `1.1.13604`。新规则在当前主、次版本下最多容纳补丁号 64，超界拒发。此处验证数字顺序，真实升级保留情况待测。
- 点击检查立即显示文字和进度。每个任务独立编号，检查、下载、校验均可取消。界面收到原任务的结束回执后才切通道或显示已取消。安装一旦开始，禁用取消和切换，显示“正在安装，不可取消”。错误按阶段显示一次。无更新时不下载清单。

### 本机回归结果

| 范围 | 本轮验证 |
| --- | --- |
| Rust 更新器，11 项 | 保留两项资产名、版本和下载地址核对。将三项旧测试改为直接验证行为，另增六项。覆盖直接执行 `run` 的 stage/apply 路由、任务占用与旧编号隔离、安装与取消的 24 轮并发竞争、三通道与非法标签、无新版本不取清单、HTTP 挂起取消、接收 4/12 字节时取消并清理 `.part`、下载后摘要正确与错误两条路径、64 MiB 校验开始后中断。 |
| Flutter 更新卡，9 项 | 点击立即反馈且等待取消回执，检查或下载中切换通道分别等待，取消异常解锁且旧回执不覆盖重试，同编号异步取消兜底，错误阶段只显示一次，安装锁定，进度采样失败后恢复并处理安装抢先开始，离开页面取消本任务。 |
| Flutter 版本与设置，6 项 | 已装版本和订阅独立，缺少注入值时读取原生版本，异常字段显示原因。另回归原有设置布局三项。静态分析无错误和警告，保留 17 条旧提示。 |
| MSI 与版本脚本，7 项 | 属性遗漏和错值、主文件和计数错误、事务升级与快捷方式、PE/MSI 跨通道排序、非法版本和越界、Runner 数字回退值过期、覆盖版本或标签不匹配及无效提交。 |
| 实际打包入口，5 项反例 | 分别漏传数字版本、传入带后缀数字版、漏传应用名、漏传制造商、误用 rc2 主程序，全部拒绝，没有输出 MSI。 |
| 发布工作流 | `actionlint` 通过。本轮实际发布由本机 Windows 构建并经 GitHub CLI 上传，未用 Actions 做功能验收。 |

### 回归面与未验项

- `src/mumudesk/update.rs` 负责更新任务、可取消的传输和摘要校验、安装交接与错误分段。`src/flutter_ffi.rs` 对齐带任务号的开始、执行、进度和取消接口。`src/hbbs_http.rs`、`src/hbbs_http/http_client.rs` 只给 Windows 更新器增加支持取消的 HTTPS 客户端，沿用 MuMuDesk 配置中的代理；Windows 系统代理读取未在本轮验证。
- `flutter/lib/desktop/mumudesk/` 下的 `mumudesk_update.dart`、`mumudesk_settings.dart`、`mumudesk_theme.dart`、`mumudesk_shell.dart` 及 `flutter/lib/desktop/pages/install_page.dart` 分别负责状态回执、设置和关于页、统一版本来源、侧栏与安装界面显示。保留客户端与 Web 一键反馈，本轮未修改或部署 Web 和服务端。
- `MUMUDESK_VERSION`、`flutter/pubspec.yaml`、`flutter/windows/runner/Runner.rc`、`libs/portable/Cargo.toml`、`Cargo.lock` 和根目录、便携包的两个 `build.rs` 同步产品及 PE 版本，注入可核对的构建信息。`build.py`、`res/msi/preprocess.py`、`.github/workflows/mumudesk-windows.yml` 使用版本与打包校验脚本，避免错包和错误标签进入发布页。
- **未验证** Windows 实装、覆盖升级、自动关闭旧进程和服务、保留配置/地址簿/账号、自动重启、失败回滚、卸载和便携替换。管理员提取不会验证安装生命周期。
- **待 JI 真机验收** 1080p 双机拖动、滚动、视频和游戏，30 秒均值 ≥55 FPS、1% Low ≥48 FPS、p99 延迟 ≤25 ms、2 秒内 ≥6000 kbps，需同秒采集、编码、传输和解码日志。本轮没有修改视频模块，无 rc4 真机性能结论。
- **仍未通过** UAC 安全桌面与输入同步、生产 Web 同会话首帧及键鼠剪贴板、贡献节点真实中转流量与积分结算、被控浮条收起/展开/拖动证据。未动生产服务器和签名目录。

---

以下为历史版本记录，仅适用于各自构建。

## v1.1.13-rc2 预发布候选（2026-12-22）

本轮代码继续基于 `e3a006965`，产品版本升为 `1.1.13-rc2`。当前代码提交为 `121d2e1b5`。已生成独立候选包并创建 GitHub 预发布，发布链支持 `X.Y.Z`、`-rcN`、`-betaN` 标签并自动判定预发布状态。新增一键反馈和诊断收集，后端接口与管理员反馈中心已接入。v1.1.13 稳定版仍未发布。

### 本轮代码专项已验证

GitHub 资产：

- [v1.1.13-rc2 预发布](https://github.com/mumu922/mumudesk-client/releases/tag/v1.1.13-rc2)
- [v1.1.13-rc1 预发布](https://github.com/mumu922/mumudesk-client/releases/tag/v1.1.13-rc1)
- [v1.1.12 稳定版补发](https://github.com/mumu922/mumudesk-client/releases/tag/v1.1.12)
- [v1.1.11 稳定版补发](https://github.com/mumu922/mumudesk-client/releases/tag/v1.1.11)

| 项目 | 范围与证据 |
| --- | --- |
| 客户端诊断反馈 | Rust/Flutter 代码与定向检查。收集最近 7 天日志，清理旧日志，限制单文件/总包大小，脱敏密码、令牌、授权字段，panic 自动保存 backtrace。设置页和关于页可预览、导出或上传。Flutter analyzer 通过。 |
| Web 诊断反馈 | Web 组件范围。记录信令、ICE/连接状态、首帧、FPS/码率/延迟、键鼠和剪贴板事件，剪贴板内容与凭据不进入 payload，支持预览导出、登录后上传和失败自动上报去重。`npm test --prefix web/remote` 55/55。 |
| 服务端反馈接口 | 后端专项范围。`POST /api/feedback`、管理员列表筛选和详情接口可用，支持设备/版本/通道/时间过滤，未登录 401、超限 413、普通用户不能读取管理列表。后端测试 24/24。 |
| 管理员反馈中心 | 前端代码范围。新增反馈中心列表、设备/版本/通道/北京时间筛选、详情脱敏 JSON 预览与复制。尚未部署生产。 |
| 版本发布链 | 构建脚本/工作流范围。严格接受 `X.Y.Z`、`X.Y.Z-rcN`、`X.Y.Z-betaN`，拒绝非法标签，构建期校验 MUMUDESK_VERSION、Flutter、portable、Windows 资源版本一致。tag 自动设置 prerelease，SHA256SUMS 覆盖发布目录全部文件，CI 已接入 WiX MSI 构建步骤。 |

### 仍未真实验证

| 项目 | 根因或下一步 |
| --- | --- |
| v1.1.13-rc2 Windows 候选包 | 本机候选包专项已完成。目录 `C:\Users\Administrator\Downloads\MuMuDesk-1.1.13-rc2-stage`，MSI 管理员提取退出码 0，提取文件 122 个。关键 DLL/驱动/资源均在包内，未发现打包机绝对路径、IExpress、`.sed` 或旧 staging 路径。SHA256 如下。 |
| 真机拖动性能 | 用户上一轮实测约 27 FPS、4941 kbps，未达到平均 55 FPS、1% Low 48、2 秒 6000 kbps。本轮反馈与发布链改动没有真机性能证据，不能宣称通过。 |
| 生产部署与 Web/贡献节点 | 本轮未修改生产服务器，没有真实首帧、键鼠、剪贴板、贡献流量或积分回执。 |
| 安装覆盖、回滚、卸载 | 仍需干净 Windows 和现有配置上的真实生命周期验收。 |

候选包校验值：

```text
0e019ac9f163eb4de55ae20d44294f30a07c2a20b1c07a57a035131c252edb4a  MuMuDesk-1.1.13-rc2-windows-x86_64-install.msi
5afe45c8b07f38b408c7f55d7507b375caaa9e3c0c3e20046fd1266aaa62223e  MuMuDesk-1.1.13-rc2-windows-x86_64-portable.exe
```

## v1.1.13-rc1 候选包（2026-12-22）

代码提交基线为 `66d197419`。本轮生成的是独立候选目录，并已创建 GitHub 预发布：

`C:\Users\Administrator\Downloads\MuMuDesk-1.1.13-rc1-stage`

构建时间为 `2026-12-22 20:24 Asia/Shanghai`，About/构建元数据使用提交短哈希 `66d1974`。候选目录包含：

- `MuMuDesk-1.1.13-rc1-windows-x86_64-install.msi`
- `MuMuDesk-1.1.13-rc1-windows-x86_64-portable.exe`
- `SHA256SUMS.txt`（同时提供无扩展名 `SHA256SUMS`）

校验值如下：

```text
937c23df1c92c264dd8f0e1c0bc11cb5b28e247b24c9568dfa0a8ecc9bc73bbd  MuMuDesk-1.1.13-rc1-windows-x86_64-install.msi
e8cbec41f201a817b5faac711895084cae95135e4a8b70981322759c7e45bd76  MuMuDesk-1.1.13-rc1-windows-x86_64-portable.exe
```

### 本轮已真实通过（限定范围）

| 项目 | 范围与证据 |
| --- | --- |
| 更新通道 | 代码范围。设置页默认正式版，支持正式版、RC、Beta 三条通道。更新器按通道选择 GitHub latest 或 prerelease，并在请求失败时返回明确错误。 |
| 版本标识 | 代码与构建产物范围。产品版本统一为 `1.1.13-rc1`。Windows 主程序和便携启动器 ProductVersion/FileVersion 均回读为 `1.1.13-rc1`。MSI 的 Windows Installer ProductVersion 使用兼容的数字版本 `1.1.13`，包文件名和应用资源保留 `-rc1`。 |
| FramePacer 与视频分段日志 | 代码与定向测试范围。使用绝对 deadline，并输出采集、编码、发送和客户端解码阶段字段。没有把这些专项结果当作真机 FPS 通过。 |
| 正规安装包 | 本机 MSI 包专项。WiX Toolset 7 生成，未使用 IExpress/SED。管理员提取退出码 0，提取文件 122 个。 |
| 包内组件 | MSI 提取范围。确认包含 `librustdesk.dll`、`desktop_multi_window_plugin.dll`、虚拟显示 DLL、ViGEmBus、USB/IP、usbipd-win、OpenSSH、打印驱动和 `usbmmidd_v2`。 |
| 路径与打包污染检查 | 包专项范围。MSI 和便携包未发现打包机绝对路径、IExpress、`.sed` 或旧 staging 路径。 |
| 候选包目录隔离 | 文件交付范围。使用全新 `MuMuDesk-1.1.13-rc1-stage`，没有覆盖 `1.1.12` 目录。 |

### 仍未真实验证

| 项目 | 根因或下一步 |
| --- | --- |
| 真机拖动 FPS、1% Low、2 秒码率 | 用户实测的 `1.1.12` 仍为约 27 FPS、4941 kbps、H.265，未达到 55 FPS/6000 kbps。本轮只增加了逐段日志和策略修复，未取得新的真机日志，因此不判通过。 |
| 更新覆盖、保留配置、自动重启、失败回滚、卸载 | 当前只完成候选包生成和 MSI 管理员提取。干净 Windows 安装生命周期与现有配置覆盖仍需真机验证。 |
| 生产 Web、贡献节点、积分、热切换及双机功能 | 本轮未修改生产，也没有新的真实双机证据。 |
| 正式 Release | v1.1.13 尚未创建。v1.1.11 和 v1.1.12 已补发稳定版，rc1/rc2 已创建预发布。 |


更新于 2026-12-22。历史 v1.1.12 代码提交为 `2e4c17fbad62bbb9b7308c2bab90085591e70da8`，当前代码提交见顶部。v1.1.12 已补发 GitHub 稳定版 Release。协议版本保持 `1.5.1`，产品版本独立为 `1.1.12`。本机专项证据不能替代 JI 的真机双端验收。

## 已真实通过（限定范围）

| 项目 | 范围与证据 |
| --- | --- |
| 协议/产品版本隔离 | 代码范围。Cargo.toml 协议版本为 `1.5.1`，`PRODUCT_VERSION` 为 `1.1.12`。构建脚本、Flutter 默认值、Windows 资源、更新器测试和 portable packer 已同步。 |
| 采集节拍与定时器 | 代码范围。src/server/video_service.rs 使用绝对 deadline 的 FramePacer，Windows 作用域调用 timeBeginPeriod(1) 并在释放时恢复。日志字段包含 pacing、capture/encode/send timing 和 target_fps。没有真机日志，不能据此宣称 FPS 达标。 |
| FramePacer 帧预算 | 代码与定向测试范围。本轮改为在帧槽开始前等待，再把剩余预算传给 DXGI，编码/发送耗时不再追加完整周期。超时跳过过期槽，FPS 变化重新锚定。FramePacer 定向测试 2/2 通过。未取得真机 wall-clock FPS。 |
| 硬件编码目标帧率 | 代码范围。HwRamEncoderConfig/VRamEncoderConfig 接收 VideoQoS::fps()，初始化日志包含 backend、fps、bitrate、pixel format。真实 D3D pixelbuffer 状态尚未取得。 |
| ABR 与游戏画质 | Rust 定向测试范围。高 FPS/高质量目标使用更快的 ABR 回升步长，游戏档自定义画质为 100%。game_mode 定向测试 11/11 通过。真机拖动指标未验证。 |
| 鼠标合并 | 代码范围。Flutter 鼠标移动值合并并以 8ms 周期发送，按键事件先 flush。未取得真机 125Hz 抓包或拖动 FPS 证据。 |
| 中文提示 | 代码范围。elevated_foreground_window_tip 已通过 translate 映射为中文提示，默认管理员运行说明已包含在文案中。 |
| Windows Release 构建 | 本机构建范围。Rust Release 和 Flutter Windows Release 均成功，日志为 build-release-1.1.12-rust-final.log、build-release-1.1.12-flutter-final.log。项目既有 warning 仍存在，本轮无新增编译错误。 |
| v1.1.12 候选包 | 本机打包范围。WiX Toolset 7 MSI 与 portable EXE 已生成于 C:\Users\Administrator\Downloads\MuMuDesk-1.1.12-stage-b。应用分发目录 121 个文件，MSI 管理员提取 122 个文件，提取退出码 0。未使用 IExpress/SED。 |
| 驱动与组件随包 | 包清单范围。MSI 提取中存在 MuMuDesk.exe、librustdesk.dll、desktop_multi_window_plugin.dll、dylib_virtual_display.dll、ViGEmBus、USB/IP、usbipd-win、usbmmidd_v2、OpenSSH、打印驱动 INF。 |
| 路径清理 | 包专项范围。scripts/verify-no-build-paths.ps1 对分发目录和 MSI 提取目录均 PASS。portable 二进制未发现 IExpress、.sed、本机 RustDesk 路径或 staging 目录字符串。 |
| 更新器资产测试 | Rust 单测范围。MSI/portable 资产名测试 1/1、版本化下载 URL 测试 1/1 通过。 |
| 1080p 编码预算 | Rust 定向测试范围。BR_BEST=2.6，H.265/H.264 1080p Best 预算达到 6Mbps 起点，高 FPS 使用独立 cadence 预算，3Mbps relay cap 仍低于编码初值。scrap bitrate 测试 3/3 通过。该结果不是实机有效吞吐。 |
| 动态 FPS 重建 | 代码范围。VideoQoS FPS 变化现在记录 configured/requested 并触发受控编码器重建，避免只更新 QoS 字段。NVENC/AMF/QSV 运行时重配尚无真机日志。 |
| 编码率失败处理 | 代码范围。RAM/VRAM set_bitrate 错误向上传播，失败保留旧 ratio，成功日志区分 requested_ratio/configured_bitrate_kbps/driver_result。没有把 API 返回当成实测硬件吞吐。 |
| 弹窗生命周期与翻译 | 代码范围。Windows 管理员/UAC/前台权限弹窗按 session+type 去重，取消只关闭同一事件，等待 UAC 不再 dismissAll。`No permission` 和 `elevated_foreground_window_tip` 中文词条已补齐。未取得真机截图。 |

## 代码已改但未真实验证

| 项目 | 当前状态 |
| --- | --- |
| 候选包版本一致性 | 代码与本机产物范围。候选包文件名、MSI ProductVersion、portable 产物和更新器测试使用 1.1.12。v1.1.12 稳定版已创建，但尚未在干净真机完成安装生命周期。 |
| 更新流程 | 代码范围。安装版更新路径使用 MSI 资产，保留已存在的校验和交接逻辑。覆盖升级、自动关闭服务、保留配置、自动重启、失败回滚、卸载和便携版覆盖升级仍未实测。 |
| FramePacer/timeBeginPeriod、D3D 编码、ABR 回升 | 代码和定向测试范围。未取得用户真机的逐段日志，不能确认拖动均值 ≥55 FPS、1% Low ≥48 或 2 秒内 ≥6 Mbps。 |
| 本轮 P0 代码专项 | 定向测试范围。FramePacer 2/2、game_mode 11/11、video_qos 29/29、scrap bitrate 3/3 通过。测试不包含真实 Windows 双机拖动、D3D pixelbuffer、编码器硬件确认或有效视频吞吐。 |

## 未通过或未验证

| 项目 | 根因和下一步 |
| --- | --- |
| 真机拖动性能 | v1.1.11 实测约 35 FPS、目标码率约 3.744 Mbps，低于目标。v1.1.12 仅完成代码和候选包，尚无新真机数据。请用候选包复测并提供采集/编码/传输日志。 |
| 真实 D3D pixelbuffer=false | 尚无运行日志证据。需要真机连接日志明确该字段和解码回读路径。 |
| 生产 Web 首帧、键鼠、剪贴板 | 没有同一生产会话的真实截图和回执。本轮未修改生产服务器，不宣称通过。 |
| 贡献节点、真实流量、积分结算 | 没有可登记的自有公网 hbbr 数据面和真实结算回执，不能使用官方中转、127.0.0.1 或 Tailscale 地址冒充。 |
| 聊天、语音、文件独立窗口 | 代码专项存在，但未取得双端消息、通话、拖动/最小化和文件传输截图。 |
| 安装/覆盖/回滚/卸载 | MSI 管理员提取通过，完整安装生命周期尚未在干净 Windows 和现有配置上验证。 |
| 热切换、4661ms、自适应质量、手柄、文件落盘、权限撤销、无人值守、UAC 安全桌面、被控浮条 | 未取得 JI 真机动态证据。 |
| 生产部署 | 本轮未连接或修改生产服务器，四台中转目录未触碰，阿里上海未加入。 |
| 正式 Release | v1.1.13 稳定版仍待真机拖动、升级覆盖、回滚和卸载证据。rc2 预发布已提供给复测。 |

## 候选包校验

目录：C:\Users\Administrator\Downloads\MuMuDesk-1.1.12-stage-b

```
19556ab080a6c3702494c657ae609806ff0ace7c1338c7f1e25ea0d0080096d0  MuMuDesk-1.1.12-windows-x86_64-install.msi
9ee24f4083c5e8eeac177c889cda9cefa3082a052e7bc975bac2e557ddfdeafd  MuMuDesk-1.1.12-windows-x86_64-portable.exe
```

MSI 由 WiX Toolset 7 生成，未使用 IExpress/SED。最新 MSI 管理员提取退出码 0，提取目录应用文件 121 个，关键 DLL、ViGEmBus、USB/IP、虚拟显示、OpenSSH 和打印驱动资源均存在。候选包使用本轮 Release 构建产物，便携压缩级别为 Brotli 5。未做干净 Windows 的真实安装、覆盖升级、卸载和失败回滚。

## 回归范围

本轮修改覆盖版本单一来源、FramePacer、Windows 定时器、硬件编码 FPS 传递、ABR 日志/回升、游戏画质、鼠标合并、编码预算、动态 FPS 重建、编码率错误传播和中文弹窗生命周期。未修改 libs/hbb_common 子模块，未触碰生产配置，不把任何本机或合成结果写成真机通过。


