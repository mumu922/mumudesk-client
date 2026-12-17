import 'dart:convert';

import '../common.dart' show decode_http_response, gFFI;
import '../utils/http_service.dart' as http;
import '../utils/mumudesk_api.dart';
import '../utils/mumudesk_credentials.dart';
import 'mumudesk_groups.dart';
import 'platform_model.dart';

class MuMuGroupSync {
  final String account;
  final String? login = MuMuDeskCredential.currentLogin;

  MuMuGroupSync(this.account);

  bool get current =>
      login != null &&
      login == MuMuDeskCredential.currentLogin &&
      account == MuMuDeskCredential.currentAccount;

  Future<MuMuGroupSnapshot> _post(
      String path, Map<String, dynamic> data) async {
    final server = Uri.parse(await bind.mainGetApiServer());
    if (server.scheme != 'https' &&
        !(server.scheme == 'http' && server.host == '127.0.0.1')) {
      throw const FormatException('分组同步需要 HTTPS 连接');
    }
    if (!current) throw const FormatException('登录已变化，请重新打开地址簿');
    final token = bind.mainGetLocalOption(key: 'access_token');
    final response = await http.post(server.resolve(path),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode(data));
    if (!current) throw const FormatException('登录已变化，请重新打开地址簿');
    final error = muMuSessionError(response.statusCode, response.bodyBytes);
    if (error != null) {
      await gFFI.userModel.reset(resetOther: true);
      throw FormatException(error);
    }
    switch (response.statusCode) {
      case 200:
        try {
          return MuMuGroupSnapshot.decode(decode_http_response(response));
        } on FormatException {
          throw const FormatException('无法确认云端分组，请刷新后核对');
        }
      case 404:
        throw const FormatException('服务器暂未提供分组同步，本机分组仍可用');
      case 409:
      case 412:
        throw const FormatException('地址簿或分组已变化，请刷新后重试');
      default:
        throw const FormatException('服务器未确认分组，请刷新后核对');
    }
  }

  Future<MuMuGroupSnapshot> read() => _post('/api/ab/groups/get', {});

  Future<MuMuGroupSnapshot> write(int previous, MuMuGroups groups) async {
    final saved = await _post('/api/ab/groups', {
      'revision': previous,
      'groups': jsonDecode(groups.encode()),
    });
    if (saved.confirms(previous, groups)) {
      final confirmed = await read();
      if (confirmed.confirms(previous, groups)) return confirmed;
    }
    throw const FormatException('分组写入结果与预期不符，请刷新后核对');
  }
}
