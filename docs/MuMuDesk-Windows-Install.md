# 沐木远控 Windows 安装说明

## 包内容

正式安装包和便携包都把依赖放在同一包内。`drivers/ViGEmBus_1.22.0_x64_x86_arm64.exe` 是随包提供的官方 ViGEmBus 1.22.0 安装器，构建时校验 SHA-256 为 `89220A7865076B342892F98865F3499FB7C4CFD673159E89D352C360FD014C6A`。

## 安装

双击 `MuMuDesk-1.1.4-windows-x86_64-install.exe`，安装页勾选“安装 ViGEmBus 手柄驱动”即可随沐木远控一起安装。该选项会调用 Windows 已提升的安装流程，用户仍会看到 Windows 的授权提示，拒绝授权会保留沐木远控本体并显示真实失败原因。

无人值守安装可以使用：

```text
MuMuDesk-1.1.4-windows-x86_64-install.exe --silent-install vigembus=1
```

该参数只选择驱动安装，不绕过 Windows 的系统授权策略。需要完全不安装驱动时省略 `vigembus=1`。

远控会话里的“手柄设置”也提供“安装驱动”按钮。按钮只启动包内安装器，不从网络另下驱动。

## 卸载

卸载沐木远控不会强制删除其他程序可能正在使用的 ViGEmBus。需要移除驱动时，在 Windows“应用和功能”中搜索 `ViGEm` 或 `Nefarius Virtual Gamepad Emulation Bus Driver` 并卸载。命令行卸载可使用官方产品代码：

```text
msiexec /x {9C581C76-2D68-40F8-AA6F-94D3C5215C05} /qn /norestart
```

卸载后如果 Windows 要求重启，应按提示重启。驱动来源和卸载步骤以 [Nefarius 官方说明](https://docs.nefarius.at/projects/ViGEm/How-to-Install/) 为准，安装器清单和哈希以 [Microsoft winget 清单](https://github.com/microsoft/winget-pkgs/blob/master/manifests/v/ViGEm/ViGEmBus/1.22.0/ViGEm.ViGEmBus.installer.yaml) 为准。

## 运行时中转

QClaw 是客户端内置首选中转。华为上海不写死在包内，由生产账号服务的 `/api/relay/nodes` 目录在运行时下发。连接信息面板会显示“直连”或“中转”以及当前回报的中转 endpoint。目录不可用时客户端使用内置首选并记录原因。

## 验收边界

包内驱动文件和安装选项属于包体检查范围。手柄透传仍需在两台真实 Windows 电脑上安装驱动后，用 XInput 手柄建立会话验证。未有双机证据的功能不在安装说明中标记为已完成。

## 客户端更新

设置中心的“客户端更新”直接读取 `mumu922/mumudesk-client` 的 GitHub Release。检查结果会显示版本号、发布日期、Release 说明和安装包大小。下载阶段读取同一 Release 的 `SHA256SUMS.txt`，校验完整安装包后才允许进入“空闲时安装”。有活动远控、文件、终端或端口会话时，安装会延后，不会中断当前连接。安装启动后由 Windows 更新流程替换程序并重启客户端。

便携版更新会先校验下载包，备份当前可执行文件为 `.previous`，关闭当前客户端和关联服务进程，替换原启动文件并自动启动新版。替换或启动失败时恢复 `.previous`。配置目录、地址簿和账号数据保留在原位置，不随更新包覆盖。便携版不要求用户另找下载目录或手动定位新文件。

## 界面

主窗口、连接窗口、文件传输和聊天窗口统一使用沐木的圆角卡片、柔和配色和猫咪装饰。远程工具栏把游戏模式和手柄设置放在一级入口，连接信息面板显示直连或实际中转 endpoint。被控端授权使用沐木授权卡片，托盘菜单显示“打开沐木远控”和“暂停沐木服务”。
