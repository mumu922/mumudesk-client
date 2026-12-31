import 'dart:convert';

import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/user_model.dart';
import 'package:flutter_hbb/native/win32.dart'
    if (dart.library.html) 'package:flutter_hbb/web/win32.dart';
import 'package:uuid/uuid.dart';

/// A per-user, per-device credential, local to this Windows machine.
class MuMuDeskCredential {
  final String _target;

  MuMuDeskCredential._(this._target);

  // Bind a long-lived dialog or cached book to this login without retaining
  // another copy of the bearer token. Logging in again invalidates both.
  static String? get currentLogin {
    final token = bind.mainGetLocalOption(key: 'access_token');
    return token.isEmpty ? null : const Uuid().v5(Uuid.NAMESPACE_URL, token);
  }

  static String? get currentAccount {
    if (!isWindows ||
        appName != 'MuMuDesk' ||
        bind.mainGetLocalOption(key: 'access_token').isEmpty) {
      return null;
    }
    final user = UserModel.getLocalUserInfo();
    final email = user?['email']?.toString().trim().toLowerCase() ?? '';
    final name = user?['name']?.toString().trim() ?? '';
    if (email.isEmpty && name.isEmpty) return null;
    return email.isNotEmpty ? 'email/$email' : 'name/$name';
  }

  static bool supportsId(String id) =>
      RegExp(r'^[A-Za-z0-9_-]{6,16}$').hasMatch(id);

  static MuMuDeskCredential? forDevice(String id) {
    final account = currentAccount;
    if (account == null || !supportsId(id)) return null;
    final key = const Uuid().v5(Uuid.NAMESPACE_URL, jsonEncode([account, id]));
    return MuMuDeskCredential._('MuMuDesk/connect/v1/$key');
  }

  static MuMuDeskCredential forVault(String account) {
    final key = const Uuid().v5(Uuid.NAMESPACE_URL, account);
    return MuMuDeskCredential._('MuMuDesk/vault/v1/$key');
  }

  String? read() => readWindowsCredential(_target);
  bool save(String password) =>
      saveWindowsCredential(_target, password) && read() == password;
  bool delete() => deleteWindowsCredential(_target);
}
