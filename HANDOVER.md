# 沐木远控交接

更新于 2026-12-21 19:29 UTC。代码提交 `509b5491a3def7956b92ca22f9f6ebf8784e7c60`，Release 构建提交 `71a387a813c022118c0fc57758928682923e8a1f`，代码版本 1.1.6。本文档为当前唯一结论，覆盖此前旧版本记录。状态只使用已真实通过、未通过、本机测不了，专项结果不等同真机双端验收。

## 已真实通过

| 项目 | 范围与证据 |
| --- | --- |
| WiX Windows MSI | 本机生成与管理员提取通过。未使用 IExpress/SED，MSI 提取退出码 0，共 121 个文件。证据 `Downloads/MuMuDesk-1.1.6-final-stage/MuMuDesk-1.1.6-windows-x86_64-install.msi` 与 `msiexec-final.log`。 |
| MSI 文件内容 | 包含 `MuMuDesk.exe`、`librustdesk.dll`、`desktop_multi_window_plugin.dll`、`dylib_virtual_display.dll`、ViGEmBus、USB/IP、OpenSSH、`usbmmidd_v2/deviceinstaller64.exe`。证据 `Downloads/MuMuDesk-1.1.6-final-stage/extract-final/`。 |
| MSI 路径安全 | MSI 二进制扫描未发现 `C:\Users\Administrator\Desktop\RustDesk`、`IExpress` 或 `package-stage` 字符串。 |
| 便携包与校验 | 本机生成 `MuMuDesk-1.1.6-windows-x86_64-portable.exe` 和 `SHA256SUMS`。哈希为 MSI `90eac3f65d4f5044ea47ae03213c9f3ac9bc0fece8651a8fe02c14590c7abae8`，便携包 `355693631ac780b1fe877b84e16509e7eef4e13494e6d186d1d65c3aedf777ae`。 |
| 更新器资产选择 | Rust 单元测试 2/2。安装版优先 MSI，兼容旧版 install.exe，便携版选择 portable.exe。代码 `src/mumudesk/update.rs`。 |
| Web/后台显示专项 | 本机 Web 测试 50/50。北京时间、积分两位小数并清除 -0.00、路线/状态中文映射、告警状态中文化。代码 `web/frontend/js/app.js`、`web/frontend/css/mumu.css`。 |
| 生产目录只读回读 | 生产 schema=2 revision=5/config_revision=5，恰有 A1、腾讯 QClaw、华为上海、E2，无阿里上海。仅属生产只读回读。 |

## Release 交付

- v1.1.6 正式 Release 已创建并回读资产列表，提交 `71a387a813c022118c0fc57758928682923e8a1f`。
- Release 页面：[MuMuDesk v1.1.6](https://github.com/mumu922/mumudesk-client/releases/tag/v1.1.6)。
- 安装包：[MSI](https://github.com/mumu922/mumudesk-client/releases/download/v1.1.6/MuMuDesk-1.1.6-windows-x86_64-install.msi)，便携包：[portable](https://github.com/mumu922/mumudesk-client/releases/download/v1.1.6/MuMuDesk-1.1.6-windows-x86_64-portable.exe)，校验：[SHA256SUMS](https://github.com/mumu922/mumudesk-client/releases/download/v1.1.6/SHA256SUMS)。

## 未通过

| 项目 | 根因和下一步 |
| --- | --- |
| GitHub v1.1.6 Release | 已交付（GitHub Release 资产范围）。已上传 MSI、便携包和 SHA256SUMS，并回读三项资产大小与下载 URL。 |
| 真机安装、覆盖升级、卸载、回滚 | 未通过。只完成 MSI 管理员提取，未在干净 Windows 上双击安装和覆盖升级。 |
| 生产静态部署 | 未交付。本轮没有生产部署权限，生产 `app.js` 哈希与本地不同，未覆盖生产。 |
| Web 首帧、键鼠、剪贴板 | 未通过。生产日志仍显示 ICE/DTLS 无候选和首帧超时，缺真实首帧、键鼠、剪贴板同会话截图。 |
| 贡献节点与积分 | 未通过。没有可登记的自有公网 hbbr 数据面和真实消费者会话，不能伪造非零流量或积分。 |
| 热切换、4661ms、自适应质量 | 未通过。缺第二台正常 Windows 和弱网实测数据。 |
| UAC/安全桌面与被控浮条真机截图 | 未通过。代码已有画面恢复保护和小浮条，尚未取得弹窗可见、操作生效、画面恢复及收起/展开/拖动的真机截图。 |

## 本机测不了

- 真实安装覆盖升级与失败回滚，需要用户提供的干净 Windows 真机。
- Web 生产首帧和同会话键鼠/剪贴板，需要在线被控端与可控浏览器取证条件。
- 贡献节点真实收益，需要可达自有 hbbr 和消费者 B 经 A 连接 C。
- 手柄、文件落盘、权限撤销、无人值守、热切换和 4661ms，需要两台正常 Windows 的双端会话。

## 构建与回归范围

- Cargo、Flutter、Runner 资源、便携 crate、workflow、更新器版本字段统一为 1.1.6。
- Windows Release Rust 与 Flutter 构建完成，MSBuild 0 警告/0 错误。Rust 仍有既有 15/16 条 warning，未宣称清零。
- Web 测试 50/50，更新器测试 2/2。
- 未使用 GitHub Actions 做功能验收，未修改生产服务器或四台中转，未连接阿里上海。

## 回归面

本轮改变 `src/mumudesk/update.rs` 的更新资产选择和已验证安装入口，`web/frontend/js/app.js`/`mumu.css` 的后台显示格式，版本字段文件和 Windows workflow。Windows 核心连接、协议和生产中转配置未改。



