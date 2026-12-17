import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/models/ab_model.dart';
import 'package:flutter_hbb/models/mumudesk_password_sync.dart';
import 'package:flutter_hbb/utils/mumudesk_credentials.dart';

import 'mumudesk_theme.dart';

class MuMuVaultDialog extends StatefulWidget {
  const MuMuVaultDialog({super.key});

  @override
  State<MuMuVaultDialog> createState() => _MuMuVaultDialogState();
}

class _MuMuVaultDialogState extends State<MuMuVaultDialog> {
  final _sync = gFFI.abModel.passwordSync;
  final _account = MuMuDeskCredential.currentAccount;
  final _login = MuMuDeskCredential.currentLogin;
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  String? _revision;
  String? _error;
  bool _ready = false;
  bool _busy = false;
  bool _reset = false;
  bool _unlock = false;
  bool _confirmed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  void _checkAccount() {
    if (_account == null ||
        _login == null ||
        _login != MuMuDeskCredential.currentLogin ||
        _account != MuMuDeskCredential.currentAccount) {
      throw const PasswordSyncError('登录状态已改变，请关闭后重新打开');
    }
  }

  Future<void> _run(Future<void> Function() action, [String? success]) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _checkAccount();
      await action();
      _checkAccount();
      if (mounted && success != null) Navigator.of(context).pop(success);
    } on PasswordSyncError catch (e) {
      _error = e.message;
    } catch (_) {
      _error = '密码同步暂时不可用，请稍后重试';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() => _run(() async {
        _ready = false;
        _revision = await _sync.cloudRevision();
        _ready = true;
      });

  Future<void> _enable() => _run(() async {
        if (_revision == null && _password.text != _confirmation.text) {
          throw const PasswordSyncError('两次输入的同步口令不一致');
        }
        await _sync.enable(_password.text, create: _revision == null);
      }, '已在本机开启加密同步');

  Future<void> _refresh() => _run(() async {
        final book = gFFI.abModel;
        if (book.pulling || gFFI.userModel.networkError.value.isNotEmpty) {
          throw const PasswordSyncError('当前无法刷新地址簿，请稍后重试');
        }
        final applied = await book.refreshMuMuPasswords();
        _checkAccount();
        final current = book.current;
        if (book.abPullError.value.isNotEmpty ||
            current is! LegacyAb ||
            !current.readyForCurrentLogin) {
          throw const PasswordSyncError('地址簿刷新未完成，请稍后重试');
        }
        final error = _sync.error.value;
        if (error != null) throw PasswordSyncError(error);
        if (!applied || !_sync.enabled) {
          throw const PasswordSyncError('未能确认密码已同步，请重新打开同步设置后重试');
        }
      }, '已刷新设备和密码');

  Widget _field(TextEditingController controller, String label) => Padding(
        padding: const EdgeInsets.only(top: 14),
        child: TextField(
          controller: controller,
          enabled: !_busy,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: label,
            prefixIcon: const Icon(Icons.key_rounded, size: 18),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final enabled = _sync.enabled;
    final form = _ready && (!enabled || _unlock || _revision == null);
    final canSync = enabled && !_unlock && _revision != null;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        backgroundColor: MuMuPalette.surface,
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        title: Text(_reset ? '清除云端密码' : '连接密码加密同步',
            style: muMuText(fontSize: 18, fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 396,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_busy) const LinearProgressIndicator(),
              if (_reset) ...[
                const Text(
                    '此操作将删除该账号在云端的全部连接密码，并关闭本机同步。其他电脑需要重新开启。本机已保存的密码和地址簿设备会保留。'),
                CheckboxListTile(
                  value: _confirmed,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('我了解云端密码无法恢复'),
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _confirmed = v == true),
                ),
              ] else ...[
                if (!_ready && _busy) const Text('正在读取同步状态…'),
                if (form) ...[
                  Text(_revision == null
                      ? '设置 12–128 位独立同步口令。开启后，本机地址簿的连接密码会加密上传。换机时需要这条口令。'
                      : '输入同步口令下载密码。同一设备使用云端版本。本机独有的密码不会自动上传，需编辑设备确认保存。'),
                  _field(_password, '同步口令'),
                  if (_revision == null) _field(_confirmation, '确认同步口令'),
                  const SizedBox(height: 12),
                  Text('本机凭据管理器会保存解锁密钥。服务器只保存密码密文。口令遗失且没有可解锁的旧电脑时，需要重新录入连接密码。',
                      style: muMuText(
                          fontSize: 12.5,
                          color: MuMuPalette.inkMuted,
                          height: 1.5)),
                ] else if (canSync)
                  const Text(
                      '已在本机开启。登录和刷新地址簿时会下载密码，添加或编辑时会加密上传。关闭本机同步会删除解锁密钥，保留本机密码和云端密文。'),
                if (enabled && !_busy)
                  Wrap(children: [
                    if (canSync)
                      TextButton(
                          onPressed: () => setState(() => _unlock = true),
                          child: const Text('重新解锁')),
                    TextButton(
                      onPressed: () =>
                          _run(() => _sync.disable(), '本机已关闭同步，连接密码已保留'),
                      child: const Text('关闭本机同步'),
                    ),
                  ]),
                if (_ready && _revision != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _error = null;
                                _confirmed = false;
                                _reset = true;
                              }),
                      child: const Text('清除云端密码…',
                          style: TextStyle(color: Color(0xFF9E4530))),
                    ),
                  ),
              ],
              if (_error != null)
                Semantics(
                    liveRegion: true,
                    child: Text(_error!,
                        style: const TextStyle(color: Color(0xFF9E4530)))),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy
                ? null
                : () {
                    if (_reset) {
                      setState(() => _reset = false);
                    } else {
                      Navigator.of(context).pop();
                    }
                  },
            child: Text(_reset ? '返回' : '取消'),
          ),
          if (_reset)
            FilledButton(
              style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF9E4530)),
              onPressed: !_confirmed || _busy || _revision == null
                  ? null
                  : () => _run(() => _sync.disable(clearRevision: _revision),
                      '已清除云端密文，连接密码仅保留在本机'),
              child: const Text('确认清除'),
            )
          else if (!_ready)
            FilledButton(
                onPressed: _busy ? null : _load, child: const Text('重试'))
          else if (canSync)
            FilledButton(
                onPressed: _busy ? null : _refresh, child: const Text('立即同步'))
          else
            FilledButton(
              onPressed: _busy ? null : _enable,
              child: Text(_revision == null ? '开启加密同步' : '解锁并同步'),
            ),
        ],
      ),
    );
  }
}
