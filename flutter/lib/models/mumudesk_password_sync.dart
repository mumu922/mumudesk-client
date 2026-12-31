import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../common.dart';
import '../utils/http_service.dart' as http;
import '../utils/mumudesk_api.dart';
import '../utils/mumudesk_credentials.dart';
import '../utils/mumudesk_vault.dart';
import 'ab_model.dart';
import 'platform_model.dart';

class PasswordSyncError implements Exception {
  final String message;
  const PasswordSyncError(this.message);
}

/// One operation per main window. Native HTTP responses are keyed by URL.
/// Recheck the session before consuming a response or touching local credentials.
class MuMuPasswordSync {
  final error = ValueNotifier<String?>(null);
  bool _busy = false;

  static String _indexKey(String account) =>
      'mumudesk-vault-${const Uuid().v5(Uuid.NAMESPACE_URL, account)}';

  bool get enabled {
    final account = MuMuDeskCredential.currentAccount;
    return account != null &&
        bind.mainGetLocalOption(key: _indexKey(account)).isNotEmpty;
  }

  Future<T> _run<T>(Future<T> Function(_SyncSession) operation,
      {bool clearError = true}) async {
    if (_busy) throw const PasswordSyncError('密码正在同步，请稍后重试');
    final session = _SyncSession();
    _busy = true;
    try {
      final result = await operation(session);
      session.ensureCurrent();
      if (clearError) error.value = null;
      return result;
    } on PasswordSyncError {
      rethrow;
    } on SecretBoxAuthenticationError {
      throw const PasswordSyncError('同步口令不正确或密文验证失败，本机密码已保留');
    } on FormatException {
      throw const PasswordSyncError('加密同步数据格式错误，请刷新后重试');
    } catch (_) {
      throw const PasswordSyncError('无法完成密码同步，请检查网络和本机凭据管理器');
    } finally {
      session.key?.destroy();
      _busy = false;
    }
  }

  Future<String?> cloudRevision() =>
      _run((session) async => (await session.get())?.revision,
          clearError: false);

  Future<void> enable(String passphrase, {required bool create}) =>
      _run((session) async {
        if (passphrase.trim().runes.length < 12 ||
            passphrase.runes.length > 128) {
          throw const PasswordSyncError('请使用 12–128 位独立同步口令');
        }
        final existing = await session.get();
        if (create != (existing == null)) {
          throw const PasswordSyncError('云端状态已变化，请关闭后重新打开');
        }
        final (vault, key) = existing == null
            ? await MuMuVault.create(session.account, passphrase)
            : (existing, await existing.unlock(passphrase));
        session.key = key;
        final passwords = await vault.decrypt(key);
        session.ensureCurrent();
        final ids = session.deviceIds;
        session.ensureBookContainsPasswords(ids, passwords);
        // Unlocking an existing vault is a download. A missing entry may have
        // been deliberately removed on another PC while this one was offline.
        if (create) {
          for (final id in ids) {
            session.ensureCurrent();
            final password = MuMuDeskCredential.forDevice(id)?.read();
            if (password == null || password.isEmpty) continue;
            await vault.setPassword(id, password, key);
            passwords[id] = password;
          }
          await session.write(vault.toRequest());
        }
        final localKey =
            jsonEncode([vault.salt, base64Encode(await key.extractBytes())]);
        session.ensureCurrent();
        if (!MuMuDeskCredential.forVault(session.account).save(localKey)) {
          throw const PasswordSyncError('无法在本机保存解锁密钥，请重新解锁');
        }
        await session.apply(passwords);
      });

  Future<bool> refresh() async {
    if (!enabled) return false;
    final account = MuMuDeskCredential.currentAccount;
    final login = MuMuDeskCredential.currentLogin;
    try {
      await _run((session) async {
        final (_, _, passwords) = await session.readUnlocked();
        await session.apply(passwords);
      });
      return true;
    } on PasswordSyncError catch (e) {
      if (MuMuDeskCredential.currentLogin == login &&
          MuMuDeskCredential.currentAccount == account) {
        error.value = e.message;
      }
      return false;
    }
  }

  Future<void> save(String id, String password) => _change(id, password);

  Future<void> remove(String id) => _change(id, null);

  Future<void> _change(String id, String? password) async {
    final credential = MuMuDeskCredential.forDevice(id);
    if (credential == null) throw const PasswordSyncError('无法识别当前账号或设备');
    if (!enabled) {
      if (password == null
          ? !credential.delete()
          : !credential.save(password)) {
        throw const PasswordSyncError('本机密码更新失败，请检查 Windows 凭据管理器');
      }
      return;
    }
    await _run((session) async {
      final (vault, key, passwords) = await session.readUnlocked();
      session.ensureCurrent();
      final ids = session.deviceIds;
      if (!ids.contains(id)) {
        throw const PasswordSyncError('设备已移除，请刷新地址簿');
      }
      session.ensureBookContainsPasswords(ids, passwords);
      final remote = passwords[id];
      if (remote != password &&
          (remote != null || session.syncedIds.contains(id)) &&
          remote != credential.read()) {
        throw const PasswordSyncError('其他电脑已更新此密码，请先刷新再编辑');
      }
      if (remote != password) {
        if (password == null) {
          vault.entries.remove(id);
          passwords.remove(id);
        } else {
          await vault.setPassword(id, password, key);
          passwords[id] = password;
        }
        await session.write(vault.toRequest());
      }
      session.ensureCurrent();
      if (password == null && !credential.delete()) {
        throw const PasswordSyncError('云端密码已移除，本机删除失败，请重试');
      }
      await session.apply(passwords);
    });
  }

  Future<void> disable({String? clearRevision}) => _run((session) async {
        if (clearRevision != null) {
          await session.write({'revision': clearRevision, 'vault': null});
        }
        session.ensureCurrent();
        if (!MuMuDeskCredential.forVault(session.account).delete()) {
          throw const PasswordSyncError('本机解锁密钥移除失败，请重试');
        }
        await session.saveIndex('');
      });
}

class _SyncSession {
  SecretKey? key;
  final String account = MuMuDeskCredential.currentAccount ??
      (throw const PasswordSyncError('请在 Windows 客户端登录后操作'));
  final String _token = bind.mainGetLocalOption(key: 'access_token');

  void ensureCurrent() {
    if (MuMuDeskCredential.currentAccount != account ||
        bind.mainGetLocalOption(key: 'access_token') != _token) {
      throw const PasswordSyncError('登录状态已变化，请重新打开地址簿');
    }
  }

  Set<String> get deviceIds {
    final book = gFFI.abModel.current;
    if (book is! LegacyAb || !book.readyForCurrentLogin) {
      throw const PasswordSyncError('请先刷新地址簿再同步密码');
    }
    return book.peers
        .map((p) => p.id)
        .where(MuMuDeskCredential.supportsId)
        .toSet();
  }

  Set<String> get syncedIds {
    final previous =
        bind.mainGetLocalOption(key: MuMuPasswordSync._indexKey(account));
    return previous.isEmpty
        ? <String>{}
        : Set<String>.from(jsonDecode(previous));
  }

  Future<Map<String, dynamic>> _post(
      String path, Map<String, dynamic> body) async {
    final server = Uri.parse(await bind.mainGetApiServer());
    if (server.scheme != 'https' &&
        !(server.scheme == 'http' && server.host == '127.0.0.1')) {
      throw const PasswordSyncError('密码同步需要 HTTPS 连接');
    }
    ensureCurrent();
    final response = await http.post(server.resolve(path),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $_token'
        },
        body: jsonEncode(body));
    ensureCurrent();
    final error = muMuSessionError(response.statusCode, response.bodyBytes);
    if (error != null) {
      await gFFI.userModel.reset(resetOther: true);
      throw PasswordSyncError(error);
    }
    switch (response.statusCode) {
      case 200:
        return jsonDecode(decode_http_response(response))
            as Map<String, dynamic>;
      case 404:
        throw const PasswordSyncError('服务器尚未提供加密同步，本机密码可继续使用');
      case 409:
      case 412:
        throw const PasswordSyncError('其他电脑已更改地址簿或密码，请刷新后重试');
      default:
        throw const PasswordSyncError('服务器暂时无法同步密码，请稍后重试');
    }
  }

  Future<MuMuVault?> get() async {
    final data = await _post('/api/ab/vault/get', {});
    if (data.containsKey('vault') &&
        data['vault'] == null &&
        data['revision'] == null) {
      return null;
    }
    return MuMuVault.fromResponse(account, data);
  }

  Future<void> write(Map<String, dynamic> request) async {
    final response = await _post('/api/ab/vault', request);
    final revision = response['revision'];
    if (response['ok'] != true ||
        !response.containsKey('revision') ||
        (request['vault'] == null
            ? revision != null
            : revision is! String ||
                revision.isEmpty ||
                revision == request['revision'])) {
      throw const PasswordSyncError('服务器未确认密码同步，请刷新后重试');
    }
  }

  Future<(MuMuVault, SecretKey, Map<String, String>)> readUnlocked() async {
    final vault = await get();
    final saved = MuMuDeskCredential.forVault(account).read();
    if (vault == null || saved == null) {
      throw const PasswordSyncError('请重新开启或解锁密码同步');
    }
    final pair = jsonDecode(saved);
    if (pair is! List || pair.length != 2 || pair.first != vault.salt) {
      throw const PasswordSyncError('云端密码已重置，请重新解锁');
    }
    if (pair.last is! String) throw const PasswordSyncError('请重新解锁密码同步');
    final bytes = base64Decode(pair.last);
    if (bytes.length != 32) throw const PasswordSyncError('请重新解锁密码同步');
    final savedKey = SecretKeyData(bytes, overwriteWhenDestroyed: true);
    key = savedKey;
    return (vault, savedKey, await vault.decrypt(savedKey));
  }

  Future<void> apply(Map<String, String> passwords) async {
    ensureCurrent();
    ensureBookContainsPasswords(deviceIds, passwords);
    final synced = syncedIds;
    for (final entry in passwords.entries) {
      final credential = MuMuDeskCredential.forDevice(entry.key);
      if (credential == null ||
          (credential.read() != entry.value && !credential.save(entry.value))) {
        throw const PasswordSyncError('保存到本机失败，请刷新后重试');
      }
    }
    for (final id in synced.difference(passwords.keys.toSet())) {
      if (MuMuDeskCredential.forDevice(id)?.delete() != true) {
        throw const PasswordSyncError('未能清理已删除设备的本机密码，请刷新后重试');
      }
    }
    await saveIndex(jsonEncode(passwords.keys.toList()..sort()));
  }

  Future<void> saveIndex(String value) async {
    ensureCurrent();
    final key = MuMuPasswordSync._indexKey(account);
    await bind.mainSetLocalOption(key: key, value: value);
    ensureCurrent();
    if (bind.mainGetLocalOption(key: key) != value) {
      throw const PasswordSyncError('本机未保存同步状态，请刷新后重试');
    }
  }

  void ensureBookContainsPasswords(
      Set<String> ids, Map<String, String> passwords) {
    if (!ids.containsAll(passwords.keys)) {
      throw const PasswordSyncError('云端地址簿已变化，请先刷新设备列表');
    }
  }
}
