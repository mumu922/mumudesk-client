# Windows 随包组件

发行包内保留了各组件的原许可。驱动安装由这台电脑的使用者选择。主控端读手柄，被控端用 ViGEmBus 创建虚拟 Xbox 360 手柄。支持范围取决于手柄的工作模式、固件和游戏。

| 组件 | 包内位置 | 对应版本及源码 |
| --- | --- | --- |
| SDL 3.4.22 | SDL3.dll | [SDL](https://github.com/libsdl-org/SDL/tree/release-3.4.22) |
| ViGEmBus 1.22.0 | drivers | [ViGEmBus](https://github.com/nefarius/ViGEmBus/tree/v1.22.0) |
| USB/IP 共享端 5.3.0 | drivers | [usbipd-win 源码](https://github.com/dorssel/usbipd-win/tree/v5.3.0) 与 [源码归档](https://github.com/dorssel/usbipd-win/archive/refs/tags/v5.3.0.zip) |
| USB/IP 接入端 0.9.8.1 | drivers | [usbip-win2](https://github.com/vadimgrn/usbip-win2/tree/v.0.9.8.1) |
| OpenSSH 10.4p1 Preview 客户端 | OpenSSH | [发行版](https://github.com/PowerShell/Win32-OpenSSH/releases/tag/10.4.0.0p1-Preview) |

随包 ssh.exe 保留微软签名。libcrypto.dll 从 [LibreSSL 4.3.3 源码](https://cdn.openbsd.org/pub/OpenBSD/LibreSSL/libressl-4.3.3.tar.gz) 编译，编译器将源码路径映射到相对目录。此 DLL 不带微软签名，授权见 licenses/LibreSSL.txt。

远程打印适配器和虚拟显示驱动分别位于 drivers/RustDeskPrinterDriver 与 usbmmidd_v2。安装 USB/IP 共享端会安装系统服务，并可能允许局域网通过 TCP 3240 访问共享设备。仅在可信网络中按需启用，使用后解除共享。安装 OpenSSH 客户端不会启用 SSH 服务。
