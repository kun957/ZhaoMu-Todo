// 云同步引擎的端到端测试：用 MockClient 假装服务端，验证「拉下来 → 写本地」。
//
// 覆盖三类会在真机上炸的路径：
// 1. 本地有一条还没推上去的脏行（sync_queue 里有它），云端又给了同一条的
//    更新。写库走的是 `insertOnConflictUpdate`，SQLite 在 UPSERT 的 DO
//    UPDATE 分支里执行 AFTER UPDATE 触发器时，触发器内的 INSERT OR IGNORE
//    撞上主键会抛 1555。修复方式有两层：sync_service 在写之前先 `_dequeue`；
//    v8 触发器改成「不存在才插入」。这个测试从 sync() 入口走一遍，保证
//    任何一层回退都会被发现。
// 2. 本地软删 / 彻底删掉一条待办之后马上下拉同步：云端还留着删除前的旧
//    版本，按「同版本也跳过」的规则不能被它写回来 —— 那就是「删掉的待办
//    一下拉又回来了」这个线上问题。
// 3. 云端确实有更新版本时，仍然要能覆盖本地（别把 LWW 修没了）。

import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/sync_client.dart';
import 'package:todo/data/sync_crypto.dart';
import 'package:todo/data/sync_service.dart';
import 'package:todo/data/sync_store.dart';

Task _localTask(String id, String title) => Task(
      id: id,
      title: title,
      notes: '',
      noteMarkdown: null,
      dueAt: DateTime(2026, 11, 21),
      priority: 2,
      done: false,
      deleted: false,
      deletedAt: null,
      sortOrder: 6000,
      priorityRank: 15000,
      createdAt: DateTime(2026, 11, 19, 17, 38, 8),
      updatedAt: DateTime(2026, 11, 21, 18, 37, 32),
      completedAt: null,
      recurrence: '',
    );

Map<String, dynamic> _remotePayload(String id, String title) =>
    <String, dynamic>{
      'id': id,
      'title': title,
      'notes': '',
      'noteMarkdown': null,
      'dueAt': '2026-11-21T00:00:00.000',
      'priority': 2,
      'done': false,
      'deleted': false,
      'deletedAt': null,
      'sortOrder': 6000.0,
      'priorityRank': 15000.0,
      'createdAt': '2026-11-19T17:38:08.000',
      'updatedAt': '2026-12-01T00:00:00.000',
      'completedAt': null,
      'recurrence': '',
      'rev': '20261201000000000-00000-remote',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'sync_base_url': 'https://sync.test',
      'sync_token': 'token-1',
      'sync_device_id': 'device-1234',
      'sync_last_seq': 0,
    });
  });

  Future<(AppDatabase, SyncService)> buildService(MockClient client) async {
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final service = SyncService(
      db: db,
      store: SyncStore(prefs),
      clientFactory: (config) => SyncClient(
        baseUrl: config.baseUrl,
        token: config.token,
        client: client,
      ),
    );
    return (db, service);
  }

  MockClient serverWith(
    List<Map<String, dynamic>> changes, {
    int nextSeq = 7,
    List<String> accepted = const <String>[],
  }) {
    final mock = MockClient((request) async {
      if (request.url.path == '/sync/pull') {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'changes': changes,
            'nextSeq': nextSeq,
            'hasMore': false,
          }),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      }
      if (request.url.path == '/sync/push') {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'accepted': accepted,
            'conflicts': <dynamic>[],
            'lastSeq': nextSeq,
          }),
          200,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
        );
      }
      return http.Response('not found', 404);
    });
    return mock;
  }

  test('本地未推送的改动 + 云端同一条更新，不会撞 sync_queue 主键', () async {
    final client = serverWith(<Map<String, dynamic>>[
      <String, dynamic>{
        'seq': 5,
        'kind': 'task',
        'id': 'task-x',
        'rev': '20261201000000000-00000-remote',
        'deleted': false,
        'payload': _remotePayload('task-x', '云端标题'),
      },
    ]);

    final (db, service) = await buildService(client);
    addTearDown(db.close);
    addTearDown(service.dispose);

    // 本地新建的任务：触发器会把它塞进 sync_queue，模拟「还没推上去」。
    await db.into(db.tasks).insert(_localTask('task-x', '本地标题'));
    expect(await db.select(db.syncQueue).get(), hasLength(1));

    // 修复前这里会抛 SqliteException(1555)。
    final outcome = await service.sync();

    final row = await (db.select(db.tasks)
          ..where((t) => t.id.equals('task-x')))
        .getSingle();
    expect(row.title, '云端标题');
    expect(row.updatedAt, DateTime(2026, 12, 1));
    expect(await db.select(db.syncQueue).get(), isEmpty);
    expect(outcome.pulled, 1);
  });

  test('云端墓碑 + 本地脏行：软删成功且队列清空', () async {
    final client = serverWith(<Map<String, dynamic>>[
      <String, dynamic>{
        'seq': 6,
        'kind': 'task',
        'id': 'task-y',
        'rev': '20261201000000000-00000-remote',
        'deleted': true,
        'payload': <String, dynamic>{'id': 'task-y', 'deleted': true},
      },
    ]);

    final (db, service) = await buildService(client);
    addTearDown(db.close);
    addTearDown(service.dispose);

    await db.into(db.tasks).insert(_localTask('task-y', '本地'));
    expect(await db.select(db.syncQueue).get(), hasLength(1));

    await service.sync();

    final row = await (db.select(db.tasks)
          ..where((t) => t.id.equals('task-y')))
        .getSingle();
    expect(row.deleted, isTrue);
    expect(await db.select(db.syncQueue).get(), isEmpty);
  });

  /// 造一条「已经同步过」的任务：业务行在本地，版本戳也写好了，
  /// sync_queue 是空的 —— 就像上次同步刚刚成功推送过它。
  Future<void> seedSyncedTask(
    AppDatabase db, {
    required String id,
    required String rev,
    String title = '已同步的标题',
  }) async {
    await db.into(db.tasks).insert(_localTask(id, title));
    await db.into(db.syncRevisions).insertOnConflictUpdate(
          SyncRevisionsCompanion.insert(
            kind: 'task',
            rowId: id,
            rev: rev,
            updatedAt: DateTime(2026, 12, 1),
          ),
        );
    await db.delete(db.syncQueue).go();
    expect(await db.select(db.syncQueue).get(), isEmpty);
  }

  test('软删后立刻下拉同步，云端的删除前版本不会把待办还原', () async {
    const rev = '20261201000000000-00000-device0';
    final client = serverWith(
      <Map<String, dynamic>>[
        <String, dynamic>{
          'seq': 5,
          'kind': 'task',
          'id': 'task-z',
          'rev': rev,
          'deleted': false,
          'payload': _remotePayload('task-z', '删除前的标题'),
        },
      ],
      accepted: <String>['task-z'],
    );

    final (db, service) = await buildService(client);
    addTearDown(db.close);
    addTearDown(service.dispose);

    await seedSyncedTask(db, id: 'task-z', rev: rev, title: '删除前的标题');

    // 用户划掉这条待办：软删除只改业务表，版本戳仍是上次推送的那一枚，
    // 队列里多出一条待推送的脏行。
    await (db.update(db.tasks)..where((t) => t.id.equals('task-z'))).write(
      TasksCompanion(
        deleted: const Value(true),
        deletedAt: Value(DateTime(2026, 12, 3, 21)),
        updatedAt: Value(DateTime(2026, 12, 3, 21)),
      ),
    );
    expect(await db.select(db.syncQueue).get(), hasLength(1));

    await service.sync();

    final row = await (db.select(db.tasks)
          ..where((t) => t.id.equals('task-z')))
        .getSingle();
    expect(row.deleted, isTrue, reason: '删除不能被云端的删除前版本还原');
    expect(row.deletedAt, isNotNull);
    expect(
      await db.select(db.syncQueue).get(),
      isEmpty,
      reason: '删除已经推上去了',
    );
  });

  test('彻底删除后立刻下拉同步，云端旧版本不会让任务复活', () async {
    const rev = '20261201000000000-00000-device0';
    final client = serverWith(
      <Map<String, dynamic>>[
        <String, dynamic>{
          'seq': 6,
          'kind': 'task',
          'id': 'task-w',
          'rev': rev,
          'deleted': false,
          'payload': _remotePayload('task-w', '删掉之前的样子'),
        },
      ],
      accepted: <String>['task-w'],
    );

    final (db, service) = await buildService(client);
    addTearDown(db.close);
    addTearDown(service.dispose);

    await seedSyncedTask(db, id: 'task-w', rev: rev);

    // 回收站里彻底删除：本地行没了，触发器留下一条待推的墓碑。
    await (db.delete(db.tasks)..where((t) => t.id.equals('task-w'))).go();
    expect(await db.select(db.tasks).get(), isEmpty);
    expect(await db.select(db.syncQueue).get(), hasLength(1));

    await service.sync();

    expect(
      await db.select(db.tasks).get(),
      isEmpty,
      reason: '已经彻底删掉的任务不能因为云端还留着旧版本就复活',
    );
    expect(await db.select(db.syncQueue).get(), isEmpty);
  });

  test('云端确实有更新版本时，仍然覆盖本地', () async {
    const oldRev = '20261101000000000-00000-device0';
    const newRev = '20261202000000000-00000-device1';
    final client = serverWith(
      <Map<String, dynamic>>[
        <String, dynamic>{
          'seq': 8,
          'kind': 'task',
          'id': 'task-v',
          'rev': newRev,
          'deleted': false,
          'payload': <String, dynamic>{
            ..._remotePayload('task-v', '云端的新标题'),
            'rev': newRev,
          },
        },
      ],
      nextSeq: 9,
    );

    final (db, service) = await buildService(client);
    addTearDown(db.close);
    addTearDown(service.dispose);

    await seedSyncedTask(db, id: 'task-v', rev: oldRev, title: '本地旧标题');

    final outcome = await service.sync();

    final row = await (db.select(db.tasks)
          ..where((t) => t.id.equals('task-v')))
        .getSingle();
    expect(row.title, '云端的新标题', reason: '云端版本更新时 LWW 照常生效');
    expect(outcome.pulled, 1);
  });

  group('端到端加密', () {
    test('云端密文能解开并落库', () async {
      final dek = SyncCrypto.generateDek();
      final crypto = SyncCrypto(dek);
      final sealed = await crypto.sealPayload(
        _remotePayload('task-e2ee', '加密的云端标题'),
      );

      final client = serverWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'seq': 9,
          'kind': 'task',
          'id': 'task-e2ee',
          'rev': '20261203000000000-00000-remote',
          'deleted': false,
          'payload': sealed,
        },
      ]);

      SharedPreferences.setMockInitialValues(<String, Object>{
        'sync_base_url': 'https://sync.test',
        'sync_token': 'token-1',
        'sync_device_id': 'device-1234',
        'sync_last_seq': 0,
        'sync_e2ee_dek': base64Encode(dek),
      });

      final (db, service) = await buildService(client);
      addTearDown(db.close);
      addTearDown(service.dispose);

      await service.sync();

      final row = await (db.select(db.tasks)
            ..where((t) => t.id.equals('task-e2ee')))
          .getSingle();
      expect(row.title, '加密的云端标题');
    });

    test('推送的是密文封套，请求体里看不到标题', () async {
      final dek = SyncCrypto.generateDek();
      String? pushedBody;

      final client = MockClient((request) async {
        if (request.url.path == '/sync/pull') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'changes': <dynamic>[],
              'nextSeq': 0,
              'hasMore': false,
            }),
            200,
          );
        }
        if (request.url.path == '/sync/push') {
          pushedBody = utf8.decode(request.bodyBytes);
          return http.Response(
            jsonEncode(<String, dynamic>{
              'accepted': <String>['task-secret'],
              'conflicts': <dynamic>[],
              'lastSeq': 10,
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      SharedPreferences.setMockInitialValues(<String, Object>{
        'sync_base_url': 'https://sync.test',
        'sync_token': 'token-1',
        'sync_device_id': 'device-1234',
        'sync_last_seq': 0,
        'sync_e2ee_dek': base64Encode(dek),
      });

      final (db, service) = await buildService(client);
      addTearDown(db.close);
      addTearDown(service.dispose);

      await db
          .into(db.tasks)
          .insert(_localTask('task-secret', '这是不能给服务器看的标题'));

      await service.pushPending();

      expect(pushedBody, isNotNull);
      expect(pushedBody, isNot(contains('不能给服务器看的标题')));
      final decoded = jsonDecode(pushedBody!) as Map<String, dynamic>;
      final change = (decoded['changes'] as List).first as Map<String, dynamic>;
      expect((change['payload'] as Map)['v'], SyncCrypto.envelopeVersion);
    });

    test('云端是密文但本机没钥匙：明确报错，不静默丢数据', () async {
      final crypto = SyncCrypto(SyncCrypto.generateDek());
      final sealed = await crypto.sealPayload(
        _remotePayload('task-locked', '另一台设备的加密标题'),
      );

      final client = serverWith(<Map<String, dynamic>>[
        <String, dynamic>{
          'seq': 10,
          'kind': 'task',
          'id': 'task-locked',
          'rev': '20261203000000000-00000-remote',
          'deleted': false,
          'payload': sealed,
        },
      ]);

      // 不写 sync_e2ee_dek：模拟「新设备还没解锁」。
      final (db, service) = await buildService(client);
      addTearDown(db.close);
      addTearDown(service.dispose);

      await expectLater(
        service.sync(),
        throwsA(isA<SyncLockedException>()),
      );
      expect(
        await db.select(db.tasks).get(),
        isEmpty,
        reason: '解不开的行不能被当成空数据插进来',
      );
    });
  });
}
