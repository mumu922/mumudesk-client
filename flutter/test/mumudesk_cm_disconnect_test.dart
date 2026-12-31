import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/chat_model.dart';
import 'package:flutter_hbb/models/model.dart' show FFI;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _ChatModel extends Fake implements ChatModel {
  @override
  void updateConnIdOfKey(MessageKey key) {}
}

class _Parent extends Fake implements FFI {
  @override
  final ChatModel chatModel = _ChatModel();
}

class _Binding extends Fake implements RustdeskImpl {
  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';

  @override
  String getLocalFlutterOption({required String k, dynamic hint}) => '';

  @override
  bool isDisableAb({dynamic hint}) => false;

  @override
  bool isDisableAccount({dynamic hint}) => false;

  @override
  bool isDisableGroupPanel({dynamic hint}) => false;

  @override
  bool isIncomingOnly({dynamic hint}) => false;

  @override
  bool isOutgoingOnly({dynamic hint}) => false;

  @override
  Future<bool> optionSynced({dynamic hint}) async => true;

  @override
  Future<String> mainGetConnectStatus({dynamic hint}) async =>
      '{"status_num":0}';
}

class _ClientsBinding extends _Binding {
  _ClientsBinding(this.clientsJson);

  final String clientsJson;

  @override
  String mainGetAppNameSync({dynamic hint}) => 'MuMuDesk';

  @override
  Future<String> cmGetClientsState({dynamic hint}) async => clientsJson;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    isTest = true;
    platformFFI.setBindingForTesting(_ClientsBinding('[]'));
    await initGlobalFFI();
  });

  test('a missed disconnect stops only the affected CM card, retaining chat',
      () {
    final model = ServerModel(WeakReference(_Parent()));
    final client =
        Client(1, true, false, false, 'Desktop', '101', true, true, false)
          ..unreadChatMessageCount.value = 2;
    final other =
        Client(2, true, false, false, 'Desktop', '102', true, true, false);
    model.clients.addAll([client, other]);
    var refreshes = 0;
    model.addListener(() => refreshes++);
    final before = jsonEncode([client, other]);
    final after = jsonEncode([
      other,
      {...client.toJson(), 'disconnected': true}
    ]);
    expect(model.syncCmDisconnects(after), isTrue);
    expect(client.disconnected, isTrue);
    expect(other.disconnected, isFalse);
    expect(client.unreadChatMessageCount.value, 2);
    model.syncCmDisconnects(before);
    expect(client.disconnected, isTrue);
    expect(refreshes, 1);
    expect(
        model.syncCmDisconnects('[{"id":2,"disconnected":false},'
            '{"id":3,"disconnected":false}]'),
        isFalse);
  });

  test('connection polling keeps a user-expanded MuMuDesk manager open',
      () async {
    if (!Platform.isWindows) return;
    final previousIsTest = isTest;
    final previousDesktopType = desktopType;
    desktopType = null;
    try {
      final client =
          Client(1, true, false, false, 'Desktop', '101', true, true, false);
      platformFFI
          .setBindingForTesting(_ClientsBinding(jsonEncode([client.toJson()])));
      final model = ServerModel(WeakReference(_Parent()));

      await model.setCmCompact(false);
      model.hideCm = true;
      isTest = false;
      await model.updateClientState();
      isTest = true;

      expect(model.cmCompact, isFalse);
    } finally {
      isTest = previousIsTest;
      desktopType = previousDesktopType;
    }
  });
}
