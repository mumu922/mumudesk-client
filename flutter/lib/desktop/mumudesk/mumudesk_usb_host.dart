import 'package:flutter/material.dart';
import 'package:flutter_hbb/native/win32.dart'
    if (dart.library.html) 'package:flutter_hbb/web/win32.dart';
import 'package:flutter_hbb/utils/mumudesk_services.dart';

import 'mumudesk_theme.dart';

class MuMuUsbHost extends StatefulWidget {
  final bool canShare;
  const MuMuUsbHost({super.key, required this.canShare});

  @override
  State<MuMuUsbHost> createState() => _MuMuUsbHostState();
}

class _MuMuUsbHostState extends State<MuMuUsbHost> {
  List<UsbDevice> _devices = [];
  String? _message;
  bool _busy = false;

  Future<void> _refresh([UsbDevice? change]) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      if (change != null) {
        final current = UsbDevice.local(await runUsbTool('state'));
        if (!mounted) return;
        if ((!change.shared && !widget.canShare) ||
            !current.any((d) =>
                d.busId == change.busId &&
                d.description == change.description &&
                d.shared == change.shared &&
                !d.attached)) {
          _devices = current;
          _message = '设备或权限已变化，请重新选择。';
          return;
        }
        await runUsbTool(change.shared ? 'unbind' : 'bind',
            busId: change.busId);
      }
      _devices = UsbDevice.local(await runUsbTool('state'));
      if (_devices.isEmpty) _message = '没有可管理的 USB 设备。';
    } on UnsupportedError {
      _message = '请检查本机是否已安装 usbipd-win。';
    } catch (_) {
      _message = '请检查 usbipd-win 服务和当前用户权限。更改共享需要本机管理员权限。';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm(UsbDevice device) async {
    final action = device.shared ? '停止共享' : '共享设备';
    final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: Text('$action · ${device.busId}'),
              scrollable: true,
              content: Text(device.shared
                  ? '确定停止共享“${device.description}”吗？'
                  : '确定通过系统 USB/IP 服务共享“${device.description}”吗？\n\n'
                      '共享会持续到手动停止。能访问本机 TCP 3240 端口的其他电脑也可能接入，请先确认防火墙仅允许可信来源。'
                      '接入期间本机可能无法使用此设备。请勿共享唯一的键盘、鼠标或安全密钥。'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(action)),
              ],
            ));
    if (yes == true && mounted) await _refresh(device);
  }

  @override
  Widget build(BuildContext context) => MuMuSettingsCard(
        title: '本机 USB/IP 共享',
        subtitle:
            '由已安装的 usbipd-win 管理。共享后，请在另一台电脑通过“USB/IP 外设”接入。关闭程序不会停止系统共享。',
        icon: Icons.usb_rounded,
        children: [
          if (!widget.canShare) const Text('当前未允许 TCP 隧道，仍可在这里停止已有共享。'),
          Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _busy ? null : () => _refresh(),
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: Text(_busy ? '读取中…' : '读取本机 USB 设备'),
              )),
          if (_message != null) Text(_message!),
          for (final device in _devices)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(device.description,
                  maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                  '总线 ${device.busId} · ${device.attached ? "使用中" : device.shared ? "已共享" : "未共享"}'),
              trailing: OutlinedButton(
                onPressed: _busy ||
                        device.attached ||
                        (!device.shared && !widget.canShare)
                    ? null
                    : () => _confirm(device),
                child: Text(device.shared ? '停止共享' : '共享'),
              ),
            ),
        ],
      );
}
