import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_hbb/models/windows_pen.dart';
import 'package:flutter_hbb/utils/game_keys.dart';
import 'package:flutter_hbb/utils/mumudesk_services.dart';
import 'package:flutter_hbb/utils/mumudesk_vault.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A second PC opens an independently encrypted v1 address book',
      () async {
    // Fixed libsodium fixture: Argon2id13 t=2 m=19456 KiB p=1,
    // crypto_aead_xchacha20poly1305_ietf with JSON account/peer AAD.
    const account = 'email/tester@example.invalid';
    final data = {
      'revision': 'rev1',
      'vault': {
        'version': 1,
        'salt': 'AAECAwQFBgcICQoLDA0ODw==',
        'check':
            'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXm/9aT11i+dQ4gbLdX5xuHz84vLHIoecH',
        'entries': {
          'desk01':
              'AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYF2OGzg4//OiJy38kQyfnf1UHNhHfxXYwqmTNOg=='
        },
      },
    };
    final vault = MuMuVault.fromResponse(account, data);
    final key = await vault.unlock('vault testing only 🔑');
    addTearDown(key.destroy);
    expect(await vault.decrypt(key), {'desk01': '离线样本'});
    await expectLater(MuMuVault.fromResponse('name/other', data).decrypt(key),
        throwsA(isA<SecretBoxAuthenticationError>()));
    vault.entries['desk02'] = vault.entries.remove('desk01')!;
    await expectLater(
        vault.decrypt(key), throwsA(isA<SecretBoxAuthenticationError>()));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('Passwords use fresh nonces and corrupted entries fail authentication',
      () async {
    const password = 'only-for-offline-testing';
    final (vault, key) =
        await MuMuVault.create('name/local', 'offline phrase for testing');
    addTearDown(key.destroy);
    await vault.setPassword('desk01', password, key);
    final first = vault.entries['desk01']!;
    await vault.setPassword('desk01', password, key);
    expect(vault.entries['desk01'], isNot(first));
    final upload = jsonEncode(vault.toRequest());
    expect(upload, isNot(contains(password)));
    expect(upload, isNot(contains('offline phrase')));
    final copy = MuMuVault.fromResponse(
        'name/local', {...vault.toRequest(), 'revision': 'rev2'});
    expect(await copy.decrypt(key), {'desk01': password});
    final bytes = base64Decode(first);
    bytes[25] ^= 1;
    copy.entries['desk01'] = base64Encode(bytes);
    await expectLater(
        copy.decrypt(key), throwsA(isA<SecretBoxAuthenticationError>()));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('Only valid loopback ports and one SSH username are accepted', () {
    expect(parseServicePort('1'), 1);
    expect(parseServicePort('65535'), 65535);
    for (final value in ['0', '65536', '-1', 'abc', '22 ', '22:80']) {
      expect(parseServicePort(value), isNull);
    }
    final args = sshArguments('desk01', 24123, 22, 'tester');
    expect(args.last, '127.0.0.1');
    expect(args, containsAll(['StrictHostKeyChecking=ask', '24123', 'tester']));
    expect(args[1], sshArguments('desk01', 23188, 22, 'tester')[1]);
    expect(args[1], isNot(sshArguments('desk02', 24123, 22, 'tester')[1]));
    expect(() => sshArguments('desk01', 24123, 22, 'two names'),
        throwsFormatException);
  });

  test('USB/IP lists shared devices and scopes detach to this session', () {
    final local = UsbDevice.local(jsonEncode({
      'Devices': [
        {'BusId': '2-3', 'Description': 'Controller', 'PersistedGuid': 'guid'},
        {'BusId': null, 'Description': 'Offline'},
      ],
    }));
    expect(local.single.shared, isTrue);
    expect(local.single.attached, isFalse);
    final devices =
        UsbDevice.exported(' 2-3: Controller\r\n 1-2.1: Camera\r\n');
    expect(devices.map((e) => e.busId), ['2-3', '1-2.1']);
    expect(UsbDevice.imported('''
Port 01: <Port in Use>
       -> usbip://127.0.0.1:3240/2-3
Port 02: <Port in Use>
       -> usbip://127.0.0.1:41999/1-2.1
Port 03: <Port in Use>
       -> usbip://other:41999/4-4
''', 41999), {'1-2.1': 2});
    expect(UsbDevice.valid('1-2 3'), isFalse);
  });

  test('USB/IP device replacement and ambiguous port reports fail closed', () {
    UsbDevice read(String identity) => UsbDevice.local(jsonEncode({
          'Devices': [
            {'BusId': '2-3', 'Description': 'Pad', 'InstanceId': identity}
          ]
        })).single;
    expect(read('A').sameLocalDevice(read('B')), isFalse);
    expect(read('A').sameLocalDevice(read('A')), isTrue);
    expect(read('').sameLocalDevice(read('')), isFalse);
    expect(() => UsbDevice.imported('Port 02: device in use', 43210),
        throwsFormatException);
    expect(() => UsbDevice.imported('unrecognized', 43210),
        throwsFormatException);
    expect(UsbDevice.imported('', 43210), isEmpty);
    expect(() => UsbDevice.exported('2-3: Pad\n2-3: Disk'), throwsFormatException);
    expect(UsbDevice.imported('''
Imported USB devices
====================
Port 02: device in use at High Speed
         Game Controller
           -> usbip://127.0.0.1:43210/2-3
           -> remote bus/dev: 002/003
''', 43210), {'2-3': 2});
  });

  test('A held key is released only after both input sources let go', () {
    final events = <(String, bool)>[];
    final keys = GameKeys((key, down) => events.add((key, down)));
    final layout = GameLayout();
    layout.keys[GameButton.b] = 'SPACE';
    final saved = GameLayout.decode(layout.encode());
    keys.update(saved, 1, {GameButton.a});
    keys.update(saved, 2, {GameButton.b});
    keys.update(saved, 1, {});
    expect(events, [('VK_SPACE', true)]);
    keys.release();
    keys.release();
    expect(events, [('VK_SPACE', true), ('VK_SPACE', false)]);
  });

  test('XInput mapping uses a dead zone while passthrough keeps both axes', () {
    const PadSample sample = (
      buttons: 0x1000,
      leftX: 9,
      leftY: 32767,
      rightX: -32768,
      rightY: -17,
      leftTrigger: 19,
      rightTrigger: 254,
    );
    expect(activePadButtons(sample, .25),
        {GameButton.a, GameButton.up, GameButton.lookLeft, GameButton.rt});
    expect(padReport(sample), [true, 4096, 19, 254, 9, 32767, -32768, -17]);
    expect(padReport(null).first, false);
    expect(padReport(neutralPad).first, true);
  });

  test(
      'Ink reports stay ordered, leave the remote surface and cancel on revoke',
      () async {
    final reports = <List<Object>>[];
    final pending = Completer<void>();
    var allowed = true;
    final pen = WindowsPen(
      allowed: () => allowed,
      remotePoint: (p) => Point(p.dx.toInt() - 1920, p.dy.toInt()),
      send: (event, activation) async {
        reports.add(event);
        await pending.future;
      },
    )..hitTest = (point) => point.dy >= 20 ? point / 2 : null;
    void sample(int phase, int y) =>
        pen.sample([phase, 640, y, 900, -20, 17, 1, 0]);
    sample(1, 5);
    sample(2, 40);
    expect(reports, isEmpty);
    sample(1, 40);
    sample(2, 42);
    sample(2, 46);
    sample(3, 48);
    sample(1, 60);
    sample(2, 10);
    sample(1, 64);
    allowed = false;
    sample(2, 68);
    pending.complete();
    await Future<void>.delayed(Duration.zero);
    expect(reports.first, [1, -1600, 20, 900, -20, 17, true, false]);
    expect(reports[1][2], 23);
    expect(reports.map((e) => e[0]), [1, 2, 3, 1, 4, 1, 4]);
  });
}
