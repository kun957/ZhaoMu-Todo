// 云同步的数据层测试：版本戳、脏行触发器、编解码、v6→v7 迁移。
//
// 这里**不**测 HTTP 往返 —— 那部分要么连真实服务、要么写一堆 mock，
// 收益都低于把「本地这一半」钉死。同步出问题时，绝大多数原因都在这一半：
// 脏行没记上、版本戳倒退、迁移漏了入队。
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/hlc.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/sync_codec.dart';
import 'package:todo/data/task_repository.dart';

Task _task({
  String id = 'task-1',
  String title = '测试任务',
  bool deleted = false,
  bool done = false,
  String? noteMarkdown,
}) {
  final now = DateTime(2026, 12, 1, 9, 30);
  return Task(
    id: id,
    title: title,
    notes: '备注',
    noteMarkdown: noteMarkdown,
    dueAt: DateTime(2026, 12, 1),
    priority: 2,
    done: done,
    deleted: deleted,
    deletedAt: deleted ? now : null,
    sortOrder: 1000,
    priorityRank: 2000,
    createdAt: now.subtract(const Duration(days: 1)),
    updatedAt: now,
    completedAt: done ? now : null,
    recurrence: '',
  );
}

void main() {
  group('Hlc 版本戳', () {
    test('连续生成严格递增', () {
      Hlc.instance.configure(node: 'test');
      final first = Hlc.instance.next();
      final second = Hlc.instance.next();
      expect(second.compareTo(first), greaterThan(0));
      expect(Hlc.isNewer(second, first), isTrue);
      expect(Hlc.isNewer(first, second), isFalse);
    });

    test('observe 之后生成的戳一定比远端大', () {
      Hlc.instance.configure(node: 'test');
      // 一个远未来的戳，模拟「对端时钟跑到前面」。
      const remote = '9999999999999999-00000-other';
      Hlc.instance.observe(remote);
      expect(Hlc.instance.next().compareTo(remote), greaterThan(0));
    });

    test('定长格式保证字典序就是时间序', () {
      const older = '0000000000000009-99999-b';
      const newer = '0000000000000010-00000-a';
      expect(newer.compareTo(older), greaterThan(0),
          reason: '跨过一微秒后，counter 归零也要比旧的大');
    });

    test('格式不对的戳不会抛异常', () {
      Hlc.instance.configure(node: 'test');
      expect(() => Hlc.instance.observe('garbage'), returnsNormally);
      expect(() => Hlc.instance.observe(''), returnsNormally);
    });
  });

  group('SyncCodec 编解码', () {
    test('任务 JSON 往返不丢字段', () {
      final original = _task(noteMarkdown: '# 标题\n\n正文');
      final json = SyncCodec.taskToJson(original, rev: 'rev-1');
      expect(json['rev'], 'rev-1');

      final back = SyncCodec.taskFromJson(json);
      expect(back.id, original.id);
      expect(back.title, original.title);
      expect(back.notes, original.notes);
      expect(back.noteMarkdown, original.noteMarkdown);
      expect(back.dueAt, original.dueAt);
      expect(back.priority, original.priority);
      expect(back.sortOrder, original.sortOrder);
      expect(back.priorityRank, original.priorityRank);
      expect(back.recurrence, original.recurrence);
    });

    test('墓碑往返保留删除状态', () {
      final original = _task(deleted: true);
      final back = SyncCodec.taskFromJson(
        SyncCodec.taskToJson(original),
      );
      expect(back.deleted, isTrue);
      expect(back.deletedAt, isNotNull);
    });

    test('脏数据不抛异常，字段按默认值兜底', () {
      final back = SyncCodec.taskFromJson(<String, dynamic>{
        'id': 'broken',
        'title': '',
        'priority': 'oops',
      });
      expect(back.title, '(无标题)');
      expect(back.priority, 1);
      expect(back.notes, '');
    });
  });

  group('脏行触发器', () {
    test('新建任务自动入队', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      await TaskRepository(db).create(title: '买菜');
      final queued = await db.select(db.syncQueue).get();
      expect(queued, hasLength(1));
      expect(queued.single.kind, 'task');
      expect(queued.single.rowId.isNotEmpty, isTrue);
    });

    test('同一行改多次只留一条队列记录', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final repo = TaskRepository(db);
      await repo.create(title: '写周报');
      final task = (await db.select(db.tasks).get()).single;

      await repo.toggle(task);
      await repo.saveNoteMarkdown(task.id, '补一段笔记');

      final queued = await db.select(db.syncQueue).get();
      expect(queued, hasLength(1), reason: '主键去重，同一个 id 只留一行');
    });

    test('彻底删除后仍然留下一条待推送的墓碑', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final repo = TaskRepository(db);
      await repo.create(title: '要删掉的');
      final task = (await db.select(db.tasks).get()).single;

      await repo.softDelete(task.id);
      await repo.purge(task.id);
      expect(await db.select(db.tasks).get(), isEmpty);

      final queued = await db.select(db.syncQueue).get();
      expect(queued, hasLength(1));
      expect(queued.single.rowId, task.id,
          reason: '本地行没了，但同步层要据此推一个只带 id 的墓碑');
    });
  });

  group('v6 → v8 迁移', () {
    test('升级后历史任务全部入队，不会漏推', () async {
      final dir = await Directory.systemTemp.createTemp('todo_sync_migration');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final file = File('${dir.path}/qingdan.sqlite');

      // 造一个 v6 的库：当前 schema 建好，再拆掉 v7 才有的东西。
      final old = AppDatabase.forTesting(NativeDatabase(file));
      await old.into(old.tasks).insert(_task(id: 'old-a', title: '旧任务 A'));
      await old.into(old.tasks).insert(_task(id: 'old-b', title: '旧任务 B'));
      for (final table in const ['tasks', 'focus_sessions']) {
        for (final op in const ['insert', 'update', 'delete']) {
          await old.customStatement('DROP TRIGGER IF EXISTS ${table}_sync_$op');
        }
      }
      await old.customStatement('DROP TABLE sync_queue');
      await old.customStatement('DROP TABLE sync_revisions');
      await old.customStatement('PRAGMA user_version = 6');
      await old.close();

      // 用当前版本打开：应该建表、建触发器，并把老数据全部入队。
      final db = AppDatabase.forTesting(NativeDatabase(file));
      addTearDown(db.close);

      final queued = await db.select(db.syncQueue).get();
      expect(queued, hasLength(2), reason: '历史数据不补齐，新设备拉过去会是空的');
      expect(
        queued.map((q) => q.rowId).toSet(),
        {'old-a', 'old-b'},
      );

      // 升级之后的新写入依然能正常入队。
      await TaskRepository(db).create(title: '升级后新建的');
      expect(await db.select(db.syncQueue).get(), hasLength(3));
    });
  });

  group('v7 → v8 迁移', () {
    test('重建脏行触发器：队列里已有行时 UPSERT 不再抛 1555', () async {
      final dir = await Directory.systemTemp.createTemp('todo_sync_v8');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final file = File('${dir.path}/qingdan.sqlite');

      // 造一个 v7 的库：schema 与 v8 相同，但触发器还是旧的 OR IGNORE。
      final old = AppDatabase.forTesting(NativeDatabase(file));
      await old.into(old.tasks).insert(_task(id: 'dirty', title: '旧标题'));
      for (final table in const ['tasks', 'focus_sessions']) {
        final kind = table == 'tasks' ? 'task' : 'focus';
        for (final op in const ['insert', 'update', 'delete']) {
          await old.customStatement('DROP TRIGGER IF EXISTS ${table}_sync_$op');
        }
        for (final (op, id) in const [
          ('insert', 'NEW'),
          ('update', 'NEW'),
          ('delete', 'OLD'),
        ]) {
          await old.customStatement(
            'CREATE TRIGGER ${table}_sync_$op '
            'AFTER ${op.toUpperCase()} ON $table '
            'BEGIN INSERT OR IGNORE INTO sync_queue (kind, row_id, queued_at) '
            "VALUES ('$kind', $id.id, 0); END",
          );
        }
      }
      await old.customStatement('PRAGMA user_version = 7');
      await old.close();

      // 用 v8 打开：from=7 会走 from<8 重建触发器，队列里的行要还在。
      final db = AppDatabase.forTesting(NativeDatabase(file));
      addTearDown(db.close);
      expect((await db.select(db.syncQueue).get()).single.rowId, 'dirty');

      // 脏行还在队列里，直接 UPSERT：旧触发器在这里会抛 1555，
      // 新触发器（WHERE NOT EXISTS）不会。
      await db
          .into(db.tasks)
          .insertOnConflictUpdate(_task(id: 'dirty', title: '新标题'));
      expect(await db.select(db.syncQueue).get(), hasLength(1));

      final row = await (db.select(db.tasks)
            ..where((t) => t.id.equals('dirty')))
          .getSingle();
      expect(row.title, '新标题');
    });
  });
}
