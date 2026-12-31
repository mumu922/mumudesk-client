import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

/// V1 fixes the KDF parameters locally. A response cannot request more work
/// or downgrade them. Only the derived key goes into Windows Credential Manager.
Future<List<int>> _deriveVaultKey((String, String) input) async {
  final algorithm = Argon2id(
    parallelism: 1,
    memory: 19456,
    iterations: 2,
    hashLength: 32,
  );
  final key = await algorithm.deriveKeyFromPassword(
    password: input.$1,
    nonce: base64Decode(input.$2),
  );
  try {
    return Uint8List.fromList(await key.extractBytes());
  } finally {
    key.destroy();
  }
}

class MuMuVault {
  final String account;
  final String salt;
  final String check;
  final Map<String, String> entries;
  final String? revision;

  const MuMuVault._(
      this.account, this.salt, this.check, this.entries, this.revision);

  factory MuMuVault.fromResponse(String account, Map<String, dynamic> data) {
    final vault = data['vault'];
    final revision = data['revision'];
    if (vault is! Map ||
        vault['version'] != 1 ||
        revision is! String ||
        revision.isEmpty ||
        vault['salt'] is! String ||
        base64Decode(vault['salt']).length != 16 ||
        vault['check'] is! String ||
        base64Decode(vault['check']).length != 48 ||
        vault['entries'] is! Map) {
      throw const FormatException('加密同步数据格式错误');
    }
    final entries = <String, String>{};
    for (final entry in (vault['entries'] as Map).entries) {
      final id = entry.key;
      final ciphertext = entry.value;
      if (id is! String ||
          !RegExp(r'^[a-zA-Z0-9_-]{6,16}$').hasMatch(id) ||
          ciphertext is! String ||
          ciphertext.length > 5176) {
        throw const FormatException('设备密文格式错误');
      }
      final length = base64Decode(ciphertext).length;
      if (length <= 40 || length > 3880) {
        throw const FormatException('设备密文长度无效');
      }
      entries[id] = ciphertext;
    }
    return MuMuVault._(
        account, vault['salt'], vault['check'], entries, revision);
  }

  static Future<(MuMuVault, SecretKey)> create(
      String account, String passphrase) async {
    final random = Random.secure();
    final salt = base64Encode(List.generate(16, (_) => random.nextInt(256)));
    final key = await _derive(passphrase, salt);
    try {
      final check = await _seal(account, '', 'mumudesk', key);
      return (MuMuVault._(account, salt, check, {}, null), key);
    } catch (_) {
      key.destroy();
      rethrow;
    }
  }

  static Future<SecretKey> _derive(String passphrase, String salt) async =>
      SecretKeyData(await compute(_deriveVaultKey, (passphrase, salt)),
          overwriteWhenDestroyed: true);

  Future<SecretKey> unlock(String passphrase) => _derive(passphrase, salt);

  static final _cipher = Xchacha20.poly1305Aead();

  static List<int> _aad(String account, String id) =>
      utf8.encode(jsonEncode(['MuMuDesk/vault/v1', account, id]));

  static Future<String> _seal(
      String account, String id, String value, SecretKey key) async {
    final box = await _cipher.encrypt(utf8.encode(value),
        secretKey: key, aad: _aad(account, id));
    return base64Encode(box.concatenation());
  }

  Future<String> _open(String id, String value, SecretKey key) async {
    final box = SecretBox.fromConcatenation(base64Decode(value),
        nonceLength: _cipher.nonceLength,
        macLength: _cipher.macAlgorithm.macLength);
    final bytes =
        await _cipher.decrypt(box, secretKey: key, aad: _aad(account, id));
    return utf8.decode(bytes);
  }

  Future<Map<String, String>> decrypt(SecretKey key) async {
    if (await _open('', check, key) != 'mumudesk') {
      throw const FormatException('同步口令无效');
    }
    final result = <String, String>{};
    for (final entry in entries.entries) {
      final password = await _open(entry.key, entry.value, key);
      if (password.isEmpty || password.length > 1280 || entry.key.isEmpty) {
        throw const FormatException('设备密文格式错误');
      }
      result[entry.key] = password;
    }
    return result;
  }

  Future<void> setPassword(String id, String password, SecretKey key) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]{6,16}$').hasMatch(id) ||
        password.isEmpty ||
        password.length > 1280) {
      throw const FormatException('设备密码长度无效');
    }
    entries[id] = await _seal(account, id, password, key);
  }

  Map<String, dynamic> toRequest() => {
        'revision': revision,
        'vault': {
          'version': 1,
          'salt': salt,
          'check': check,
          'entries': entries
        },
      };
}
