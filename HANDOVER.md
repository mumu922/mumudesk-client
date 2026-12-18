# 沐木远控 Windows 交接

## 当前验收方式

### 2026-12-19 核心双端实测续报

本节和 [按项验收表](WINDOWS_ACCEPTANCE.md) 覆盖下方早期的待验结论。Win11 主控与同宿主 VMware Win10 经 VMnet8 NAT 实测。两端同网段，不能用于计算异网打洞成功率。没有使用 GitHub Actions 回环、生产服务或真实邮件。

| 项目 | 结果与范围 |
| --- | --- |
| 文本、图片、不回写 | **通过**。两端均为独立窗口站。相同 Windows 模块处理双向中文及两张 19 × 13 测试图，PNG 和 RGBA 解码后逐像素一致。每次接收 1.5 秒内检查 6 次，回传 0，发送端序号不变，双方 CLIPBOARD_PAIR_PASS。首轮测试程序错误要求仅一种图片格式，修正为核对所有格式的内容后通过。未继续标记或顺序实验。 |
| 文件与中转加密 | **通过**。临时编译验证程序使用生产 secure_connection、TransferJob、handle_read_jobs、write 与 finish_received_files，受信测试身份和协议版本 1，来宾回应端仅处理预设合成文件。共享入口 36327 转 36317。每向 3 文件 2157184 字节、21 块含 1 压缩块，逐个 SHA-256 通过，接收回执、暂存清理通过，两端 FILES_PAIR_PASS。按空文件、中文文本、二进制顺序拼接，Win11 发往 Win10 为 2ea92ddbc2f12d0e1e8f66a51a512df9f3a58517d008ff301793d69f9dcf18cc，反向为 ccdf1749f3976e4591022cd33aff354ea7dddfb0d71b15c5fd1169855a8c1d29。 |
| 贡献流量 | **通过**。合成流量对测双向各 65536 字节，落盘 131072。文件测试另起一节点，累计转发与落盘均为 4196427 字节。两次重复报送后计数均不变，撤回后均从目录移除。按 TCP 转发量统计，与磁盘文件大小分开。 |
| 桌面授权及首帧 | **不通过**。临时账号登录后 secure=true direct=true，来宾出现接受按钮，等待后 prompt=error，0 帧。没有绕过确认。剪贴板和文件专项通过不等于桌面、CM 权限和窗口交互通过。 |
| 自定义 ID | **不通过**。本地 OSS hbbs 1.1.16 TCP 改名接口实测 NOT_SUPPORT，服务端阻塞待 Lux。 |
| 增量更新与中转偏好 | **通过（本机）**。真实 Windows 桥在不同进程核对强制中转 Y、关闭后 N。用临时更新公钥和本地 HTTPS 重组历史包 #26 → #27，下载 18394109 / 26793984 字节，整包 SHA-256 为 50cba8596c5b4a3bd318f7fe6cfc8e7d34e9c58127a87cbf70fc8f08ae3c3ad1，再次检查需下载 0。未安装该历史包。 |
| 统一回归 | **通过（组件）**。隔离 Windows 原生库与 Flutter AOT 构建成功。Rust 聚焦 57 项及显式端口复测 3 项（其中 2 项重复），Flutter 90 项、后端 17 项、Chrome 40 项通过，29 张截图。开发构建 19 条编译警告，另有遗留测试替身的鼠标方法未实现日志。actionlint 通过。 |

Windows 账号令牌留在 HTTPS 账号链路，切换授权码要求加密信令。双中转支持打包时指定备用端点，登录后的主控与来宾按 ID 握手实测成功。Web 新增手动导入已结束的记录，确认前不传，隐藏地址和完整设备号，账号隔离。真实授权会话尚未产生新记录。临时试验代码、鉴权材料、测试客户端与测试截图不进版本库。正式打包继续等待统一验收。

### 2026-12-19 双端数据同步与共享中转

- **通过（Win11 与 VMware Win10 的账号数据链路）**。两台系统各自经 VMnet8 登录同一临时普通账号。Win11 写入合成设备、中文备注和分组及加密设备密码。Win10 解密并核对后改名、换组、更换合成密码，提交旧版本收到 409。来宾显示 LOGIN_OK guest、GUEST_READ_EDIT_OK 和 SYNC_TEST_OK。Win11 重新登录后解密回读，输出 HOST_READBACK_OK。隔离库确认同一账号的两台设备及来自两个地址的登录，integrity_check 为 ok、外键错误 0，导出未包含两条合成密码或独立解锁口令的明文。已移除来宾数据测试包、解压目录和分发副本。
- **范围**。本轮在两端运行独立 Dart AOT 验证程序，直接调用仓库的分组模型和密码库算法。临时副本将 Flutter compute 换成 Dart Isolate.run，HTTPS 仅信任测试 CA，使用 Content-Length 和真实接口。未操作两端账号页或系统凭据管理器，未使用同步密码建立远控连接。两普通账号的注册、模拟邮箱、账号隔离在本机另测。测试包 SHA-256 为 35ffcd77af7dbdf2d4344032819d6fb00ce5ac499d9cf32090de7e324409c6a6，仅用于本轮核对。
- **通过（共享目录与节点自检）**。原回归用例复现仅上报流量即可入选。修复后本机真实计量代码使用临时账号登记、管理员审批，经 HTTPS 上报，36317 可达时入选，指定未监听的隔离端口 36318 后退出，切回 36317 重新入选，撤回后消失。未发送业务流量，累计值始终为 0。此项不证明公网可达、实际流量转发或选路。本机两套测试 hbbr 已恢复监听。接口变更见 [Lux 联调单](LUX_INTEGRATION.md)。

### 2026-12-18 本机统一检查与双端现场

**VMnet8 连接实测补充（客户端 1c6ede83f 的隔离副本）**

| 范围 | 结果 | 观测证据 |
| --- | --- | --- |
| 默认直连握手 | 通过 | Win11 独立窗口站使用 Dart 原生桥请求 Win10 确认，connection_ready 返回 secure=true direct=true，来宾显示接受按钮。 |
| 强制中转参数 | 通过 | forceRelay=true 返回 secure=true direct=false。第二个测试 hbbr 的 36217 同时有来自 192.168.64.1 和 192.168.64.128 的已建立连接。未验证 GUI 开关持久化。 |
| 第二节点停服后的新连接 | 通过 | 仅停测试 36217 后，重发请求，36117 同时有上述两个端点，secure=true direct=false。未测活动连接迁移、延迟排序或直连失败自动回落。 |
| 桌面授权及首帧 | 不通过 | 三次均停在 wait-remote-accept-nook，未收到 peer_info，帧数均为 0。直连等待 150 秒后测试进程未退出，已结束该独立进程。两次中转各等待 55 秒退出码为 0。没有证据表明编码失败。 |
| 剪贴板、文件和输入 | 本机条件测不了 | 本轮未取得已确认的来宾桌面会话。必须在来宾确认后复测，禁止从握手推断通过。 |

- 通过（本机组件）。隔离副本 Windows Rust 开发库编译成功，耗时 11m19s，19 条编译警告，和历史 Actions 注解分开统计。Flutter 定向 89 项、Python API 16 项、Chrome 35 项通过，生成 27 张控制台截图。浏览器退出时测试 HTTP 服务记录连接重置 10054，检查进程退出码为 0。
- 通过（Win10 便携启动与注册）。隔离包 52718129 字节，宿主和来宾 certutil 核对 SHA-256 为 cd99ff77e42b0ef85c70646f808c8045912cf75be66b9623b41d94e152dd06d9。首次混用旧包引擎和本地标准 AOT 不通过，来宾应用事件 1000 指向 flutter_windows.dll，异常 0xc0000409，偏移 0xd1bb29。仅在来宾临时目录换回配套 SDK 的引擎（SHA-256 b66713715a7aeaa2f88ba18838aa7c245556eaaeb31c82da3f5aebcb71a7715e），复测主界面显示在线，本地 hbbs 的 peer 表 1 条。原 zip 校验值只适用于替换前。正式打包须用同套引擎与 AOT。自动审批拒绝合并静默安装、设置固定密码、回传完整 ID 的脚本，未执行。使用来宾便携界面。
- 本机条件测不了。来宾只报告一块显示器、0 摄像头、0 手柄、无 usbipd，打印设备枚举失败 0x80041001，音频设备枚举 1 个不证明播放。真实异网打洞率需第二条网络。宿主与来宾仍须取得实际已授权会话的画面、输入、双向文本图片无回传、文件与中转证据才能勾选验收单。
- 本轮 Windows 键鼠与笔有独立发送队列，共用现有加密传输。未实现独立 UDP 输入通道。按 ID 握手增加安全校验，直接 IP 仍有原协议限制。双节点按 TCP 建连时间排序，建连重试与活动连接迁移分开验收。共享节点目录和计量、增量更新部署条件见 [Lux 联调单](LUX_INTEGRATION.md)。未发布或安装正式版。

用户已停止 GitHub Actions 功能验收。临时 mumu-recheck 工作流移除。Windows 工作流只负责手动或版本标签打包、按发布开关上传，普通推送不自动发布。功能测试使用宿主机 Win11 上独立的临时目录和进程，不关 JI，不安装到宿主机，不改现有远控配置。正式安装版、便携版等统一测试后再打包。下文 #27 及更早结果只代表当时提交。

被控端指定为 VMware Win10，发现时已经运行。操作来宾前完成快照 MuMuDesk-before-20261218-01a284f5，vmrun 返回 0，快照清单为 1。网络为 VMnet8 NAT，VMware Tools 已运行。vmrun 匿名来宾操作被拒绝，已通过 VMware 自带的 vmcli MKS 后台控制台确认登录并操作测试目录。未尝试密码，未重启、回滚虚拟机或抢占宿主机前台。Win10 主动访问了测试 HTTPS 服务，校验证书与吊销列表后健康检查成功，来宾报告确认 TCP 36116、36117、36217、36317 可连接。测试服务器为仅绑定 VMnet8、关闭外部版本检查的 RustDesk Server OSS 1.1.16 本地构建，使用独立测试密钥。Win11 测试进程已确认独立窗口站的剪贴板可写入读取。宿主机与同机 VM 只用于功能验证，朋友跨网直连率需第二条真实网络。

本机隔离副本已通过 89 项 Flutter 基线。新建临时 HTTPS 账号服务、独立证书和 SQLite，用邮件替身完成两个普通账号的原生注册及登录，同账号第二会话读到地址簿和分组，另一个账号隔离，陈旧修改返回 412 / 409。实际 Dart 密码库完成加密写入、解密、错口令拒绝、冲突、跨账号拒绝与清除。当前新改动须另测。详细范围见 [双端验收单](WINDOWS_ACCEPTANCE.md)。

仅限隔离测试服务，不访问生产。腾讯 QClaw、华为上海由 Lux 部署联调。暂不做 4 GiB 极限、断线极端时序、剪贴板标记与读取顺序实验。录像跳过，HDR 仅预览。

**#27 剪贴板卡点**　[开关同步对照](https://github.com/mumu922/mumudesk-client/actions/runs/50292368037)使用 `7208c6f92`。开启同步后客户端出现 41 次 clipboard updated，主机 0 次，写入失败 1 次，读取失败相关日志 42 条，最后标记仍为 2，图片不可用。关闭同步下两次占用重试保留原图。当前在定位 Windows 同机回环重复写入，尚未通过跨机验收。

**当前交付**　[Windows #27](https://github.com/mumu922/mumudesk-client/actions/runs/50278979618) 对应 `5566891ac`，包含账号设备入簿。四个作业成功，发布跳过，五个作业检查注解均为零。文件测试通过 22 项、忽略 3 项、过滤 1 项，应用定向通过 39 项，Flutter 定向通过 89 项。[独立安装](https://github.com/mumu922/mumudesk-client/actions/runs/50278979618/artifacts/17221558236)在 win22 20261213.394.1 通过 12 项，未测在线注册。

[安装版与便携版 #27](https://github.com/mumu922/mumudesk-client/actions/runs/50278979618/artifacts/17220574182) 已存入下载目录 MuMuDesk-1.0.0-x64-5566891ac，已核验归档及随包清单。两个未签名 EXE 各 26,793,984 字节，SHA-256 均为 `50cba8596c5b4a3bd318f7fe6cfc8e7d34e9c58127a87cbf70fc8f08ae3c3ad1`。

**截图接续**　[#26 隔离回环](https://github.com/mumu922/mumudesk-client/actions/runs/50282993782)中启用 Ctrl+Alt+Shift+P，两次复制 1024×768 截图，粉色和绿色各命中 144/144 点。[占用后重试](https://github.com/mumu922/mumudesk-client/actions/runs/50285254463)关闭同步时，释放剪贴板前后将源图改蓝，重试保留原色，两组均通过。开启同步时剪贴板序列号 1.5 秒内从 302 增至 486，第二次无法取得锁。所有者窗口未返回进程，尚未确认写入来源。待用 #27 核对来源标记，双机防回传未验。

**Lux 最新源码包**　下载目录 MuMuDesk-1.0.0-x64-5566891ac 下的 MuMuDesk-Lux-e065aeab3.zip 对应 `e065aeab3`，SHA-256 为 `75d22ccacb093c80f9315333875696fdb43cd91661f18e1d6b857aa78c340114`。含 Web 控制台、后端、协议和账号设备相关源码与用例，74 个文件，联调单 29 处相对链接有效。解压后后端 15 项及 Chrome 32 项检查两次均通过，每次生成 26 张截图。回环服务记录的两次 WinError 10054 均发生在 Python 读取请求行时，未进入业务处理。Lux 私有接收渠道待确认，未外发、未部署，未访问生产或发送真实邮件。

**同账号设备入簿**　功能提交 `8489cf888`。账号页定向测试现通过 21 项。新增用例在空地址簿选择同账号设备，保存前不写入，保存时核对 If-Match，完成后候选列表去重、计数为 1，刷新仍能读到设备。

**跨会话回读**　使用仓库 ServerHarness、临时 SQLite、邮件替身和两个普通用户登录会话。Flutter 窗口测试经临时 Python HTTP 桥接访问 127.0.0.1。设备列表 GET、带 If-Match 的地址簿 POST 和地址簿回读均为 200，第二会话读到所选设备，独立管理员账号仍为空。首次桥接未将响应头名称转为小写，按原生桥接格式修正后通过。临时桥接已移除。此项未覆盖原生 Rust HTTP、部署环境 HTTPS 或真实双机。

**账号设备列表**　接续 `4e4c15d68`。Windows 账号页通过 GET /api/console/devices 展示同账号的其他设备，显示主机名、ID、上次上报时间。按 ID 排除本机和已保存设备，复用原添加窗口，确认后才写入地址簿。页面打开及手动刷新时读取，失败清除旧列表，换账号后丢弃迟到响应。上报时间与远控在线状态分别展示。#26 安装包尚不包含此改动。

**验证范围**　账号 Flutter 定向 20 项通过，三个 Dart 文件静态分析通过。模拟桥接覆盖同 UUID 不同 ID、已有地址簿项去重、添加取消、刷新失败和跨账号迟到响应。隔离后端两项用例通过，另用临时 SQLite 和邮件替身验证同一账号两次登录能查到两台设备、空地址簿保持为空，另一账号查到零台。未接生产。真实双机和 Lux 隔离部署仍待验。

**大文件从头传输**　[脚本 b8837e8d2](https://github.com/mumu922/mumudesk-client/actions/runs/50260985092) 使用 Windows #26 原包在两个独立的隔离回环环境分别上传与下载。每个源文件 4,297,064,448 字节，含随机首尾和中间零数据。两组原窗口都显示完成，实际落盘长度与源一致，SHA-256 匹配，暂存及摘要清理。[上传报告](https://github.com/mumu922/mumudesk-client/actions/runs/50260985092/artifacts/17209753858)和[下载报告](https://github.com/mumu922/mumudesk-client/actions/runs/50260985092/artifacts/17210802425)已核验归档摘要。

**续传偏移边界**　[脚本 f0a5a2717](https://github.com/mumu922/mumudesk-client/actions/runs/50258553473) 停服后按源文件内容补齐暂存前缀并锁定两端前缀，断点由脚本构造。4,294,967,295 字节处双向均能继续写入，原句柄长度达到 4,297,064,448，文件 ID 和最终哈希通过。另四组存在同名目标，原件哈希未变。Windows 接收端在 libs/base/src/fs/download.rs 遇已有目标时先走冲突判断，不能用这四组证明偏移上限。

[脚本 473b98c9b](https://github.com/mumu922/mumudesk-client/actions/runs/50260053603) 单独验证无同名目标的 4,294,967,296 和 4,294,967,297 字节断点。上传和下载四组均显示“续传位置已达到 4 GiB，请从头传输。”每组仅恢复一次，暂存文件 ID 和长度保持不变，摘要保留，无目标文件。临时工作流已移除。以上结果仅覆盖 Windows #26 单机回环，未测试旧端互传。

**上轮交付**　[Windows #26](https://github.com/mumu922/mumudesk-client/actions/runs/50243989529) 构建提交 `4ddbbcbf9`，手动触发，发布跳过。逐项回读五个作业的 GitHub 检查注解均为 0。Windows 2022 上 base 文件测试通过 22 项、忽略 3 项、过滤 1 项，应用定向通过 39 项，Flutter 定向通过 86 项。[独立安装检查](https://github.com/mumu922/mumudesk-client/actions/runs/50243989529/artifacts/17206641055) 12 项通过，未接生产，未测试在线注册。

[安装版和便携版 #26](https://github.com/mumu922/mumudesk-client/actions/runs/50243989529/artifacts/17206072784) 各 26,789,376 字节，未签名。已核验归档摘要和两个 EXE，文件 SHA-256 均为 `cd42a74ffd1dddbf58e7f830d911d303a1e7a63d7c82529983a1423a3e222c5f`。安装包和报告保存在下载目录 MuMuDesk-1.0.0-x64-4ddbbcbf9。

**断线复测通过**　[四组隔离回环](https://github.com/mumu922/mumudesk-client/actions/runs/50251451773) 使用 #26 原包，脚本见 `1624352e1:.github/workflows/mumu-recheck.yml`，验收后已移除。每组传输 256 MiB 随机文件，停服后锁住源端和接收端已传前缀，独立句柄读取均报 Win32 33。恢复后原文件窗口和 NTFS 文件 ID 保持不变，原句柄长度达到 268,435,456，目标 SHA-256 匹配，暂存及摘要清理。四份报告已核验归档摘要。

| 停服 | 上传锁定字节 | 下载锁定字节 | 原窗口重连证据 |
| --- | ---: | ---: | --- |
| 2 秒 | 57,671,680 | 19,791,872 | 两次 peer info，分别恢复 read_job 和 write_job |
| 8 秒 | 57,671,680 | 24,772,608 | 两端各遇两次 10061 后重新登录，下载还记录了 10054 |

**重连时撤权**　`4ddbbcbf9` 接续 `802b807b2`，重连返回 Login Error 和 No permission of file transfer 时结束活动任务并显示权限错误。额外本地 Flutter 窗口测试通过首次失败、取消、撤权、耗尽五次重试四种情形，使用模拟桥接，脚本保存在 #26 下载目录的 evidence 下。

**停服撤权实测通过**　[脚本 ca9964b00 的双向验证](https://github.com/mumu922/mumudesk-client/actions/runs/50253705335) 在 #26 隔离回环传输中停止服务 8 秒，关闭测试用户和服务配置中的文件传输权限。服务启动 18 秒后，两个方向均回读到 N，监听 1，已建立连接 0。原暂存文件保留，上传长度保持 50,200,576 字节，下载长度保持 25,821,184 字节，均未生成目标文件。两个原窗口均显示“登录错误 / 没有文件传输权限”。[上传报告](https://github.com/mumu922/mumudesk-client/actions/runs/50253705335/artifacts/17206054384)和[下载报告](https://github.com/mumu922/mumudesk-client/actions/runs/50253705335/artifacts/17208095282)已核验归档摘要并存入 #26 下载目录。临时工作流已移除。

**断线恢复改动**　Windows 沐木文件窗口登录后，活动传输遇直连重置 10054 或服务未就绪 10061，使用已有倒计时按 1、2、4、8、16 秒重试。到期复查窗口及任务，重新登录重置计数，耗尽后向活动任务报告失败。首次连接、普通远控、撤权及用户取消不走新增重试。Flutter 文件模型 19 项通过，相关三文件分析无错误和警告，12 条既有 info。

**断线诊断**　[脚本 352ed69d5 的四组复现](https://github.com/mumu922/mumudesk-client/actions/runs/50237817895) 使用 #25 原包，双向各停服 2 秒及 8 秒。四组恢复时监听已开启，原窗口在，连接数为零，只有一次 peer info，均未进入任务恢复。三组记录到 client.rs 的 10054，直连被重置后进入 relay-hint 手动选择。另一组上传先重试，收到 10061 时服务尚未启动，Failed to connect 被判为不可重试。修复范围限定于已经登录的 Windows 沐木文件会话和活动任务，原包尚未通过此项。

**断线复测卡点**　[256 MiB 文件窗口回环](https://github.com/mumu922/mumudesk-client/actions/runs/50236366183)，脚本 `148742e54`。上传在停服后保留 61,079,552 字节，重启服务后自动完成，原窗口与 NTFS 文件 ID 相同，原句柄长度增至 268,435,456，哈希相同，暂存和摘要均已清理。下载停在 23,199,744 字节，重启服务后 95 秒未完成。下载日志只有一次 peer info，restore write_job 为零。尚缺重连过程中的监听状态、窗口和日志时间线，下载自动续传未验收通过。

**文件冲突与占用**　[六组原包复测](https://github.com/mumu922/mumudesk-client/actions/runs/50229377921) 脚本 `302b9dde9`，上传和下载各测覆盖、跳过与目标文件占用，六份报告归档摘要均已校验。确认前原件哈希未变。覆盖后四份文件均与源一致，跳过保留原件并完成其他三份文件。两种成功路径均没有 .download 残留。目标文件被占用时，原件保留，.download 暂存文件与源文件哈希一致，未替换目标。此次未核对占用时的界面错误提示。[第一次测试](https://github.com/mumu922/mumudesk-client/actions/runs/50227960285) 只查蓝色，漏掉了青绿色确认按钮。复测实测确认按钮中心纵坐标 479，品牌色采样点 993 个。

**2026-12-18 文件窗口实测**　[Windows #25 原包双向传输](https://github.com/mumu922/mumudesk-client/actions/runs/50225773302) 的脚本提交为 `afc6be151`。两个 Windows Server 2022 任务各自隔离外联，在本机回环打开真实文件窗口，分别点击上传和下载。源和目标使用不同的临时目录。两个方向各 4 份文件全部落盘，长度与预先计算的 SHA-256 一致，包含空文件、25 字节中文嵌套文件、2,097,189 字节随机数据和 524,301 字节零数据。空目录均已创建，残留 .download 数量均为 0。[上传报告](https://github.com/mumu922/mumudesk-client/actions/runs/50225773302/artifacts/17194504386) 与 [下载报告](https://github.com/mumu922/mumudesk-client/actions/runs/50225773302/artifacts/17195392477) 已校验归档摘要并保存至 #25 下载目录下的 file-upload、file-download。

**取消与重连实测通过**　[原窗口取消](https://github.com/mumu922/mumudesk-client/actions/runs/50255955554)使用脚本 `39949d6cd`。#26 上传和下载都在任务卡片显示“已取消”，源文件哈希保持一致，目标与暂存文件均不存在。停服两秒再启动后，连接数和恢复数均为零。此前脚本从裁剪图第 56 行开始查找，漏掉了第 19 行的取消按钮，修正后才实际点击。

**同窗口混合任务**　[脚本 9497a44f3](https://github.com/mumu922/mumudesk-client/actions/runs/50256873606) 在原窗口取消第一份 256 MiB 文件，第二份传输中断时上传暂存 164,233,216 字节，下载暂存 19,529,728 字节。两组均有两次登录、一次恢复、一个已建立连接。第一项仍为“已取消”，无目标或暂存。第二项完成，SHA-256 一致，暂存已清理。[上传](https://github.com/mumu922/mumudesk-client/actions/runs/50256873606/artifacts/17208687108)和[下载](https://github.com/mumu922/mumudesk-client/actions/runs/50256873606/artifacts/17207674436)报告已核验归档摘要，截图保存于 #26 下载目录的 mixed-upload 和 mixed-download。验收后已移除临时工作流。

**接续位置**　真实双机与外设验收、Lux 隔离联调仍缺授权环境和明确接收渠道。禁止连接生产，录像跳过，HDR 仅预览。以上均为隔离单机回环。取消时卡片显示最近一次进度上报值，不能据此推算瞬时落盘字节数。

**2026-12-18 画面与服务复测**　[两种显示模式](https://github.com/mumu922/mumudesk-client/actions/runs/50190981244) 使用脚本提交 `50c11ce87` 和 #25 原包，两个 Windows Server 2022 任务分别在本机回环。停止服务后监听关闭，重新启动后服务进程 ID 改变，白名单、验证方式、批准方式和直连配置均回读一致。固定测试密码仍能建立桌面连接。系统重启到登录屏幕和跨机无人值守仍待验。

**实际画面**　源桌面 1024×768，查看器 717×630。核对源窗口可见、与查看器不重叠、采样点归属和已保存的显示模式后，固定同一个 96×96 区域，每 8 像素采样。粉、绿、粉三次均命中 144/144 点，反色 0 点。[原始比例报告](https://github.com/mumu922/mumudesk-client/actions/runs/50190981244/artifacts/17179247201) 和 [自适应报告](https://github.com/mumu922/mumudesk-client/actions/runs/50190981244/artifacts/17179047452) 已核验归档 SHA-256。此前[固定窗口对照](https://github.com/mumu922/mumudesk-client/actions/runs/50184482333) 的原始比例未检出左侧色块。此次左右左移动时全窗粉色点数分别为 2152、2763、2763，未证明视口按原路返回，早期未检出的原因仍需双机验证。自适应三次均为 975。隔离运行时 `src/common.rs:730` 的 NAT 测试访问 21116 被防火墙拒绝，错误码 10013，发生在桌面连接之前。测试工作流已移除，未改 Windows 运行代码。

**上轮交付**　[Windows #25](https://github.com/mumu922/mumudesk-client/actions/runs/50151286914) 使用 `ce13dd38c`，构建和独立安装验收成功，发布跳过。运行 47 分 24 秒，恢复 16 个原生依赖包。Windows 2022 上 base 文件测试 22 项通过、3 项忽略、1 项过滤，应用定向 39 项和 Flutter 定向 85 项通过。#24 由 #25 取代。录像跳过，HDR 限于只读预览。

[安装版和便携版 #25](https://github.com/mumu922/mumudesk-client/actions/runs/50151286914/artifacts/17165526516) 为同一未签名启动程序，保留各自文件名。两个 EXE 分别核验 SHA-256 均为 `97519fa83da7c8ef5a28f5a7b1f17748e7495755c7539515defb850b48e0000c`。[离线安装报告](https://github.com/mumu922/mumudesk-client/actions/runs/50151286914/artifacts/17165551615) 12 项通过，在线注册未测试。

**新版命令行复测**　[独立回环任务](https://github.com/mumu922/mumudesk-client/actions/runs/50160636249) 用脚本提交 `f19a068cb` 复测 #25 原包。在一次性 Windows 机器上阻止外联，确认中文主窗口已打开，用含特殊字符的一次性测试密码分别执行桌面、文件传输连接。主窗口句柄不变，桌面及文件会话均有主被控两侧活动记录，主控为直连。实际匹配视频首帧日志 1 行，退出后直连监听已关闭。[回环报告](https://github.com/mumu922/mumudesk-client/actions/runs/50160636249/artifacts/17164659255) 7 项通过，#25 和复测均为 0 条 GitHub 警告及失败注解。临时工作流已移除。该结果不覆盖视频画面质量、双向文件落盘、跨机打洞、中转或外设。

**Lux 交付包**　`MuMuDesk-Lux-63d3ebad4.zip` 对应控制台和后端提交 `63d3ebad4`，SHA-256 为 `c21840348a275f093d16501469a8f51adb5aa2ad1d41fba946b198320bf2ce04`。解压后在隔离环境独立执行后端 15 项、Chrome 32 项检查全部通过，核对联调单 27 处本地链接。未确认 Lux 接收渠道，未部署或访问生产。仍需两台获授权的 Windows 测试机、隔离账号与 hbbs/hbbr 和外设。详见 [Lux 接口缺口](LUX_INTEGRATION.md) 和 [双机验收单](WINDOWS_ACCEPTANCE.md)。

**设备状态**　同一设备改 ID 后，新旧 ID 都可能在 60 秒内有上报。Web 按 ID 显示上报记录，远控可达性由客户端另验。Chrome 屏蔽设备列表请求时已复现旧绿点残留，修复后显示状态未知，恢复请求后正常回读。两条合成设备记录停止上报后，未修改时间戳或手动刷新，74.7 秒时均显示上报超时。管理员页显示查询时间。后端 `543efbf31` 修正 `POST /api/devices/deploy` 假成功，未登录返回 401，已登录但没有 hbbs 显式部署能力时返回 `NOT_ENABLED`。正常登录和认证上报继续维护设备清单。

**个人分组**　`ca780693d` 新增可选的 Windows 与 Web 个人分组同步。首次开启需确认，原本机分组保留。独立版本校验和地址簿删除联动详见 [Lux 联调单](LUX_INTEGRATION.md)。本机 Windows Flutter 定向回归共 85 项通过，后端隔离测试 14 项通过，Chrome 控制台 29 项通过。临时绑定调用真实 Dart 同步实现并连接本地 HTTP 服务，已验证中文分组、旧版本冲突、删除后重加同一 ID 不恢复旧归属。独立进程升级旧库并重启两次通过。

**密码库**　同一 Windows Flutter 测试进程内两个 HTTP 客户端独立登录，使用真实 MuMuVault 与临时 SQLite。B 取回并解密 A 写入的两份合成数据，过期密码库写入返回 409，过期地址簿写入返回 412，删除后双方只读到剩余一份且可解密。该测试未调用系统凭据库。双机、真实外设、隔离账号服务和 hbbs/hbbr 联调仍待验收，禁止连接生产。

**命令行**　[旧安装包回环](https://github.com/mumu922/mumudesk-client/actions/runs/50148977667) 在主窗口已打开时命令行没有建立桌面和文件会话。该轮 PowerShell 对多个文件使用 -Quiet 导致首帧布尔值误判，匹配行实际为零。[同包完整深链对照](https://github.com/mumu922/mumudesk-client/actions/runs/50149795382) 两种会话均有直连记录，首帧日志匹配 1 行。Rust 原先按英文内部名找中文主窗口失败，启动器回退只转交 argv[1]。修复仅调整 Windows 窗口定位和参数编码，并移除含连接参数的日志。首帧日志表示收到视频数据，画面解码和实际显示另验。

更新于 2026-12-18 北京时间，产品 1.0.0，核心 1.5.5，目标 Windows x64。以 `git log -1 --oneline` 和 `origin/main` 核对当前版本。旧时间线及停工记录已归档，可用 `git show a038d57c3:HANDOVER.md` 查阅。

**历史构建**　[Windows #23](https://github.com/mumu922/mumudesk-client/actions/runs/50129233260) 构建提交 `26016d4d1`，未发布。Windows 原生文件测试 22 通过、3 忽略，应用 39 通过，Flutter 82 通过。GitHub 警告注解 0 条。原工作流在独立冒烟检查时遇到路径比较失败，整次状态仍为失败。[原包诊断](https://github.com/mumu922/mumudesk-client/actions/runs/50143700238) 记录到同一路径带有或不带有单点目录分量。脚本 `b9d8f5e49` 对实际路径和预期路径均规范化后再比较。[最终原包复测](https://github.com/mumu922/mumudesk-client/actions/runs/50143930439) 通过且无警告。临时复测工作流已移除，正式工作流保留全新虚拟机检查和发布前置条件。

[旧版 #23 安装版和便携版](https://github.com/mumu922/mumudesk-client/actions/runs/50129233260/artifacts/17156253295) 均未签名，按文件名切换行为，SHA-256 均为 `7b80546536892b280c1673d13fe7d250ea6ac6b2de56ab7a7ebf947a6fb2efc1`。本地与两次独立复测均核对原包摘要。[最终报告](https://github.com/mumu922/mumudesk-client/actions/runs/50143930439/artifacts/17157167334) 的 commit 表示脚本版本。Windows Server 2022 AMD64 镜像 20261213.394.1 上 12 个布尔检查均通过，包含阻断外联、便携版启动、静默安装、服务运行和自动启动类型、两个快捷方式、ID 初始化、拒绝无效 ID、部署配置、驱动文件及剪贴板设置回读。未验证真实重启、驱动功能或在线连接。双机和外设仍按 [验收单](WINDOWS_ACCEPTANCE.md) 执行。

**本轮接续**　从 `d47bd4458` 补完 W-01，代码 `d99866d09`。Windows 桌面 `common.dart`、`peer_card.dart` 在连接及设置管理员终端标志前拒绝跨服 ID。`src/flutter.rs`、`src/client.rs` 在保存 ID 和建连前复查。`src/mumudesk.rs`、`src/common.rs`、`src/rendezvous_mediator.rs` 和主控打洞、回退中转路径限定预设部署，已上报的其他中转地址也不接受。继续使用既有 Windows 固定公钥。直接 IP、中转后缀、代理和 WebSocket 传输逻辑保留。

**统一回归**　本机 Windows Flutter 3.24.5 使用已核验摘要的 #21 bridge-artifact 与更新后的 pub 依赖，按 Windows 工作流定向 82 项全过。隔离后端首次 13 项后清理 test.db 报 WinError 32，`f9c6915bb` 仅修 `web/backend/tests/test_api.py` 的 SQLite 测试连接关闭，重跑 13 项通过。本轮 Windows 证据见上方。W-04 双机仍待验。录像跳过，HDR 只读预览。

**接手重点**　从 `c0bd1ffb6` 接续。六项文件传输修复均已推送，`cb271d30f` 包含 Rust 收发、落盘和回执，`fdf9a4788` 包含两端界面与回归用例，`1683af2bd` 修正会话切换测试的零延时等待，原断言保留。主控文件传输页、被控端记录侧栏的离线截图均已获用户确认。**录像存在假状态，用户要求跳过，未修。HDR 仅保留原有只读预览。**

**Windows 统一构建**　[Windows #22](https://github.com/mumu922/mumudesk-client/actions/runs/50113390874) 对应 `a6d25ec29`，windows-2022 冷构建原生依赖用时 17 分 29 秒。base 文件用例通过 22 项、忽略 3 项，应用通过 39 项，Flutter 通过 82 项。安装包生成后，冒烟脚本第 35 行发现已有身份文件，未启动安装。日志没有记录创建者，不能确定具体写入进程。GitHub 共 8 条警告和 1 条失败。修复见 `98bf5f816`、`26016d4d1`。已对 `26016d4d1` 启动 [Windows #23](https://github.com/mumu922/mumudesk-client/actions/runs/50129233260)，关闭发布，独立 Windows 机器先校验两份文件哈希再做离线安装。保留身份检查，等服务运行后再核对驱动。

**Lux 联调**　[接口与部署清单](LUX_INTEGRATION.md) 和 Web 代码见 `586a757b1`。Windows 使用登录后的认证上报，停用匿名上报和企业目录请求。本机分组仍可用。Web 地址簿使用 ETag 和 If-Match，缺少版本拒绝写入。隔离回环两会话的陈旧修改和删除均返回 412，重新读取保留另一端备注。Chrome 桌面和移动视口回归 24 项通过，截图 26 张。未连生产、未发真实邮件、未部署。双机、外设、账号服务和中转现场仍需隔离环境。

### #22 构建注解

三条 Node 20 注解分别来自桥接 checkout、窗口辅助程序 setup-msbuild、Windows checkout 与 LLVM 安装。前两种动作已分别固定 Node 24 的 v7.0.1 和 v3。LLVM 安装动作正式版仍用 Node 20，改为 PowerShell 下载官方 LLVM 15.0.6，按 WinGet 清单核验 SHA-256 后解压。

一条 libyuv 注解。#22 日志显示选择 clang-cl 和 x86_64-pc-windows-msvc。[RustDesk 上游配方](https://github.com/rustdesk/rustdesk/blob/master/res/vcpkg/libyuv/portfile.cmake) 对 MSVC 桌面目标强制 clang-cl，末尾却重新读取默认工具链。[微软上游配方](https://github.com/microsoft/vcpkg/blob/master/ports/libyuv/portfile.cmake) 将 MSVC 提示附在 usage。当前改用实际 CMake C++ 编译器记录，未切换成功则报错，保留真实 MSVC 分支的告警。

四条 vcpkg 替换警告由 #22 调用栈及固定版本配方定位。[重跑日志](https://github.com/mumu922/mumudesk-client/actions/runs/50129233260/job/154572475129) 记录了替换前的 Libs，仅在目标存在时替换。缓存恢复 13 个包。libyuv 的 Release 和 Debug 均实际使用 VS 2022 自带的 clang-cl 19.1.5，目标 x86_64-pc-windows-msvc。独立安装的 LLVM 15.0.6 不是这两个配置所选的编译器。MSVC 告警误报，未做帧率或 SIMD 性能实测。

| 文件（相对各自包目录） | #22 配方行 | 意图与未生效原因 |
| --- | --- | --- |
| AOM `lib/pkgconfig/aom.pc` | aom/portfile.cmake 62 | Release 去除 Windows 无需的独立数学库。实际只有 -L 和 -laom，无 -lm。 |
| AOM `debug/lib/pkgconfig/aom.pc` | aom/portfile.cmake 64 | Debug 去除独立数学库，实际只有 -L 和 -laom，无 -lm。 |
| FFmpeg `lib/pkgconfig/libavutil.pc` | ffmpeg/portfile.cmake 540 | Release 去掉重复的 Cygwin -libpath。实际为规范的 Windows 路径 -libpath:C:/vcpkg/installed/x64-windows-static/lib，没有 pkgconfig/../../lib 分量。 |
| FFmpeg `debug/lib/pkgconfig/libavutil.pc` | ffmpeg/portfile.cmake 540 | Debug 去掉重复的调试库路径，实际为 -libpath:C:/vcpkg/installed/x64-windows-static/debug/lib，没有 pkgconfig/../../lib 分量。 |

**账号与上报修复，定向回归通过**　`flutter/lib/utils/mumudesk_api.dart` 统一判断登录过期和后端明确的账号禁用。`models/user_model.dart`、`ab_model.dart`、`group_model.dart`、`mumudesk_password_sync.dart` 和 `utils/mumudesk_account_reporter.dart` 对当前会话处理失效、回读与缓存，普通网络错误不清登录。改本机 ID 后下一次心跳重新上报设备信息，不受旧 ID 的失败等待影响。`desktop/mumudesk/mumudesk_account.dart` 根据本次同步结果提示，跳过拉取不报同步成功。未更改接口或密码存储方式。

**Windows 打包，定向回归通过**　`.github/workflows/bridge.yml` 仅为本项目 x64 生成需要的桥接版本，非发布构建按固定版本缓存生成工具，仍从当前源码生成代码。`.github/workflows/mumudesk-windows.yml` 在生成期间准备 Windows 依赖，仅取本次运行的桥接产物。发布继续禁用缓存，需两项成功。`scripts/mumudesk-smoke.ps1` 读取部署选项时区分公钥大小写。#21 在 main 未命中原生依赖缓存，旧分支缓存不共享。20 分钟是目标，冷构建与热构建用时需分别核实。

## 核心问题卡

| 编号 | 问题和状态 | 验收依据 |
| --- | --- | --- |
| W-01 | 已改 `d99866d09`，Flutter 两项入口用例通过，Windows 原生用例通过 | 仍需隔离网络下核对桌面、命令行和深链入口、回退中转和被控端应答。禁止访问业务服 |
| W-02 | 改名后的设备上报受旧 ID 失败等待影响，跳过地址簿拉取仍可能提示成功。已改 `7476165b0`，定向回归通过 | 旧请求、过期、禁用、普通拒绝、改 ID 和登录时刷新 |
| W-03 | 重连误续、关远控窗口清除同设备续传记录、撤权后保留旧进度。恢复条件已改 `6a2ccbd53`，补充会话隔离和不可重试断线处理，定向回归通过 | 只恢复当前活动任务，终态不被迟到事件覆盖，普通会话不得改文件任务列表 |
| W-04 | 缺少两台获授权 Windows 设备、隔离账号服务及可控的打洞网络。真机验收仍阻塞 | 安装和便携版按 `WINDOWS_ACCEPTANCE.md` 分别记录，回环或单元用例不能替代 |

## 已实现、未实现、未验证总表

“已实现”只表示仓库里有对应代码。“未实现”列同时列出范围限制、依赖和已知缺陷。“未验证”指当前版本仍缺的实际证据。可按 [功能与代码入口](WINDOWS_FEATURES.md) 定位源码，按 [Windows 真机验收单](WINDOWS_ACCEPTANCE.md) 记录结果。尚无依据宣称与 ToDesk、向日葵、UU 全功能或性能等同。

| 功能 | 已实现的代码 | 未实现、限制或缺陷 | 未验证的关键场景 |
| --- | --- | --- | --- |
| 桌面与设置 | 沐木首页、账号、设备菜单、设置和原生功能入口 | 语言与深色主题覆盖待核 | 窄窗、高 DPI、定制与原生界面切换 |
| 注册与登录 | 原生邮箱验证码、邀请码、登录、二次验证、退出及过期处理 | 客户端限 Gmail、QQ。部署由 Lux 负责 | 隔离后端的发码、限流、登录、过期和重登 |
| 地址簿与密码 | ID、备注、可选个人分组同步、Windows 本机凭据、可选独立加密同步 | 分组和密文接口的隔离部署待 Lux 确认 | 重启带密、账号隔离、跨机解锁、冲突与删除 |
| 设备与记录 | 在线查询、未知状态、修改本机 ID 回读、本机连接历史 | 历史只保留本机最近 200 条 | 断网、改名冲突、并发会话和清除 |
| 远控与选路 | 键鼠、直连优先、失败回退、设备级强制中转、确认后重连 | 代理、WebSocket、显式 `/r` 等约束仍有效 | 双机 TCP、UDP、IPv6、回退中转和切换取消 |
| 安全与启动 | 固定密码回读、权限控制、锁屏、隐私屏、开机服务、无人值守检查 | 服务运行不能证明可达或已授权 | UAC、重启、便携版、只读、撤权和恢复 |
| 双向文件传输 | 上传、下载、冲突确认、续传边界、暂存校验、改名错误、终态保护和被控端记录 | B 发送时缺 A 落盘回执。旧端可能缺逐文件长度 | 两台 Windows 设备实测双向 SHA-256、空文件、跳过、断线、撤权、磁盘满、文件占用和记录 |
| 剪贴板 | 双向文字、图像、文件与撤权清理 | 取决于双方权限和系统剪贴板可用性 | 多会话隔离、占用、撤权后排队数据和回传 |
| 协议与终端 | 远程 CMD、Windows OpenSSH、系统 RDP、TCP 端口映射 | 依赖系统组件、目标服务和授权。未做独立的 SSH/RDP 资产导入管理 | 隧道冲突、拒绝、退出释放与旧端兼容 |
| 多屏与输入 | 单屏、合并、分窗口、快捷键、被控鼠标显示与跟随 | 多屏拓扑和输入映射依赖实际系统 | 不同 DPI、负坐标、拔插、失焦和重连 |
| 画质与游戏 | 画质预设、真彩 4:4:4、灰度、锁帧、壁纸、分辨率、相对鼠标与恢复 | 双方支持时最高可请求 144 FPS，实际帧率取决于设备和链路 | 编码反馈、实际解码帧率、切码、多会话及退出恢复 |
| HDR | 独立 scRGB 只读预览，单横屏最高 1280 × 720、10 帧/秒 | 主远控仍走 SDR，未做全帧率交互式 HDR | 双端 HDR、静止首帧、混合显示器与降级 |
| 屏幕墙与白板 | 已授权标签按屏预览、缺图刷新、本机或共享标注、绘制回执 | 限同一窗口已有会话。未做网页端每 5 秒多设备监控 | 静止、缺一屏、重连、旧端、撤权及图层清理 |
| 截图 | 按窗口隔离，单屏、摄像头、合并多屏、保存和复制失败重试 | 各屏分别取帧，不能保证同一时刻 | 交错回包、授权撤销、缺屏、剪贴板占用和粘贴 |
| 录像 | 旧录制入口和写入器仍保留 | **存在假状态，未修，用户要求跳过** | 当前没有可靠写入或可播放的证据，不列为验收通过 |
| 摄像头与音视频 | 远程摄像头、声音、文字聊天和语音通话 | 依赖设备和访问权限 | 切换、拒接、占用、静音和释放 |
| 打印与虚拟显示器 | 虚拟队列、XPS 任务回执、虚拟屏增减和显示枚举 | 需对应驱动。打印任务完成不能证明出纸，Amyuni 仅按数量增减 | 签名、安装、指定打印机失效、出纸、隐私互斥和最后一屏保护 |
| USB/IP | 共享、临时通道、接入、端口核对和分离 | 需 usbipd-win、usbip-win2 和驱动。关闭隧道后仍需手动停止系统共享 | 热插拔、占用、设备实例和实际释放 |
| 游戏输入与数位板 | XInput 按键映射、虚拟手柄、Windows 触屏游戏键盘、Windows Ink | 透传需 ViGEmBus。移动端游戏键盘不在本轮 Windows 交付范围 | 真手柄摇杆与扳机、笔压、跨屏、断线释放 |
| 构建与交付 | Windows #25 安装版、便携版及哈希已核验，独立离线安装与命令行回环通过 | 包未签名，未发布 | 驱动实际运行、安装版和便携版双机验收 |

## 双向文件传输

主控为 A，被控为 B。范围仅限普通文件任务，沿用现有协议、IPC、权限和冲突确认，不改打印和内存流。

- **下载 B → A。** `src/client/io_loop.rs` 收到 `Done` 后调用 `finish_received_files`，先检查批次和最后一份暂存文件，再向界面报告结果。以前只要收到结束消息就可能将截断文件改名。
- **上传 A → B。** `src/ui_cm_interface.rs` 的 `NewWrite / CheckDigest / WriteBlock / WriteDone` 使用同一接收检查。写入、校验或改名失败返回错误，失败任务移除，不能再由迟到的 `Done` 发布。A 手动覆盖或跳过沿用已有 `SendConfirm` 告知 B。
- **数据边界。** `libs/base/src/fs.rs`、`libs/base/src/fs/download.rs` 检查文件顺序、明确跳过、续传偏移、累计字节与 `.download` 实际长度。优先使用摘要消息提供的长度（包括明确的零），其次用可信清单长度。上传 IPC 清单只有名称和修改时间，缺少逐文件长度时不能把默认零当成空文件。从头传、未跳过且总长可信时再核对批次。校验在替换当前目标前执行，已完成的其他文件不会整批回滚。长度检查无法代替内容哈希。
- **续传和收尾。** 两个方向的 `OffsetBlk` 是 32 位字节偏移。保留 0 至 4 GiB 减 1 字节，超过源文件或达到 4 GiB 时提示从头传，不截断偏移。普通大文件可从头传。发送端复用已打开的源文件，跳过一项仍让接收端校验并发布末项。A 上传等 B 回执，断线未确认不能当成成功。
- **被控端记录。** `src/server/connection.rs` 处理便携进程直接读取，`src/ui_cm_interface.rs` 处理安装服务委托的读取及接收写入。都通过已有传输日志回报，清单失败、读写失败及断开保留原因。B 发送时协议没有 A 的落盘回执，日志只能确认本机发送步骤。未新增历史库、协议、IPC 字段或 FFI。`libs/base/src/fs/download_tests.rs` 和连接管理器模块已加用例，Windows 工作流已单列 `base` 文件测试。
- **主控界面。** `flutter/lib/models/file_model.dart` 保留最后一次实报字节数，完成、失败、取消或跳过后不再接受迟到的进度、目录、成功或错误事件。空文件要等结束回执，只有明确跳过才显示跳过。`flutter/lib/desktop/pages/file_manager_page.dart` 在收齐字节时等待结果，失败展示原因，取消保留记录，可再移除。
- **断线重连，定向回归通过。** `flutter/lib/models/file_model.dart` 只自动恢复当前窗口仍在传输且编号、方向和源路径匹配的任务。已暂停的继续暂停，缺少对应记录时按新会话恢复为暂停，已经完成、取消或失败的记录不再启动。异步注册期间再次检查取消和关闭，回归用例在 `flutter/test/file_model_test.dart`。
- **多窗口和撤权。** `src/client/io_loop.rs` 只允许沐木 Windows 文件会话在退出时写回任务清单。`flutter/lib/models/model.dart`、`file_model.dart` 在不再重试的连接错误后结束进行中的任务，保留最后实报字节和缺回执提示。文件页退出时清理界面任务，避免异步恢复操作在退出后继续。
- **被控界面。** `flutter/lib/models/cm_file_model.dart` 和 `flutter/lib/desktop/pages/server_page.dart` 按连接、方向及任务号匹配会话内记录。收到明确结果才结束。只读完源文件时不声称对端已保存。`flutter/test/file_model_test.dart` 覆盖终态后迟到的消息、空文件和会话隔离。
- **验证边界。** 两页均使用真实 Flutter 组件注入离线事件渲染。截图确认只覆盖显示效果。隔离回环、Windows 单机冒烟和双机验收分别记录。未改录像、HDR、服务端或协议。

## 录像假状态（跳过）

`src/client/io_loop.rs` 的 `update_record_state` 发送开始指令后即调用 `update_record_status(start)`。`flutter/lib/models/model.dart` 的 `RecordingModel` 和 `flutter/lib/desktop/widgets/remote_toolbar.dart` 据此更新界面，此时首个关键帧可能尚未写入。

`src/client.rs` 忽略 `write_frame` 错误，`libs/scrap/src/common/record.rs` 没有把每帧和收尾失败完整传回界面。没有有效写入或短于 1 秒的文件还可能被删除。因此“录制中”不能证明文件已落盘、已完整关闭或可播放。**本轮只记录源码发现，未修复、未实测，不继续录像开发。**

## 已有实现与兼容边界

- **网络。** 新配置默认启用 TCP、UDP 打洞和 IPv6 P2P，失败回退中转。保留网络设置页。地址簿与工具栏共用按设备配置，切换前提示短暂断连。直接 IP 访问是独立选项。固定服务器及公钥保持不变。
- **账号。** 按 Lux 提供的部署版契约离线核对。`POST /api/client/register/send_code` 只传 `email`，成功为 200、`ok=true`、`expires_in=600`。`POST /api/client/register` 传 `email/code/password/invite_code`，成功为 201、`ok=true` 且含 `user`。失败读取 `error`。客户端不嵌网页和 Turnstile，用户反馈线上网页已移除 Turnstile，仓库网页后端仍有按配置启用的兼容分支。旧用户已由 Lux 转换，`web/backend/migrate.py` 仍将旧 `salt$digest` 归为 legacy，`security.py` 旧格式分支缺少按 16 字节十六进制盐解码后执行 200000 轮 PBKDF2-SHA256 的逻辑，勿整目录覆盖线上版本。
- **地址簿。** `POST /api/ab/get` 与 `/api/ab` 只同步 ID、备注，优先 ETag 与 If-Match，旧端读写对比不保证原子性。连接密码默认按账号和设备存入当前用户的 Windows 凭据管理器。自愿启用同步后，以独立口令经 Argon2id 派生密钥，用 XChaCha20-Poly1305 加密，通过 `/api/ab/vault/get` 和 `/api/ab/vault` 按 revision 写入。已有库首次解锁只下载，409 或 412 先刷新。`f651766aa` 仅在本次刷新、解密、写入与回读成功后确认，同账号重登也作废旧弹窗。
- **截图。** `aa6089f9f`、`4a4992f7d` 在入队与发送前核对会话、屏幕或摄像头订阅。最多 16 屏，单边 32768 像素，总计 33554432 像素，输入 PNG 合计 128 MiB。按远端坐标拼接，空隙填黑，30 秒超时或缺图不保存残图。Windows 复制保留归属标记并返回写入结果。
- **屏幕墙。** `a038d57c3` 按窗口、屏幕判断画面是否送达，采样超过 4 秒或布局改变即失效。静止画面允许零帧。仅打开时向已授权且未遮挡的缺图标签每屏最多每 5 秒请求一次刷新，关闭即停。白板等画面齐全再标注。

## 验证证据与卡点

| 范围 | 已有证据 | 不能据此认定 |
| --- | --- | --- |
| Linux 隔离回归 | 文件模块 `base` 22 通过，应用定向 Rust 启用 Flutter 后 28 通过，后端 13 通过 | 没有连接业务服务器。Linux 不执行 Windows 专有文件断言 |
| Flutter 3.24.5 | 文件模型 16 通过。含文件模型、文件管理器、会话、账号和鼠标重放的定向整组 86 通过，6 项限定 Windows 跳过。5 个改动的 Dart 文件分析 0 错误、0 警告、23 条提示 | 已校验 #21 桥接产物摘要及提交。四个桥接文件与本地回归所用 #20 版本逐字节一致。未做真机 UI 验收 |
| Windows GNU 兼容环境 | 隔离 Wine 运行 `base` 23 通过，3 个符号链接权限用例忽略。另以共享锁与稀疏文件验证改名失败保留原件、4 GiB 减 1 字节允许、4 GiB 及以上拒绝 | 不能代替原生 Windows MSVC、NTFS 或双机传输 |
| Windows GNU 双向回环 | 在断外网的 Wine 环境中用实际 `TransferJob`、TCP 和文件协议传输。双向各 4 份文件的 SHA-256 一致，含空文件、中文嵌套目录、多块数据、覆盖和续传。两次跳过均保留原件。另在 262144 字节处断开并重建两端任务，双向续传后哈希一致 | 临时测试模拟上传 IPC 清单，未经过完整桌面会话。仅验证文件层续传 |
| 大文件与写满 | 4295098405 字节稀疏源文件，双向从头各传一次、再分别从偏移 4294967295 续传，四份均与源文件 SHA-256 一致。独立 2 MiB 临时卷双向写满均返回系统错误 112，原件未替换 | 此处哈希只用于核对测试数据。临时回环用例在仓库外，未加入 CI |
| 历史结果 | `ac229fd8c` 阶段 Flutter 定向 50 通过、4 跳过，隔离后端 13 通过。附加回归 141 通过、1 跳过、2 项鼠标重放超时，`03f7c5b0f` 修等待后整组复跑中断。旧 [Windows #19](https://github.com/mumu922/mumudesk-client/actions/runs/50076594201) 已取消 | 历史数字不覆盖本轮改动，当前结果见上方 |

## 接手顺序与工作约束

1. 先补齐 Windows 核心功能。保留原生能力。新增核心、协议、游戏模式或接口变更先列方案、风险和验证办法，等用户确认。UI 仍逐页截图确认。
2. 开发期间只做静态检查，不跑长构建。功能补齐后统一跑 Rust、Flutter、隔离后端回归，单列 `base` 的文件用例。保留 [真机验收单](WINDOWS_ACCEPTANCE.md) 全部待验项，模拟、编译和真机结果分开记录。
3. 只推 `main`，提交带 `[skip ci]`。低额度先更新本文件、自查 diff、推送并核对远端提交。不建测试分支，不连业务服务器、不发送真实邮件、不发布。服务端部署和回滚归 Lux。
4. 统一打包时对最终提交手动运行 [Windows 工作流](.github/workflows/mumudesk-windows.yml)，选 `main`、`publish=false`。核对构建 SHA、[离线冒烟](scripts/mumudesk-smoke.ps1)、`windows-smoke.json`、安装版与便携版和 `SHA256SUMS.txt`。两种包可按文件名切换行为，哈希可能相同。另用两台获授权的隔离 Windows 设备完成真实验收。
