// 自动备份：数据一改就写一份到公共目录，卸载才不丢。
//
// 核心契约有三条：
// 1. 数据库有变更后（去抖结束）会写固定文件名的 JSON；
// 2. 关掉开关后不再写；
// 3. 写失败只记录错误，不把异常抛给界面。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/auto_backup.dart';
import 'package:todo/data/backup_service.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/public_backup_exporter.dart';

AppDatabase openMemoryDatabase() =>
    AppDatabase.forTesting(NativeDatabase.memory());

Task makeTask({required String id, String title = '自动备份用'}) {
  final created = DateTime(2026, 11, 18, 9, 40);
  return Task(
    id: id,
    title: title,
    notes: '',
    dueAt: null,
    priority: 1,
    done: false,
    deleted: false,
    sortOrder: 1000,
    createdAt: created,
    updatedAt: created,
    completedAt: null,
    recurrence: '',
  );
}

Future<void> waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('等待条件超时');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  late AppDatabase db;
  late _FakeExporter exporter;
  late AutoBackupController controller;
  late Directory attachDir;

  AutoBackupController build({
    bool fail = false,
    Duration minInterval = Duration.zero,
  }) {
    exporter = _FakeExporter(fail: fail);
    return AutoBackupController(
      db: db,
      backup: BackupService(db),
      exporter: exporter,
      attachmentsDirectory: () async => attachDir,
      debounce: const Duration(milliseconds: 40),
      minInterval: minInterval,
    );
  }

  setUp(() async {
    db = openMemoryDatabase();
    attachDir = await Directory.systemTemp.createTemp('qingdan_auto_attach_');
  });

  tearDown(() async {
    controller.dispose();
    await db.close();
    if (await attachDir.exists()) await attachDir.delete(recursive: true);
  });

  test('新增任务后会写一份固定文件名的 JSON', () async {
    controller = build()..start();

    await db.into(db.tasks).insert(makeTask(id: 'a1', title: '卸载也不许丢'));

    await waitFor(() {
      final content = exporter.files[PublicBackupExporter.autoSaveFileName];
      return content != null && content.contains('卸载也不许丢');
    });

    final content = exporter.files[PublicBackupExporter.autoSaveFileName]!;
    final decoded = jsonDecode(content) as Map<String, dynamic>;
    expect(decoded['app'], '朝暮Todo');
    expect(decoded['tasks'] as List<dynamic>, hasLength(1));
    expect(controller.state.lastError, isNull);
  });

  test('连续改动只落到同一个文件，不会堆出多份', () async {
    controller = build()..start();

    await db.into(db.tasks).insert(makeTask(id: 'a1', title: '第一条'));
    await db.into(db.tasks).insert(makeTask(id: 'a2', title: '第二条'));
    await db.into(db.tasks).insert(makeTask(id: 'a3', title: '第三条'));

    await waitFor(() {
      final content = exporter.files[PublicBackupExporter.autoSaveFileName];
      return content != null && content.contains('第三条');
    });

    expect(
      exporter.files.keys,
      <String>[PublicBackupExporter.autoSaveFileName],
    );
    final decoded = jsonDecode(
      exporter.files[PublicBackupExporter.autoSaveFileName]!,
    ) as Map<String, dynamic>;
    expect(decoded['tasks'] as List<dynamic>, hasLength(3));
  });

  test('关掉开关后不再写盘', () async {
    controller = build()..start();
    await db.into(db.tasks).insert(makeTask(id: 'pre', title: '先写一次'));
    await waitFor(() => exporter.saveCount > 0 && !controller.state.saving);

    await controller.setEnabled(false);
    final before = exporter.saveCount;

    await db.into(db.tasks).insert(makeTask(id: 'b1'));
    await Future<void>.delayed(const Duration(milliseconds: 250));

    expect(exporter.saveCount, before);
    expect(controller.state.enabled, isFalse);
  });

  test('启动时不会先写空库 —— 否则会覆盖待恢复的备份', () async {
    controller = build()..start();

    await Future<void>.delayed(const Duration(milliseconds: 250));

    expect(exporter.files, isEmpty);
    expect(exporter.saveCount, 0);
  });

  test('suspend 期间不写，resume 后补写最新数据', () async {
    controller = build()..start();
    controller.suspend();

    await db.into(db.tasks).insert(makeTask(id: 's1', title: '冻结期间加的'));
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(exporter.files, isEmpty, reason: '冻结期间不能覆盖待恢复的备份');

    controller.resume();
    await waitFor(() {
      final content = exporter.files[PublicBackupExporter.autoSaveFileName];
      return content != null && content.contains('冻结期间加的');
    });
  });

  test('切到后台的强制写入不受最小间隔限制', () async {
    // 现实里用户加完任务马上回桌面准备卸载，距上次写入可能只有几秒，
    // 这时必须无视 minInterval 再写一次，否则最后一条改动就丢了。
    controller = build(minInterval: const Duration(minutes: 5))..start();

    await db.into(db.tasks).insert(makeTask(id: 'f1', title: '第一次'));
    await waitFor(() => exporter.saveCount > 0 && !controller.state.saving);

    await db.into(db.tasks).insert(makeTask(id: 'f2', title: '紧跟着加的'));
    await controller.flushNow();

    await waitFor(() {
      final content = exporter.files[PublicBackupExporter.autoSaveFileName];
      return content != null && content.contains('紧跟着加的');
    });
  });

  test('写失败只记录错误，不抛出、不中断后续尝试', () async {
    controller = build(fail: true)..start();

    await db.into(db.tasks).insert(makeTask(id: 'c1'));

    await waitFor(() => controller.state.lastError != null);
    expect(controller.state.lastError, contains('磁盘满了'));
    expect(controller.state.saving, isFalse);
  });

  test('图片随自动备份一起同步到公共目录', () async {
    controller = build()..start();

    await db.into(db.tasks).insert(makeTask(id: 'img', title: '带图的任务'));
    await File('${attachDir.path}${Platform.pathSeparator}note-1.jpg')
        .writeAsBytes(<int>[9, 8, 7, 6]);

    await controller.flushNow();

    await waitFor(() => exporter.attachments.containsKey('note-1.jpg'));
    expect(exporter.attachments['note-1.jpg'], <int>[9, 8, 7, 6]);
  });
}

/// 只记账的假 exporter。
class _FakeExporter extends PublicBackupExporter {
  _FakeExporter({this.fail = false});

  final bool fail;
  final Map<String, String> files = <String, String>{};
  final Map<String, Uint8List> attachments = <String, Uint8List>{};
  int saveCount = 0;

  @override
  Future<PublicExportResult> save(Map<String, String> files) async {
    saveCount++;
    this.files.addAll(files);
    if (fail) {
      throw const PublicExportException('磁盘满了');
    }
    return PublicExportResult(
      location: 'Documents/朝暮Todo',
      files: files.keys.toList(),
    );
  }

  @override
  Future<Map<String, int>> listAttachments() async => <String, int>{
        for (final entry in attachments.entries) entry.key: entry.value.length,
      };

  @override
  Future<void> writeAttachments(Map<String, Uint8List> files) async {
    attachments.addAll(files);
  }

  @override
  Future<void> deleteAttachments(Iterable<String> names) async {
    for (final name in names) {
      attachments.remove(name);
    }
  }

  @override
  Future<Map<String, Uint8List>> readAttachments(
    Iterable<String> names,
  ) async => <String, Uint8List>{
        for (final name in names)
          if (attachments[name] != null) name: attachments[name]!,
      };
}
