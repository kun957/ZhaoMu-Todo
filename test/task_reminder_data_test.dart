// 提醒字段的数据层回归：数据库迁移、备份往返、云同步往返。
//
// 提醒时刻必须跟着任务一起进数据库、进备份文件、进同步载荷，否则用户
// 换设备 / 恢复备份后所有提醒都会静默丢失。这里逐条守住这三处。
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/backup_service.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/sync_codec.dart';

void main() {
  test('提醒时刻能写进数据库并读回', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    final at = DateTime(2026, 12, 18, 9, 30);
    await db.into(db.tasks).insert(
          Task(
            id: 'with-reminder',
            title: '开会',
            notes: '',
            dueAt: DateTime(2026, 12, 18),
            remindAt: at,
            remindMode: 1,
            priority: 1,
            done: false,
            deleted: false,
            sortOrder: 0,
            createdAt: DateTime(2026, 12, 16),
            updatedAt: DateTime(2026, 12, 16),
            recurrence: '',
          ),
        );

    final row = await (db.select(db.tasks)
          ..where((t) => t.id.equals('with-reminder')))
        .getSingle();
    expect(row.remindAt, at);
    expect(row.remindMode, 1);
  });

  test('备份 JSON 保留提醒时刻，老备份缺字段时留空', () async {
    final at = DateTime(2026, 12, 18, 9, 30);
    final task = Task(
      id: 'a',
      title: '开会',
      notes: '',
      dueAt: DateTime(2026, 12, 18),
      remindAt: at,
      remindMode: 1,
      priority: 1,
      done: false,
      deleted: false,
      sortOrder: 0,
      createdAt: DateTime(2026, 12, 16),
      updatedAt: DateTime(2026, 12, 16),
      recurrence: '',
    );

    // 走公开的备份导出：提醒字段要真的出现在备份文件里。
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await db.into(db.tasks).insert(task);
    final service = BackupService(db);
    final content = await service.buildContent();
    final payload = BackupPayload.fromJson(
      jsonDecode(content) as Map<String, dynamic>,
      currentSchemaVersion: db.schemaVersion,
    );
    expect(payload.tasks.single['remindAt'], at.toIso8601String());
    expect(payload.tasks.single['remindMode'], 1);

    // 老备份没有这个字段：往返解析时不该报错，字段按缺省处理。
    final legacy = jsonDecode(content) as Map<String, dynamic>;
    (legacy['tasks'] as List).first.remove('remindAt');
    (legacy['tasks'] as List).first.remove('remindMode');
    final legacyPayload = BackupPayload.fromJson(
      legacy,
      currentSchemaVersion: db.schemaVersion,
    );
    expect(legacyPayload.tasks.single.containsKey('remindAt'), isFalse);
    // 老备份缺 remindMode 时，解析出的原始行也不该带它；消费方按 0 兜底。
    expect(legacyPayload.tasks.single.containsKey('remindMode'), isFalse);
  });

  test('同步载荷往返保留提醒时刻', () {
    final at = DateTime(2026, 12, 18, 9, 30);
    final task = Task(
      id: 'a',
      title: '开会',
      notes: '',
      dueAt: DateTime(2026, 12, 18),
      remindAt: at,
      remindMode: 1,
      priority: 1,
      done: false,
      deleted: false,
      sortOrder: 0,
      createdAt: DateTime(2026, 12, 16),
      updatedAt: DateTime(2026, 12, 16),
      recurrence: '',
    );

    final json = SyncCodec.taskToJson(task);
    expect(json['remindAt'], at.toIso8601String());
    expect(json['remindMode'], 1);
    expect(SyncCodec.taskFromJson(json).remindAt, at);
    expect(SyncCodec.taskFromJson(json).remindMode, 1);

    final legacy = Map<String, dynamic>.from(json)
      ..remove('remindAt')
      ..remove('remindMode');
    expect(SyncCodec.taskFromJson(legacy).remindAt, isNull);
    // 老载荷缺 remindMode：兜底成通知栏（0），不是闹钟。
    expect(SyncCodec.taskFromJson(legacy).remindMode, 0);
  });
}
