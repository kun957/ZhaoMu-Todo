// 备份 / 恢复的回归测试。
//
// 重点保证两件事：
// 1. 导出的 JSON 能被原样导入回来（round-trip 不丢字段、不丢时间精度）；
// 2. 「合并」不会把库里更新的数据冲掉，「覆盖」能把数据恢复到备份那一刻。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/backup_service.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/public_backup_exporter.dart';

AppDatabase openMemoryDatabase() =>
    AppDatabase.forTesting(NativeDatabase.memory());

Task makeTask({
  required String id,
  String title = '测试任务',
  DateTime? dueAt,
  bool done = false,
  bool deleted = false,
  int priority = 1,
  String notes = '',
  String recurrence = '',
  double sortOrder = 1000,
  DateTime? createdAt,
  DateTime? updatedAt,
}) {
  final created = createdAt ?? DateTime(2026, 11, 17, 10, 30);
  return Task(
    id: id,
    title: title,
    notes: notes,
    dueAt: dueAt,
    priority: priority,
    done: done,
    deleted: deleted,
    sortOrder: sortOrder,
    createdAt: created,
    updatedAt: updatedAt ?? created,
    completedAt: done ? (updatedAt ?? created) : null,
    recurrence: recurrence,
  );
}

void main() {
  late AppDatabase db;
  late BackupService service;

  setUp(() {
    db = openMemoryDatabase();
    service = BackupService(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('导出再导入，任务与专注记录字段完整保留', () async {
    final due = DateTime(2026, 11, 18);
    await db.into(db.tasks).insert(
          makeTask(
            id: 'a1',
            title: '写周报',
            notes: '带上 KPI',
            dueAt: due,
            priority: 2,
            recurrence: 'daily',
          ),
        );
    await db.into(db.tasks).insert(
          makeTask(
            id: 'a2',
            title: '已完成的',
            done: true,
            updatedAt: DateTime(2026, 11, 17, 12, 0),
          ),
        );
    await db.into(db.focusSessions).insert(
          FocusSessionsCompanion.insert(
            id: 'f1',
            taskId: const Value('a1'),
            startedAt: DateTime(2026, 11, 17, 9, 0),
            endedAt: DateTime(2026, 11, 17, 9, 25),
            durationSeconds: 1500,
            updatedAt: DateTime(2026, 11, 17, 9, 25),
          ),
        );

    final content = await service.buildContent();
    // 导出的确实是给用户看的 JSON 文本
    final decoded = jsonDecode(content) as Map<String, dynamic>;
    expect(decoded['app'], '朝暮Todo');
    expect((decoded['tasks'] as List), hasLength(2));

    // 清空后导入回来
    await db.delete(db.tasks).go();
    await db.delete(db.focusSessions).go();

    final result = await service.importContent(content, overwrite: true);
    expect(result.taskCount, 2);
    expect(result.sessionCount, 1);

    final tasks = await db.select(db.tasks).get();
    expect(tasks, hasLength(2));
    final a1 = tasks.firstWhere((t) => t.id == 'a1');
    expect(a1.title, '写周报');
    expect(a1.notes, '带上 KPI');
    expect(a1.dueAt, due);
    expect(a1.priority, 2);
    expect(a1.recurrence, 'daily');
    expect(a1.done, isFalse);

    final a2 = tasks.firstWhere((t) => t.id == 'a2');
    expect(a2.done, isTrue);
    expect(a2.updatedAt, DateTime(2026, 11, 17, 12, 0));

    final sessions = await db.select(db.focusSessions).get();
    expect(sessions.single.taskId, 'a1');
    expect(sessions.single.durationSeconds, 1500);
  });

  test('合并模式：不覆盖库里更新的数据，只补备份里较新的行', () async {
    // 库里现有：同一条任务但内容更新
    await db.into(db.tasks).insert(
          makeTask(
            id: 'shared',
            title: '手机上改过的标题',
            updatedAt: DateTime(2026, 11, 17, 15, 0),
          ),
        );
    // 备份内容：同 id 但更旧 + 一条库里没有的新任务
    final payload = BackupPayload(
      exportedAt: DateTime(2026, 11, 16),
      schemaVersion: db.schemaVersion,
      tasks: [
        {
          'id': 'shared',
          'title': '旧标题',
          'createdAt': '2026-11-16T10:00:00.000',
          'updatedAt': '2026-11-16T10:00:00.000',
        },
        {
          'id': 'fromBackup',
          'title': '备份里独有的任务',
          'createdAt': '2026-11-16T11:00:00.000',
          'updatedAt': '2026-11-16T11:00:00.000',
        },
      ],
      focusSessions: const [],
    );

    final result = await service.importContent(
      jsonEncode(payload.toJson()),
      overwrite: false,
    );

    expect(result.taskCount, 1, reason: '只有新任务被写入');
    expect(result.skipped, 1, reason: '较旧的那条被跳过');

    final tasks = await db.select(db.tasks).get();
    expect(tasks, hasLength(2));
    // 库里更新的那条不能被旧备份冲掉
    expect(
      tasks.firstWhere((t) => t.id == 'shared').title,
      '手机上改过的标题',
    );
  });

  test('覆盖模式会把当前数据整体替换成备份内容', () async {
    await db.into(db.tasks).insert(makeTask(id: 'onlyInDb', title: '只在库里'));

    final payload = BackupPayload(
      exportedAt: DateTime(2026, 11, 16),
      schemaVersion: db.schemaVersion,
      tasks: [
        {
          'id': 'onlyInBackup',
          'title': '只在备份里',
          'createdAt': '2026-11-16T10:00:00.000',
          'updatedAt': '2026-11-16T10:00:00.000',
        },
      ],
      focusSessions: const [],
    );

    await service.importContent(
      jsonEncode(payload.toJson()),
      overwrite: true,
    );

    final tasks = await db.select(db.tasks).get();
    expect(tasks.map((t) => t.id), ['onlyInBackup']);
  });

  test('拒绝来自更高版本的备份，避免把新数据读坏', () async {
    final future = jsonEncode({
      'app': '朝暮Todo',
      'formatVersion': 1,
      'schemaVersion': db.schemaVersion + 1,
      'exportedAt': '2027-01-01T00:00:00.000',
      'tasks': const [],
      'focusSessions': const [],
    });

    expect(
      () => service.importContent(future, overwrite: true),
      throwsA(isA<BackupException>()),
    );
  });

  test('拒绝不是本 App 的 JSON，以及损坏的文件', () async {
    expect(
      () => service.importContent('{"app":"别的App"}', overwrite: true),
      throwsA(isA<BackupException>()),
    );
    expect(
      () => service.importContent('这不是 JSON', overwrite: true),
      throwsA(isA<BackupException>()),
    );
  });

  test('脏数据不会让整份备份导入失败', () async {
    final payload = BackupPayload(
      exportedAt: DateTime(2026, 11, 16),
      schemaVersion: db.schemaVersion,
      tasks: [
        // 空标题（有 1..300 约束）
        {'id': 'empty', 'title': '   '},
        // 超长标题
        {'id': 'long', 'title': 'x' * 500},
        // 缺少 id / 时间
        {'title': '没有 id 的任务'},
        // 时间是空格分隔的老格式
        {
          'id': 'oldFormat',
          'title': '老格式时间',
          'dueAt': '2026-11-18 08:00:00',
          'createdAt': '2026-11-16 10:00:00',
          'updatedAt': '2026-11-16 10:00:00',
        },
      ],
      focusSessions: const [],
    );

    final result = await service.importContent(
      jsonEncode(payload.toJson()),
      overwrite: true,
    );
    expect(result.taskCount, 4);

    final tasks = await db.select(db.tasks).get();
    expect(tasks, hasLength(4));
    expect(
      tasks.firstWhere((t) => t.id == 'empty').title,
      '(无标题)',
    );
    expect(
      tasks.firstWhere((t) => t.id == 'long').title.length,
      300,
    );
    expect(
      tasks.firstWhere((t) => t.id == 'oldFormat').dueAt,
      DateTime(2026, 11, 18, 8),
    );
  });

  test('建议文件名带时间戳', () {
    final name =
        BackupService.suggestedFileName(DateTime(2026, 11, 17, 15, 3, 12));
    expect(name, 'qingdan-backup-20261117-150312.json');
  });

  group('导出时自动写一份到公共目录', () {
    late Directory temp;
    late Directory attachDir;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('qingdan_export_');
      attachDir = await Directory(
        '${temp.path}${Platform.pathSeparator}attachments',
      ).create(recursive: true);
    });

    tearDown(() async {
      if (await temp.exists()) {
        await temp.delete(recursive: true);
      }
    });

    BackupService serviceWith(PublicBackupExporter exporter) => BackupService(
          db,
          publicExporter: exporter,
          documentsDirectory: () async => temp,
          attachmentsDirectory: () async => attachDir,
        );

    test('只产出一个 .json，同时落到私有目录和公共目录', () async {
      await db.into(db.tasks).insert(makeTask(id: 't1', title: '导出一条'));
      final exporter = _FakeExporter();

      final result = await serviceWith(exporter).exportToAppDirectory();

      // 私有目录那份还在（导入时可直接用）
      expect(await result.file.exists(), isTrue);
      expect(result.file.uri.pathSegments.last, endsWith('.json'));

      // 公共目录那份卸载不丢
      expect(result.savedOutsideApp, isTrue);
      expect(result.publicExportError, isNull);
      final sent = exporter.files!;
      expect(sent, hasLength(1), reason: '备份不再顺带生成 Markdown');
      expect(sent.keys.single, endsWith('.json'));
      expect(sent.keys.single, result.file.uri.pathSegments.last);
    });

    test('公共目录写失败不影响私有目录导出', () async {
      await db.into(db.tasks).insert(makeTask(id: 't1'));

      final result = await serviceWith(
        _FakeExporter(fail: true),
      ).exportToAppDirectory();

      expect(await result.file.exists(), isTrue, reason: '私有目录仍要落盘');
      expect(result.savedOutsideApp, isFalse);
      expect(result.publicExportError, contains('磁盘满了'));
    });

    test('显式关掉公共目录写入时，完全不碰外部位置', () async {
      final exporter = _FakeExporter();

      final result =
          await serviceWith(exporter).exportToAppDirectory(alsoPublic: false);

      expect(result.publicExport, isNull);
      expect(result.publicExportError, isNull);
      expect(exporter.files, isNull);
      expect(await result.file.exists(), isTrue);
    });

    test('导出会把笔记图片一起同步到公共目录', () async {
      await db.into(db.tasks).insert(makeTask(id: 't1', title: '带图的'));
      await File('${attachDir.path}${Platform.pathSeparator}img-1.jpg')
          .writeAsBytes(<int>[1, 2, 3, 4]);

      final exporter = _FakeExporter();
      final result = await serviceWith(exporter).exportToAppDirectory();

      expect(result.attachmentCount, 1);
      expect(result.attachmentError, isNull);
      expect(exporter.attachments.keys, <String>['img-1.jpg']);
    });

    test('导入后把图片读回私有目录，并重建附件表', () async {
      // 私有目录是空的（模拟卸载重装），图片只在公共备份目录里
      final exporter = _FakeExporter();
      exporter.attachments['img-9.jpg'] = Uint8List.fromList(<int>[7, 7, 7]);

      final payload = BackupPayload(
        exportedAt: DateTime(2026, 11, 17),
        schemaVersion: db.schemaVersion,
        tasks: [
          {
            'id': 't1',
            'title': '带图的任务',
            'noteMarkdown': '看看图\n\n![图片](attachments/img-9.jpg)\n',
            'createdAt': '2026-11-17T10:00:00.000',
            'updatedAt': '2026-11-17T10:00:00.000',
          },
        ],
        focusSessions: const [],
      );

      final result = await serviceWith(exporter).importContent(
        jsonEncode(payload.toJson()),
        overwrite: true,
      );

      expect(result.attachmentCount, 1);
      expect(
        await File('${attachDir.path}${Platform.pathSeparator}img-9.jpg')
            .readAsBytes(),
        <int>[7, 7, 7],
      );

      // 恢复后的附件表要能被「N 张图」、体积统计、孤儿清理用起来
      final rows = await db.select(db.attachments).get();
      expect(rows, hasLength(1));
      expect(rows.single.fileName, 'img-9.jpg');
      expect(rows.single.taskId, 't1');
      expect(rows.single.byteSize, 3);
    });
  });
}

/// 只记录「被要求写了什么」的假 exporter，用来验证 BackupService 的接线。
class _FakeExporter extends PublicBackupExporter {
  _FakeExporter({this.fail = false});

  final bool fail;
  Map<String, String>? files;

  /// 内存里的「公共目录 attachments」。
  final Map<String, Uint8List> attachments = <String, Uint8List>{};

  @override
  Future<PublicExportResult> save(Map<String, String> files) async {
    this.files = files;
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
