import 'dart:convert';

// A proxy or a restricted endpoint can also return 403. Only the account
// service's explicit disabled response invalidates the local login.
String? muMuSessionError(int statusCode, List<int> body) {
  if (statusCode == 401) return '登录已过期，请重新登录';
  if (statusCode != 403 && statusCode != 400) return null;
  try {
    final data = jsonDecode(utf8.decode(body));
    if (data is! Map) return null;
    if (statusCode == 400 && data['error'] == 'Invalid token') {
      return '登录已过期，请重新登录';
    }
    if (statusCode == 403 && data['error'] == 'Account disabled') {
      return '账号已被禁用，请联系管理员';
    }
  } on FormatException {
    return null;
  }
  return null;
}

Map<String, dynamic>? decodeMuMuDeskAddressBookData(dynamic data) {
  final decoded = data is String ? jsonDecode(data) : data;
  if (decoded == null) return null;
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('地址簿响应格式错误');
  }
  return decoded;
}

/// Only the two fields in the public address book participate in read-back.
/// Reject duplicate IDs rather than silently overwriting one device's alias.
String muMuBookSnapshot(dynamic data) {
  final book = decodeMuMuDeskAddressBookData(data);
  final entries = book == null ? const [] : book['peers'];
  if (entries is! List) throw const FormatException('缺少设备列表');
  final aliases = <String, String>{};
  for (final entry in entries) {
    if (entry is! Map) throw const FormatException('设备格式错误');
    final value = entry['id'];
    if (value is! int && value is! String)
      throw const FormatException('设备 ID 格式错误');
    final id = value.toString().trim();
    final alias = entry['alias'] ?? '';
    if (id.isEmpty || aliases.containsKey(id) || alias is! String) {
      throw const FormatException('设备 ID 重复或备注格式错误');
    }
    aliases[id] = alias;
  }
  final ids = aliases.keys.toList()..sort();
  return jsonEncode({for (final id in ids) id: aliases[id]});
}

String? muMuBookTag(Map<String, String> headers) {
  for (final header in headers.entries) {
    if (header.key.toLowerCase() != 'etag') continue;
    final value = header.value.trim();
    if (RegExp(r'^"[^"\r\n]+"$').hasMatch(value)) return value;
  }
  return null;
}

String? muMuDeskChangeIdError(String status) {
  switch (status) {
    case 'id_unchanged':
      return '新 ID 与当前设备 ID 相同';
    case 'id_service_unavailable':
      return '无法向本机服务确认当前 ID，请先启动服务';
    case 'id_start_failed':
      return '未能启动修改任务，请稍后重试';
    case 'id_busy':
      return '另一个 ID 修改请求仍在处理中';
    case 'id_unconfirmed':
      return '未能确认本次修改结果，请先核对本机 ID 再重试';
    case 'id_not_saved':
      return '服务器已确认修改，但本机服务未确认保存。请先核对当前 ID，避免重复提交';
    case 'UUID_MISMATCH':
      return '设备身份校验失败，无法修改 ID，请确认当前设备的注册信息';
    case 'Not available':
    case 'ID_EXISTS':
      return '该 ID 已被占用，请使用其他 ID';
    case 'Invalid format':
    case 'INVALID_ID_FORMAT':
      return 'ID 必须为 6–16 位，以英文字母开头，仅允许字母、数字、下划线和连字符';
    case 'Too frequent':
      return '修改过于频繁，请稍后重试';
    case 'server_not_support':
      return '服务器不支持修改 ID';
    case 'Server error':
      return '服务器处理失败，请稍后重试';
    case 'Unknown error':
      return '修改 ID 失败，服务器未确认修改结果';
    case 'Failed to connect to rendezvous server':
      return '无法连接 ID 服务器，请检查网络后重试';
    default:
      return null;
  }
}
