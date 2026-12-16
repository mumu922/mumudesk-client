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

  static MuMuDeskCredential? forDevice(String id) {
    if (!isWindows ||
        appName != 'MuMuDesk' ||
        !RegExp(r'^[A-Za-z0-9_-]{6,16}$').hasMatch(id) ||
        bind.mainGetLocalOption(key: 'access_token').isEmpty) {
      return null;
    }
    final user = UserModel.getLocalUserInfo();
    final email = user?['email']?.toString().trim().toLowerCase() ?? '';
    final name = user?['name']?.toString().trim() ?? '';
    if (email.isEmpty && name.isEmpty) return null;
    final account = email.isNotEmpty ? 'email/$email' : 'name/$name';
    final key = const Uuid().v5(Uuid.NAMESPACE_URL, jsonEncode([account, id]));
    return MuMuDeskCredential._('MuMuDesk/connect/v1/$key');
  }

  String? read() => readWindowsCredential(_target);
  bool save(String password) => saveWindowsCredential(_target, password);
  bool delete() => deleteWindowsCredential(_target);
}
