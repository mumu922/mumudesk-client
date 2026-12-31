import 'dart:convert';

import 'package:uuid/uuid.dart';

/// Port rules shared by saved TCP mappings and interactive service tunnels.
int? parseServicePort(String text) {
  if (!RegExp(r'^[0-9]{1,5}$').hasMatch(text)) return null;
  final port = int.parse(text);
  return port >= 1 && port <= 65535 ? port : null;
}

List<String> sshArguments(
    String peerId, int localPort, int remotePort, String username) {
  if (peerId.isEmpty ||
      parseServicePort('$localPort') == null ||
      parseServicePort('$remotePort') == null ||
      !RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}$').hasMatch(username)) {
    throw const FormatException('请输入有效的 SSH 用户名和端口');
  }
  // The same target gets the same known_hosts entry across local port changes.
  final alias =
      const Uuid().v5(Uuid.NAMESPACE_URL, jsonEncode([peerId, remotePort]));
  return [
    '-o',
    'HostKeyAlias=mumudesk-$alias',
    '-o',
    'StrictHostKeyChecking=ask',
    '-p',
    '$localPort',
    '-l',
    username,
    '127.0.0.1'
  ];
}

class UsbDevice {
  final String busId;
  final String description;
  final bool shared;
  final bool attached;
  // The instance ID is for local comparison only and is never shown or sent.
  final String? _instance;
  const UsbDevice(this.busId, this.description,
      {this.shared = false, this.attached = false, String? instance})
      : _instance = instance;

  bool sameLocalDevice(UsbDevice other) =>
      _instance != null &&
      _instance!.isNotEmpty &&
      _instance == other._instance &&
      busId == other.busId;

  bool get canIdentify => _instance?.isNotEmpty == true;

  static const _bus = r'[0-9]{1,3}-[0-9]{1,3}(?:\.[0-9]{1,3}){0,6}';
  static bool valid(String id) => RegExp('^$_bus\$').hasMatch(id);

  static String _label(String text) {
    final clean = text
        .replaceAll(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'), '')
        .trim();
    return String.fromCharCodes(clean.runes.take(128));
  }

  static List<UsbDevice> exported(String output) {
    final pattern =
        RegExp('^[ \\t]*($_bus)[ \\t]*:[ \\t]*(.*)\$', multiLine: true);
    final unique = <String, UsbDevice>{};
    for (final match in pattern.allMatches(output.replaceAll('\r', ''))) {
      final bus = match[1]!;
      if (unique.containsKey(bus)) {
        throw const FormatException('Duplicate USB bus');
      }
      unique[bus] = UsbDevice(bus, _label(match[2]!), shared: true);
    }
    return unique.values.toList();
  }

  static List<UsbDevice> local(String output) {
    final data = jsonDecode(output.replaceFirst(RegExp(r'^\uFEFF'), ''));
    if (data is! Map || data['Devices'] is! List) throw const FormatException();
    return [
      for (final device in data['Devices'])
        if (device is Map &&
            device['BusId'] is String &&
            valid(device['BusId']))
          UsbDevice(
              device['BusId'], _label(device['Description']?.toString() ?? ''),
              instance: device['InstanceId'] as String?,
              shared: device['PersistedGuid'] != null,
              attached: device['ClientIPAddress'] != null),
    ];
  }

  /// Only offer to remove devices owned by this loopback mapping.
  static Map<String, int> imported(String output, int localPort) {
    final devices = <String, int>{};
    final seen = <int>{};
    int? port;
    for (final line in const LineSplitter().convert(output)) {
      final record = RegExp(r'^Port\s+(\d+):').firstMatch(line.trim());
      if (record != null) {
        if (port != null) {
          throw const FormatException('Missing USB/IP endpoint');
        }
        port = int.tryParse(record[1]!);
        if (port == null || port < 1 || port > 255 || !seen.add(port)) {
          throw const FormatException('Invalid USB/IP port');
        }
        continue;
      }
      if (port == null) continue;
      final text = line.trim();
      if (!RegExp(r'^->\s+usbip://').hasMatch(text)) continue;
      final url =
          RegExp(r'^->\s+usbip://127\.0\.0\.1:(\d+)/(\S+)$').firstMatch(text);
      if (url != null && url[1] == '$localPort') {
        if (!valid(url[2]!) || devices.containsKey(url[2])) {
          throw const FormatException('Ambiguous USB/IP device');
        }
        devices[url[2]!] = port;
      }
      port = null;
    }
    if (port != null || (seen.isEmpty && output.trim().isNotEmpty)) {
      throw const FormatException('Unrecognized USB/IP list');
    }
    return devices;
  }
}
