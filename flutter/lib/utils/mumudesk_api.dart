import 'dart:convert';

Map<String, dynamic>? decodeMuMuDeskAddressBookData(dynamic data) {
  final decoded = data is String ? jsonDecode(data) : data;
  if (decoded == null) return null;
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('地址簿响应格式错误');
  }
  return decoded;
}

String? muMuDeskChangeIdError(String status) {
  switch (status) {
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
