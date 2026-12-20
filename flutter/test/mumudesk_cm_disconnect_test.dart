import 'dart:convert';

import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/model.dart' show FFI;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Parent extends Fake implements FFI {}

class _Binding extends Fake implements RustdeskImpl {
  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    isTest = true;
    platformFFI.setBindingForTesting(_Binding());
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
}
