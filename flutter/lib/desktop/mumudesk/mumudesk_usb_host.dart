import 'dart:async';
import 'dart:io' show ProcessException;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show canBeBlocked;
import 'package:flutter_hbb/models/state_model.dart' show stateGlobal;
import 'package:flutter_hbb/native/win32.dart'
    if (dart.library.html) 'package:flutter_hbb/web/win32.dart';
import 'package:flutter_hbb/utils/mumudesk_services.dart';

import '../../common/widgets/vigem_installer_stub.dart'
    if (dart.library.io) '../../common/widgets/vigem_installer_io.dart';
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
        if (stateGlobal.videoConnCount.value > 0 && await canBeBlocked()) {
          _message = '当前连接不允许修改系统共享。';
          return;
        }
        final current = UsbDevice.local(await runUsbTool('state'));
        if (!mounted) return;
        if ((!change.shared && !widget.canShare) ||
            !current.any((d) =>
                d.sameLocalDevice(change) &&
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
      if (change != null) {
        final confirmed = _devices
            .any((d) => d.sameLocalDevice(change) && d.shared != change.shared);
        _message = !confirmed
            ? '系统未确认该设备的共享变更。请检查设备和管理员授权后刷新。'
            : change.shared
                ? '系统已取消该设备共享。'
                : '系统已记录该设备共享，请在主控端核对能否接入。';
      } else if (_devices.isEmpty) {
        _message = '没有可管理的 USB 设备。';
      }
    } on UnsupportedError {
      _devices = [];
      _message = '请检查本机是否已安装 usbipd-win。';
    } on ProcessException catch (e) {
      _devices = [];
      _message = e.errorCode == 1223
          ? '管理员授权已取消，请刷新设备状态。'
          : '系统未完成操作，请检查 usbipd-win 服务后刷新。';
    } on TimeoutException {
      _devices = [];
      _message = '等待 USB/IP 服务超时，请刷新后核对结果。';
    } catch (_) {
      _devices = [];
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
                  ? '确定停止共享“${device.description}”吗？系统可能请求管理员授权。'
                  : '确定通过系统 USB/IP 服务共享“${device.description}”吗？系统可能请求管理员授权。\n\n'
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
        subtitle: '在此共享本机设备，再从另一台电脑的「USB/IP 外设」接入。',
        icon: Icons.usb_rounded,
        children: [
          Container(
            decoration: BoxDecoration(
              color: MuMuPalette.amberSoft,
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.all(12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.shield_outlined, size: 17, color: MuMuPalette.amber),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '安装 usbipd-win 会添加系统服务和局域网防火墙规则。仅在可信网络共享，退出MuMuDesk后共享仍会继续。',
                  style: muMuText(fontSize: 12, height: 1.5),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 10, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: _busy ? null : () => _refresh(),
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: Text(_busy ? '读取中…' : '读取本机 USB 设备'),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : installUsbServer,
              icon: const Icon(Icons.extension_rounded, size: 17),
              label: const Text('安装共享端 usbipd-win'),
            ),
          ]),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: LinearProgressIndicator(),
            ),
          for (final hint in [
            if (!widget.canShare) '当前未允许 TCP 隧道，仍可在这里停止已有共享。',
            if (_devices.any((device) => !device.canIdentify))
              '部分设备缺少实例标识，请更新 usbipd-win 后重试。',
            if (_message != null) _message!,
          ])
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(hint, style: muMuText(fontSize: 13, height: 1.45)),
            ),
          for (final device in _devices)
            MuMuUsbDeviceTile(
              description: device.description,
              busId: device.busId,
              status: device.attached ? '使用中' : device.shared ? '已共享' : '未共享',
              action: device.shared ? '停止共享' : '共享',
              onPressed: _busy ||
                      !device.canIdentify ||
                      device.attached ||
                      (!device.shared && !widget.canShare)
                  ? null
                  : () => _confirm(device),
            ),
        ],
      );
}

class MuMuUsbDeviceTile extends StatelessWidget {
  final String description;
  final String busId;
  final String status;
  final String action;
  final VoidCallback? onPressed;

  const MuMuUsbDeviceTile({
    super.key,
    required this.description,
    required this.busId,
    required this.status,
    required this.action,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final details = Row(children: [
      const Icon(Icons.usb_rounded, size: 20, color: MuMuPalette.teal),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Tooltip(
              message: description,
              child: Text(description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: muMuText(fontSize: 13, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(height: 4),
            Text('总线 $busId · $status',
                style: muMuText(fontSize: 12, color: MuMuPalette.inkMuted)),
          ],
        ),
      ),
    ]);
    final button = OutlinedButton(onPressed: onPressed, child: Text(action));
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: MuMuPalette.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MuMuPalette.border),
      ),
      child: LayoutBuilder(builder: (context, constraints) {
        final labelWidth = MediaQuery.textScalerOf(context).scale(13) * 18;
        if (constraints.maxWidth < 96 + labelWidth) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            details,
            const SizedBox(height: 8),
            button,
          ]);
        }
        return Row(children: [
          Expanded(child: details),
          const SizedBox(width: 12),
          button,
        ]);
      }),
    );
  }
}
