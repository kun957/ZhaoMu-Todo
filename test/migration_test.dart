// 数据库 v5 → v6 迁移的回归测试。
//
// 老用户升级时，原来的软删除任务没有删除时间；迁移要补上 `deleted_at`
// 并用 `updated_at` 回填，否则回收站里这些任务会显示成「很久以前」甚至排错顺序。
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/database.dart';

void main() {
  test('v5 库升级时给已删除任务回填删除时间，活任务不受影响', () async {
    final dir = await Directory.systemTemp.createTemp('todo_migration_test');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final file = File('${dir.path}/qingdan.sqlite');

    // 1. 造一个「上一版」的库：先用当前 schema 建表，再拆掉 deleted_at 列，
    //    把 user_version 改回 5，等同于 v5 留下的数据文件。
    final old = AppDatabase.forTesting(NativeDatabase(file));
    final deletedAt = DateTime(2026, 11, 20, 8, 30);
    await old.into(old.tasks).insert(
          Task(
            id: 'old-deleted',
            title: '上个月误删的',
            notes: '',
            priority: 1,
            done: false,
            deleted: true,
            sortOrder: 0,
            createdAt: deletedAt.subtract(const Duration(hours: 2)),
            updatedAt: deletedAt,
            completedAt: null,
            recurrence: '',
          ),
        );
    await old.into(old.tasks).insert(
          Task(
            id: 'old-live',
            title: '还在用的',
            notes: '',
            priority: 1,
            done: false,
            deleted: false,
            sortOrder: 0,
            createdAt: deletedAt,
            updatedAt: deletedAt,
            completedAt: null,
            recurrence: '',
          ),
        );
    await old.customStatement('ALTER TABLE tasks DROP COLUMN deleted_at');
    await old.customStatement('PRAGMA user_version = 5');
    await old.close();

    // 2. 用当前版本打开同一个文件：迁移补列，并把 updated_at 写进 deleted_at。
    final db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);

    final trashed = await (db.select(db.tasks)
          ..where((t) => t.id.equals('old-deleted')))
        .getSingle();
    expect(trashed.deleted, isTrue);
    expect(trashed.deletedAt, deletedAt, reason: '旧墓碑要用 updated_at 回填');

    final live = await (db.select(db.tasks)
          ..where((t) => t.id.equals('old-live')))
        .getSingle();
    expect(live.deletedAt, isNull, reason: '活任务不该被回填删除时间');
    expect(await db.select(db.tasks).get(), hasLength(2));
  });
}
