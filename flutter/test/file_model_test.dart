import 'dart:async';
import 'dart:convert';

import 'package:flutter_hbb/common.dart'
    show gFFI, initGlobalFFI, isTest, isWindows;
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/file_model.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart' hide isWindows;
import 'package:uuid/uuid.dart';

final _sessionId = UuidValue('00000000-0000-0000-0000-000000000000');

class _FakeFFI implements FFI {
  @override
  String id = 'test-peer';
  @override
  UuidValue get sessionId => _sessionId;
  @override
  late final FfiModel ffiModel = FfiModel(WeakReference(this));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

FileController _createController(FileFetcher fileFetcher) {
  final ffi = _FakeFFI();
  return FileController(
    isLocal: false,
    getSessionID: () => _sessionId,
    rootState: WeakReference(ffi),
    jobController: JobController(() => _sessionId, () => null),
    fileFetcher: fileFetcher,
    getOtherSideDirectoryData: () =>
        DirectoryData(FileDirectory(), DirectoryOptions()),
  );
}

FileDirectory _directory(String path) => FileDirectory()..path = path;

String _directoryJson(String path) => jsonEncode({
      'id': 0,
      'path': path,
      'entries': <Object>[],
    });

class _SentRead {
  final String path;
  final bool includeHidden;

  const _SentRead(this.path, this.includeHidden);
}

class _FileBinding extends Fake implements RustdeskImpl {
  @override
  String mainGetLocalOption({required String key, dynamic hint}) =>
      key == 'lang' ? 'zh-cn' : '';
  @override
  String getLocalFlutterOption({required String k, dynamic hint}) => '';
  @override
  bool isDisableAb({dynamic hint}) => false;
  @override
  bool isDisableAccount({dynamic hint}) => false;
  @override
  bool isDisableGroupPanel({dynamic hint}) => false;
  @override
  Future<void> sessionCancelJob(
      {required UuidValue sessionId, required int actId, dynamic hint}) async {}

  @override
  String mainGetAppNameSync({dynamic hint}) => 'MuMuDesk';

  final resumed = <int>[];
  @override
  Future<void> sessionAddJob({
    required UuidValue sessionId,
    required int actId,
    required String path,
    required String to,
    required int fileNum,
    required bool includeHidden,
    required bool isRemote,
    dynamic hint,
  }) async {}

  @override
  Future<void> sessionResumeJob({
    required UuidValue sessionId,
    required int actId,
    required bool isRemote,
    dynamic hint,
  }) async =>
      resumed.add(actId);

  int _jobId = 0;
  final emptyDirsDispatch = Completer<void>();

  @override
  Future<void> sessionReadRemoteEmptyDirsRecursiveSync(
          {required UuidValue sessionId,
          required String path,
          required bool includeHidden,
          dynamic hint}) =>
      emptyDirsDispatch.future;

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  String mainGetCommonSync({required String key, dynamic hint}) =>
      '${++_jobId}';
}

class _DeletingController extends FileController {
  final confirmations = <String>[];

  _DeletingController()
      : super(
          isLocal: false,
          getSessionID: () => _sessionId,
          rootState: WeakReference(_FakeFFI()),
          jobController: JobController(() => _sessionId, () => null),
          fileFetcher: FileFetcher(() => _sessionId),
          getOtherSideDirectoryData: () =>
              DirectoryData(FileDirectory(), DirectoryOptions()),
        );

  @override
  Future<bool?> showRemoveDialog(
      String title, String content, bool showCheckbox) async {
    confirmations.add(content);
    return true;
  }

  @override
  void sendRemoveFile(String path, int fileNum, int actId) {
    scheduleMicrotask(() {
      selectedItems.reconcile(
          selectedItems.items.where((entry) => entry.path != path).toList());
      unawaited(
          jobController.jobDone({'id': '$actId', 'file_num': '$fileNum'}));
    });
  }

  @override
  Future<bool> refresh() async => true;
}

void main() {
  test('transfer terminal events keep the recorded outcome in both directions',
      () async {
    platformFFI.setBindingForTesting(_FileBinding());
    for (final download in [false, true]) {
      for (final result in ['ok', 'skipped', 'cancel', 'disk full']) {
        final model = JobController(() => _sessionId, () => null);
        final job = JobProgress()
          ..type = JobType.transfer
          ..id = 5
          ..state = JobState.inProgress
          ..isRemoteToLocal = download
          ..fileCount = 3
          ..totalSize = 100;
        model.jobTable.add(job);
        model.registerTransferConflictBatch([5]);
        const event = {'id': '5', 'file_num': '0'};
        model.tryUpdateJobProgress(
            {...event, 'speed': '8', 'finished_size': '7'});
        if (result == 'ok') {
          await model.jobDone(event);
        } else if (result == 'cancel') {
          await model.cancelTransferConflictBatch(5);
        } else {
          model.jobError({...event, 'err': result});
        }
        final status = job.getStatus();
        expect(job.finishedSize, 7);
        expect(status, contains('7.00 B / 100.00 B'));
        if (result == 'disk full') expect(status, contains(result));
        if (result != 'ok') expect(status, isNot(contains('3/3')));
        model.tryUpdateJobProgress(
            {...event, 'speed': '90', 'finished_size': '100'});
        model.updateFolderFiles(
            {'info': '{"id":5,"num_entries":7,"total_size":400}'});
        model.jobError({...event, 'err': 'late error'});
        await model.jobDone(event);
        model.updateJobStatus(5, state: JobState.inProgress);
        expect(job.getStatus(), status);
        expect(job.finishedSize, 7);
        expect(job.speed, 0);
        expect(job.err, result == 'ok' ? '' : result);
        expect(
            job.state, result == 'disk full' ? JobState.error : JobState.done);
      }
    }
  });

  test('only interrupted active transfers recover from Windows socket errors',
      () async {
    platformFFI.setBindingForTesting(_FileBinding());
    final model = JobController(() => _sessionId, () => null);
    const reset = 'Connection reset by peer (os error 10054)';
    const refused = 'Failed to connect to 127.0.0.1:21118: Connection refused '
        '(os error 10061): Please try later';
    expect(model.interruptedTransfer('relay-hint', reset), isFalse);
    for (final download in [false, true]) {
      final id = model.addTransferJob(Entry()..size = 7, download);
      final job = model.jobTable[model.getJob(id)];
      expect(model.interruptedTransfer('relay-hint', reset), isTrue);
      expect(model.interruptedTransfer('error', refused), isTrue);
      expect(model.interruptedTransfer('error', 'No permission of file transfer'),
          isFalse);
      expect(model.interruptedTransfer('relay-hint', 'deadline'), isFalse);
      job.state = JobState.paused;
      expect(model.interruptedTransfer('error', refused), isFalse);
      job.state = JobState.inProgress;
      await model.cancelJob(job.id);
      expect(model.interruptedTransfer('relay-hint', reset), isFalse);
    }
  }, skip: !isWindows);

  test('reconnect resumes only a matching active transfer', () async {
    final binding = _FileBinding();
    platformFFI.setBindingForTesting(binding);
    final model = JobController(() => _sessionId, () => null);
    for (final download in [false, true]) {
      final job = JobProgress()
        ..type = JobType.transfer
        ..id = download ? 11 : 12
        ..jobName = download ? 'remote' : 'local'
        ..isRemoteToLocal = download
        ..state = JobState.paused;
      model.jobTable.add(job);
      final event = {
        'value': '{"id":${job.id},"remote":"remote","to":"local","file_num":0,'
            '"show_hidden":false,"is_remote":$download,"auto_start":true}'
      };
      await model.loadLastJob(event);
      expect(job.state, JobState.paused);
      job.state = JobState.inProgress;
      await model.loadLastJob(event);
      final pending = model.loadLastJob(event);
      await model.cancelJob(job.id);
      await pending;
      await model.loadLastJob(event);
      expect(job.err, 'cancel');
    }
    expect(binding.resumed, [12, 11]);
  }, skip: !isWindows);

  test('a final disconnect ends active jobs without rewriting past results',
      () async {
    platformFFI.setBindingForTesting(_FileBinding());
    final model = JobController(() => _sessionId, () => null);
    final upload = model.addTransferJob(Entry()..size = 7, false);
    final download = model.addTransferJob(Entry()..size = 8, true);
    model.registerTransferConflictBatch([upload, download]);
    model.jobTable.first.finishedSize = 7;
    model.endTransfers('Connection closed');
    expect(model.jobTable.first.getStatus(), contains('未收到对端保存确认'));
    expect(model.jobTable.last.state, JobState.error);
    expect(model.hasTransferConflictJob(download), isFalse);
    await model.jobDone({'id': '$download'});
    expect(model.jobTable.last.state, JobState.error);

    model.addTransferJob(Entry(), true);
    model.endTransfers('No permission of file transfer');
    expect(model.jobTable.first.finishedSize, 7);
    expect(model.jobTable.first.getStatus(), contains('未收到对端保存确认'));
    expect(model.jobTable.last.err, 'No permission of file transfer');
  });

  test('an empty file needs a result and is distinct from an explicit skip',
      () async {
    platformFFI.setBindingForTesting(_FileBinding());
    final model = JobController(() => _sessionId, () => null);
    final empty = JobProgress()
      ..type = JobType.transfer
      ..id = 4
      ..fileCount = 1
      ..state = JobState.inProgress;
    model.jobTable.add(empty);
    const event = {'id': '4', 'file_num': '0'};
    model.tryUpdateJobProgress({...event, 'speed': '0', 'finished_size': '0'});
    expect(empty.state, JobState.inProgress);
    await model.jobDone(event);
    expect(empty.getStatus(), contains('Finished'));
    expect(empty.getStatus(), contains('0.00 B'));
    expect(empty.getStatus(), isNot(contains('Skipped')));
    expect(fileTransferFailure('Failed to rename received file: error 32'),
        contains('error 32'));
    expect(
        fileTransferFailure(
            'Resume offset must be less than 4 GiB. Restart the transfer'),
        contains('4 GiB'));
  });

  testWidgets(
      'host logs wait for the result and isolate sessions and directions',
      (tester) async {
    final previous = isTest;
    addTearDown(() => isTest = previous);
    isTest = true;
    platformFFI.setBindingForTesting(_FileBinding());
    await initGlobalFFI();
    final model = gFFI.cmFileModel;
    void record(int connection,
        {bool send = false,
        int bytes = 8,
        bool done = false,
        bool cancel = false,
        String error = ''}) {
      model.onFileTransferLog({
        'transfer': jsonEncode([
          {
            'id': 1,
            'connId': connection,
            'dataSource': 'sample',
            'isRemote': send,
            'totalSize': 8,
            'finishedSize': bytes,
            'done': done,
            'cancel': cancel,
            'error': error,
          }
        ])
      });
    }

    record(1);
    record(2, cancel: true, bytes: 2);
    model.updateCurrentClientId(1);
    await tester.pump(Duration.zero);
    expect(model.currentJobTable.single.state, JobState.inProgress);
    record(1, error: 'Failed to rename received file: error 32');
    record(1, bytes: 3);
    record(1, done: true);
    expect(model.currentJobTable.single.display(), contains('error 32'));
    expect(model.currentJobTable.single.finishedSize, 8);
    record(1, send: true, error: 'skipped', bytes: 0);
    record(1, send: true, done: true);
    expect(model.currentJobTable, hasLength(2));
    expect(model.currentJobTable.last.display(), 'Skipped');
    expect(model.currentJobTable.last.finishedSize, 0);
    model.updateCurrentClientId(2);
    await tester.pump(Duration.zero);
    record(2, done: true);
    expect(model.currentJobTable.single.err, 'cancel');
    expect(model.currentJobTable.single.finishedSize, 2);
  });

  for (final scenario in ['completion', 'reconnect', 'dispatch reconnect']) {
    testWidgets('SAF retry after $scenario', (tester) async {
      const path = '/@rustdesk/tree/grant/root';
      final response = jsonEncode({
        'path': path,
        'empty_dirs': [jsonDecode(_directoryJson('$path/empty'))],
      });
      final binding = _FileBinding();
      platformFFI.setBindingForTesting(binding);
      final fetcher = FileFetcher(() => _sessionId);
      final first = expectLater(
          fetcher.readEmptyDirs(path, false, false),
          scenario == 'completion'
              ? completion(isNotEmpty)
              : throwsA(isA<StateError>()));
      try {
        if (scenario != 'dispatch reconnect')
          binding.emptyDirsDispatch.complete();
        await tester.pump(const Duration(seconds: 3));
        if (scenario != 'completion') {
          fetcher.beginRemoteSession();
        } else {
          fetcher.tryCompleteEmptyDirsTask(response, 'false');
        }
        if (scenario == 'dispatch reconnect')
          binding.emptyDirsDispatch.complete();
        await tester.pump();
        final retry = expectLater(
            fetcher.readEmptyDirs(path, false, false).then((directories) =>
                directories.map((directory) => directory.path)),
            completion(['$path/empty']));
        await tester.pump();
        await tester.pump(const Duration(seconds: 28));
        fetcher.tryCompleteEmptyDirsTask(response, 'false');
        await tester.pump(const Duration(seconds: 2));
        await retry;
      } finally {
        await tester.pump(const Duration(seconds: 30));
      }
      await first;
    });
  }

  test('deletion confirms all five files despite refreshed selection',
      () async {
    platformFFI.setBindingForTesting(_FileBinding());
    final controller = _DeletingController();
    final files = ['a.txt', 'b.txt', 'c.txt', 'd.txt', 'e.txt']
        .map((name) => Entry()
          ..name = name
          ..path = '/selected/$name')
        .toList();
    controller.selectedItems.selectAll(files);

    await controller.removeAction(controller.selectedItems);

    expect(controller.confirmations, files.map((file) => file.path));
    expect(controller.selectedItems.items, isEmpty);
  });

  test('the Windows drive list keeps its drives under every sort', () {
    for (final sort in SortBy.values) {
      final directory = FileDirectory()
        ..entries = ['C:', 'D:']
            .map((name) => Entry()
              ..name = name
              ..entryType = 3)
            .toList();
      directory.changeSortStyle(sort);
      expect(directory.entries.map((entry) => entry.name),
          unorderedEquals(['C:', 'D:']),
          reason: '$sort');
    }
  });

  test('a fast remote response is matched after registration', () async {
    late final FileFetcher fileFetcher;
    fileFetcher = FileFetcher(
      () => _sessionId,
      readRemoteDirectory: (_, path, __) {
        fileFetcher.tryCompleteTask(_directoryJson(path), 'false');
        return Future<void>.value();
      },
    );
    final directory = await fileFetcher.fetchDirectory('/fast', false, false);
    expect(directory.path, '/fast');
  });

  test('a resolved Home path completes the sole empty-path request', () async {
    final sent = <_SentRead>[];
    final fileFetcher = FileFetcher(
      () => _sessionId,
      readRemoteDirectory: (_, path, includeHidden) async {
        sent.add(_SentRead(path, includeHidden));
      },
    );
    final controller = _createController(fileFetcher);
    controller.directory.value = _directory('/initial');

    final home = controller.openDirectory('');
    await Future<void>.delayed(Duration.zero);
    final response = _directoryJson('/home/user');
    controller.initDirAndHome({'value': response});
    expect(controller.homePath, '/home/user');
    expect(controller.directory.value.path, '/initial');
    fileFetcher.tryCompleteTask(response, 'false');
    expect(await home, isTrue);
    expect(controller.directory.value.path, '/home/user');
    expect(sent.single.path, isEmpty);
  });

  test('an automatic response initializes Home without a pending request', () {
    final controller = _createController(FileFetcher(() => _sessionId));

    controller.initDirAndHome({'value': _directoryJson('/home/user')});

    expect(controller.homePath, '/home/user');
    expect(controller.directory.value.path, '/home/user');
  });

  test('a read error completes the sole pending request', () async {
    final fileFetcher = FileFetcher(
      () => _sessionId,
      readRemoteDirectory: (_, __, ___) async {},
    );
    final request = fileFetcher.fetchDirectory('/denied', false, false);
    await Future<void>.delayed(Duration.zero);
    final expectation = expectLater(request, throwsA('permission denied'));

    fileFetcher.tryCompleteRemoteTaskWithError('permission denied');

    await expectation;
    expect(fileFetcher.hasPendingRemoteRead('/denied'), isFalse);
  });

  test('same-path requests share the pending read', () async {
    final sent = <_SentRead>[];
    late final FileFetcher fileFetcher;
    fileFetcher = FileFetcher(
      () => _sessionId,
      readRemoteDirectory: (_, path, includeHidden) async {
        sent.add(_SentRead(path, includeHidden));
      },
    );
    final controller = _createController(fileFetcher);
    controller.directory.value = _directory('/initial');

    final first = controller.openDirectory('/same');
    final waiting = controller.openDirectory('/same');

    await Future<void>.delayed(Duration.zero);
    expect(sent.map((request) => request.path), ['/same']);
    fileFetcher.tryCompleteTask(_directoryJson('/same'), 'false');
    expect(await first, isTrue);
    await Future<void>.delayed(Duration.zero);

    expect(sent.map((request) => request.path), ['/same']);
    expect(await waiting, isTrue);
    expect(controller.directory.value.path, '/same');
  });

  test('same-path requests with different hidden options are serialized',
      () async {
    final sent = <_SentRead>[];
    final fileFetcher = FileFetcher(
      () => _sessionId,
      readRemoteDirectory: (_, path, includeHidden) async {
        sent.add(_SentRead(path, includeHidden));
      },
    );

    final first = fileFetcher.fetchDirectory('/same', false, false);
    final second = fileFetcher.fetchDirectory('/same', false, true);

    await Future<void>.delayed(Duration.zero);
    expect(sent.map((request) => request.includeHidden), [false]);

    fileFetcher.tryCompleteTask(_directoryJson('/same'), 'false');
    expect((await first).path, '/same');
    await Future<void>.delayed(Duration.zero);
    expect(sent.map((request) => request.includeHidden), [false, true]);

    fileFetcher.tryCompleteTask(_directoryJson('/same'), 'false');
    expect((await second).path, '/same');
  });

  test('session invalidation cancels active and waiting reads', () async {
    final sent = <_SentRead>[];
    final fileFetcher = FileFetcher(
      () => _sessionId,
      readRemoteDirectory: (_, path, includeHidden) async {
        sent.add(_SentRead(path, includeHidden));
      },
    );
    final first = fileFetcher.fetchDirectory('/same', false, false);
    final waiting = fileFetcher.fetchDirectory('/same', false, true);
    await Future<void>.delayed(Duration.zero);
    final firstError = expectLater(first, throwsA(isA<StateError>()));
    final waitingError = expectLater(waiting, throwsA(isA<StateError>()));

    fileFetcher.beginRemoteSession();

    await firstError;
    await Future<void>.delayed(Duration.zero);
    expect(sent.map((request) => request.includeHidden), [false]);
    await waitingError;
    expect(fileFetcher.hasPendingRemoteRead('/same'), isFalse);
    final replacement = fileFetcher.fetchDirectory('/same', false, true);
    await Future<void>.delayed(Duration.zero);
    expect(sent.map((request) => request.includeHidden), [false, true]);
    fileFetcher.tryCompleteTask(_directoryJson('/same'), 'false');
    expect((await replacement).path, '/same');
  });

  test('navigation ignores stale directory responses', () async {
    final fileFetcher = FileFetcher(
      () => _sessionId,
      readRemoteDirectory: (_, __, ___) async {},
    );
    final controller = _createController(fileFetcher);
    controller.directory.value = _directory('/initial');

    final stale = controller.openDirectory('/stale');
    final latest = controller.openDirectory('/latest');
    await Future<void>.delayed(Duration.zero);

    fileFetcher.tryCompleteTask(_directoryJson('/latest'), 'false');
    expect(await latest, isTrue);
    fileFetcher.tryCompleteTask(_directoryJson('/stale'), 'false');
    expect(await stale, isTrue);

    expect(controller.directory.value.path, '/latest');
  });
}
