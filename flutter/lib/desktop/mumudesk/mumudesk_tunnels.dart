import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/native/win32.dart'
    if (dart.library.html) 'package:flutter_hbb/web/win32.dart';
import 'package:flutter_hbb/utils/mumudesk_services.dart';
import 'package:get/get.dart';

import '../../common/widgets/vigem_installer_stub.dart'
    if (dart.library.io) '../../common/widgets/vigem_installer_io.dart';
import 'mumudesk_theme.dart';
import 'mumudesk_usb_host.dart' show MuMuUsbDeviceTile;

class MuMuTunnels extends StatelessWidget {
  final FFI ffi;
  final String peerId;
  final RxString selected;
  final Widget mapping;
  const MuMuTunnels(
      {super.key,
      required this.ffi,
      required this.peerId,
      required this.selected,
      required this.mapping});

  @override
  Widget build(BuildContext context) {
    final pages = {
      'tcp': ('端口映射', mapping),
      if (!isTerminalMenuHidden())
        'ssh': ('SSH', _SshPanel(ffi: ffi, peerId: peerId)),
      'usbip': ('USB/IP', _UsbPanel(ffi: ffi)),
    };
    return Obx(() {
      final key = pages.containsKey(selected.value) ? selected.value : 'tcp';
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 10, runSpacing: 6, children: [
          for (final entry in pages.entries)
            ChoiceChip(
              selected: entry.key == key,
              label: Text(entry.value.$1),
              onSelected: (_) => selected.value = entry.key,
            ),
        ]),
        const SizedBox(height: 12),
        Expanded(
            child: IndexedStack(
          index: pages.keys.toList().indexOf(key),
          sizing: StackFit.expand,
          children: pages.values.map((p) => p.$2).toList(),
        )),
      ]);
    });
  }
}

Future<int> _openListener(FFI ffi, String service) async {
  if (ffi.closed) throw StateError('closed');
  final port = await bind.sessionGetCommon(
      sessionId: ffi.sessionId,
      key: 'mumudesk-open-local-service',
      param: service);
  final parsed = parseServicePort(port ?? '');
  if (ffi.closed || parsed == null) throw StateError('listener');
  return parsed;
}

Future<bool> _listening(FFI ffi, int port) async {
  if (ffi.closed) return false;
  final state = await bind.sessionGetCommon(
      sessionId: ffi.sessionId,
      key: 'mumudesk-local-service-listening',
      param: '$port');
  if (state == 'true') return true;
  if (state == 'false') return false;
  throw StateError('listener status');
}

Future<void> _closeListener(FFI ffi, int port) async {
  if (!ffi.closed) {
    await bind.sessionSetCommon(
        sessionId: ffi.sessionId,
        key: 'mumudesk-close-local-service',
        value: '$port');
    for (var i = 0; i < 30; i++) {
      if (!await _listening(ffi, port)) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw TimeoutException('listener');
  }
}

class _SshPanel extends StatefulWidget {
  final FFI ffi;
  final String peerId;
  const _SshPanel({required this.ffi, required this.peerId});

  @override
  State<_SshPanel> createState() => _SshPanelState();
}

class _SshPanelState extends State<_SshPanel> {
  final _user = TextEditingController();
  final _port = TextEditingController(text: '22');
  int? _listener;
  bool _busy = false;
  String? _message;

  @override
  void dispose() {
    _user.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    if (_busy) return;
    int? reserved;
    final user = _user.text.trim();
    final target = parseServicePort(_port.text);
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      if (target == null) throw const FormatException('请输入有效端口');
      sshArguments(widget.peerId, 1, target, user);
      if (_listener != null && !await _listening(widget.ffi, _listener!)) {
        _listener = null;
      }
      final port = _listener ?? await _openListener(widget.ffi, 'ssh:$target');
      if (_listener == null) reserved = port;
      if (!mounted) return;
      if (launchSystemSsh(widget.peerId, port, target, user)) {
        _listener = port;
        _message = '已打开系统 SSH 客户端，请按提示完成远控验证和 SSH 登录。';
      } else {
        _message = '系统及随包 OpenSSH 均未能打开，请检查安装目录。';
      }
    } on FormatException catch (e) {
      _message = e.message;
    } catch (_) {
      _message = '无法开启本机通道，请检查会话状态后重试。';
    } finally {
      if (reserved != null && _listener == null) {
        try {
          await _closeListener(widget.ffi, reserved);
        } catch (_) {
          _listener = reserved;
          _message = '通道未关闭，请停止监听或关闭标签。';
        }
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    if (_listener == null || _busy) return;
    setState(() => _busy = true);
    try {
      await _closeListener(widget.ffi, _listener!);
      _listener = null;
      _message = '已停止接受新连接。请在系统 SSH 窗口退出已有连接。';
    } catch (_) {
      _message = '请关闭当前标签以结束通道。';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(children: [
        MuMuSettingsCard(
          title: 'SSH 终端',
          icon: Icons.terminal_rounded,
          subtitle: '通过当前设备的 TCP 隧道访问其 SSH 服务。请在系统窗口核对主机指纹并登录，密码由 OpenSSH 处理。',
          children: [
            Wrap(spacing: 12, runSpacing: 14, children: [
              SizedBox(
                  width: 232,
                  child: TextField(
                      controller: _user,
                      autocorrect: false,
                      enableSuggestions: false,
                      enabled: !_busy,
                      decoration: const InputDecoration(labelText: 'SSH 用户名'))),
              SizedBox(
                  width: 145,
                  child: TextField(
                      controller: _port,
                      enabled: _listener == null && !_busy,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(5)
                      ],
                      decoration: const InputDecoration(labelText: '远端端口'))),
            ]),
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(
                  onPressed: _busy ? null : _open,
                  icon: const Icon(Icons.open_in_new),
                  label: Text(_listener == null ? '打开 SSH' : '新建 SSH 窗口')),
              if (_listener != null)
                OutlinedButton(
                    onPressed: _busy ? null : _stop, child: const Text('停止监听')),
            ]),
            if (_listener != null)
              Text('127.0.0.1:$_listener → 远端 127.0.0.1:${_port.text}'),
            if (_message != null)
              Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_message!)),
          ],
        ),
      ]);
}

class _UsbPanel extends StatefulWidget {
  final FFI ffi;
  const _UsbPanel({required this.ffi});
  @override
  State<_UsbPanel> createState() => _UsbPanelState();
}

class _UsbPanelState extends State<_UsbPanel> {
  int? _listener;
  bool _busy = false;
  String? _message;
  List<UsbDevice> _devices = [];
  Map<String, int> _attached = {};
  DateTime? _readAt;

  Future<Map<String, int>> _ports(int port) async =>
      UsbDevice.imported(await runUsbTool('port'), port);

  Future<void> _run(Future<void> Function(int) action) async {
    if (_busy) return;
    final opening = _listener == null;
    var completed = false;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      _listener ??= await _openListener(widget.ffi, 'usbip');
      if (!mounted) return;
      if (!await _listening(widget.ffi, _listener!)) {
        _listener = null;
        throw StateError('listener');
      }
      if (!mounted) return;
      await action(_listener!);
      _readAt = _listener == null ? null : DateTime.now();
      completed = true;
    } on UnsupportedError {
      _message = '请检查本机是否已安装兼容的 usbip-win2 客户端与驱动。';
    } on StateError {
      _message = '当前通道不可用，请重新打开端口映射。';
    } on TimeoutException {
      _message = '等待超时，请检查远端授权和 USB/IP 服务后刷新。';
    } catch (_) {
      _message = '操作失败，请检查双方驱动、远端共享状态和会话权限，再刷新设备列表。';
    } finally {
      if (opening && !completed && _listener != null && _attached.isEmpty) {
        try {
          await _closeListener(widget.ffi, _listener!);
          _listener = null;
        } catch (_) {
          _message = '通道未关闭，请关闭当前标签。';
        }
      }
      if (!completed) {
        _devices = [];
        _attached = {};
        _readAt = null;
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() => _run((port) async {
        _attached = await _ports(port);
        if (!mounted) return;
        final output = await runUsbTool('list', localPort: port);
        _devices = UsbDevice.exported(output);
        if (_devices.isEmpty && _attached.isEmpty) _message = '未发现已共享设备。';
      });

  Future<void> _change(String id, bool attach) async {
    final selected = _devices.where((d) => d.busId == id).firstOrNull;
    final expectedPort = _attached[id];
    if (attach && selected == null || !attach && expectedPort == null) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(attach ? '接入 USB 设备 $id' : '断开 USB 设备 $id'),
        scrollable: true,
        content: Text(attach
            ? '请确认设备来源可信。接入期间对方可能无法使用这个设备，关闭通道前请先断开。'
            : '请先保存正在使用的数据，并安全弹出存储设备。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(attach ? '接入' : '断开')),
        ],
      ),
    );
    if (approved != true || !mounted) return;
    await _run((port) async {
      final current = await _ports(port);
      if (!mounted) return;
      int? requestedPort;
      if (attach && !current.containsKey(id)) {
        final fresh =
            UsbDevice.exported(await runUsbTool('list', localPort: port));
        if (!mounted) return;
        if (!fresh.any(
            (d) => d.busId == id && d.description == selected!.description)) {
          _devices = fresh;
          _attached = current;
          _message = '远端设备已发生变化，请重新选择。';
          return;
        }
        if (!await _listening(widget.ffi, port) || !mounted) {
          throw StateError('listener');
        }
        final result = await runUsbTool('attach', localPort: port, busId: id);
        requestedPort = int.tryParse(result.trim());
      } else if (!attach && current[id] != null) {
        if (current[id] != expectedPort) {
          _attached = current;
          _message = '驱动端口已变化，请重新核对设备后断开。';
          return;
        }
        await runUsbTool('detach', hubPort: expectedPort);
      }
      for (var i = 0; i < 5; i++) {
        if (!mounted) return;
        if (i > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 450));
        }
        _attached = await _ports(port);
        if (attach
            ? _attached.containsKey(id) &&
                (requestedPort == null || _attached[id] == requestedPort)
            : !_attached.containsKey(id)) {
          _message = attach ? '本机驱动已接入设备。' : '本机驱动已断开设备。';
          return;
        }
      }
      _message = '驱动尚未确认操作，请刷新状态。';
    });
  }

  Future<void> _stop() => _run((port) async {
        _attached = await _ports(port);
        if (_attached.isNotEmpty) {
          _message = '请先断开本通道已接入的设备。';
          return;
        }
        await _closeListener(widget.ffi, port);
        _listener = null;
        _devices = [];
        _message = '已停止 USB/IP 监听。';
      });

  @override
  Widget build(BuildContext context) {
    final devices = {for (final d in _devices) d.busId: d.description};
    for (final id in _attached.keys) {
      devices.putIfAbsent(id, () => '已接入的设备');
    }
    return ListView(children: [
      MuMuSettingsCard(
        title: '接入远端 USB 设备',
        icon: Icons.usb_rounded,
        subtitle:
            '请先在远端的安全设置中共享设备。本机使用 USB/IP 驱动，通过临时隧道接入。',
        children: [
          Wrap(spacing: 10, runSpacing: 8, children: [
            FilledButton.icon(
                onPressed: _busy ? null : _refresh,
                icon: const Icon(Icons.refresh),
                label: const Text('读取共享设备')),
            OutlinedButton.icon(
                onPressed: _busy ? null : installUsbClient,
                icon: const Icon(Icons.extension_rounded, size: 17),
                label: const Text('安装本机接入驱动')),
            if (_listener != null)
              OutlinedButton(
                  onPressed: _busy || _attached.isNotEmpty ? null : _stop,
                  child: const Text('停止监听')),
          ]),
          if (_busy)
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: LinearProgressIndicator()),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_message!, style: muMuText(fontSize: 13, height: 1.45)),
            ),
          if (_readAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text('上次读取 ${_readAt.toString().substring(11, 19)}，插拔设备后请刷新。',
                  style: muMuText(fontSize: 12, color: MuMuPalette.inkMuted)),
            ),
          for (final entry in devices.entries)
            MuMuUsbDeviceTile(
              description: entry.value,
              busId: entry.key,
              status: _attached[entry.key] == null
                  ? '未接入'
                  : '已接入端口 ${_attached[entry.key]}',
              action: _attached.containsKey(entry.key) ? '断开' : '接入',
              onPressed: _busy
                  ? null
                  : () => _change(entry.key, !_attached.containsKey(entry.key)),
            ),
        ],
      ),
    ]);
  }
}
