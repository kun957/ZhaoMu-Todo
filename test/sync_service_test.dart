// 云同步引擎的端到端测试：用 MockClient 假装服务端，验证「拉下来 → 写本地」。
//
// 这里专门覆盖一个会在真机上炸的路径：本地有一条还没推上去的脏行
// （sync_queue 里有它），云端又给了同一条的更新。写库走的是
// `insertOnConflictUpdate`，SQLite 在 UPSERT 的 DO UPDATE 分支里执行
// AFTER UPDATE 触发器时，触发器内的 INSERT OR IGNORE 撞上主键会抛 1555。
// 修复方式有两层：
//   * sync_service 在写之前先 `_dequeue`；
//   * v8 触发器改成「不存在才插入」。
// 这个测试从 sync() 入口走一遍，保证任何一层回退都会被发现。

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/sync_client.dart';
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
            'accepted': <String>[],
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
}
