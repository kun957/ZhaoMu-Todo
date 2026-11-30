import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:path_provider/path_provider.dart';

import 'database.dart';
import 'public_backup_exporter.dart';

/// 备份文件的格式版本。
///
/// 只在「JSON 结构变化」时才需要改它；数据表结构变化由 [AppDatabase.schemaVersion]
/// 和迁移逻辑负责，导入时会把旧备份交给 drift 的迁移流程处理。
const int kBackupFormatVersion = 1;

/// 一次备份里包含的内容。
class BackupPayload {
  const BackupPayload({
    required this.exportedAt,
    required this.schemaVersion,
    required this.tasks,
    required this.focusSessions,
  });

  final DateTime exportedAt;
  final int schemaVersion;
  final List<Map<String, dynamic>> tasks;
  final List<Map<String, dynamic>> focusSessions;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'app': '朝暮Todo',
        'formatVersion': kBackupFormatVersion,
        'schemaVersion': schemaVersion,
        'exportedAt': exportedAt.toIso8601String(),
        'tasks': tasks,
        'focusSessions': focusSessions,
      };

  /// 从 JSON 解析。格式不对时抛 [BackupException]。
  ///
  /// [currentSchemaVersion] 传当前数据库的 schema 版本，用来拒绝来自更高版本的备份。
  static BackupPayload fromJson(
    Object? raw, {
    required int currentSchemaVersion,
  }) {
    if (raw is! Map) {
      throw const BackupException('备份文件不是有效的 JSON 对象');
    }
    final map = Map<String, dynamic>.from(raw);
    if (map['app'] != '朝暮Todo') {
      throw const BackupException('这不是朝暮Todo 的备份文件');
    }
    final format = map['formatVersion'];
    if (format is! int || format > kBackupFormatVersion) {
      throw const BackupException('备份文件来自更新版本的 App，请先升级后再导入');
    }
    final schema = map['schemaVersion'];
    if (schema is! int) {
      throw const BackupException('备份文件缺少 schemaVersion');
    }
    if (schema > currentSchemaVersion) {
      throw const BackupException('备份来自更新版本的 App，请先升级后再导入');
    }

    List<Map<String, dynamic>> readRows(String key) {
      final list = map[key];
      if (list is! List) return const <Map<String, dynamic>>[];
      return <Map<String, dynamic>>[
        for (final row in list)
          if (row is Map) Map<String, dynamic>.from(row),
      ];
    }

    return BackupPayload(
      exportedAt: DateTime.tryParse('${map['exportedAt']}') ?? DateTime.now(),
      schemaVersion: schema,
      tasks: readRows('tasks'),
      focusSessions: readRows('focusSessions'),
    );
  }
}

/// 备份 / 恢复过程中的可读错误。
class BackupException implements Exception {
  const BackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 导出的结果，界面拿它拼提示文案。
class ExportResult {
  const ExportResult({
    required this.file,
    required this.taskCount,
    required this.sessionCount,
    this.publicExport,
    this.publicExportError,
  });

  /// 精确还原用的 JSON 文件。
  ///
  /// 备份**只**产出这一个文件：可读的 Markdown 已经和迁移解耦，
  /// 改由「数据视图」按需生成（见 `markdown_renderer.dart`）。
  final File file;
  final int taskCount;
  final int sessionCount;

  /// 额外写到「卸载不会删」的公共目录的结果。
  ///
  /// null 表示没有尝试（网页版）或者根本没有可写位置。
  final PublicExportResult? publicExport;

  /// 自动写公共目录失败的原因。失败**不影响**私有目录里那份备份，
  /// 界面应提示用户改用「另存为」把文件存到手机外。
  final String? publicExportError;

  /// 是否已经有一份在应用私有目录之外了。
  bool get savedOutsideApp => publicExport != null && !publicExport!.isEmpty;
}

/// 导入的结果。[skipped] 是两侧 id 相同、备份没有更新的行数。
class ImportResult {
  const ImportResult({
    required this.taskCount,
    required this.sessionCount,
    required this.skipped,
    required this.overwritten,
  });

  final int taskCount;
  final int sessionCount;
  final int skipped;

  /// true = 用备份里的数据覆盖了现有数据。
  final bool overwritten;
}

/// 数据备份与恢复。
///
/// 只导出「业务数据」（任务 + 专注记录），尺寸小、可读可审、跨平台通用。
/// 不整包拷贝 SQLite 文件：App 运行中容易拷到写了一半的库或漏掉 WAL，
/// 而且 Windows 的库文件拿到 Android 上也不通用。
///
/// **导入导出只处理 `.json`**：一个文件就够把数据搬到新设备/新库。
/// 给人看的 Markdown 是独立的「数据视图」功能，不参与备份。
class BackupService {
  BackupService(
    this._db, {
    PublicBackupExporter? publicExporter,
    Future<Directory> Function()? documentsDirectory,
  })  : _publicExporter = publicExporter ?? const PublicBackupExporter(),
        _documentsDirectory =
            documentsDirectory ?? getApplicationDocumentsDirectory;

  final AppDatabase _db;

  /// 负责把备份再写一份到公共目录（Android 的「文档/朝暮Todo」等）。
  final PublicBackupExporter _publicExporter;

  /// 应用私有文档目录；测试里可以注入临时目录，避免碰真实文件系统。
  final Future<Directory> Function() _documentsDirectory;

  /// 备份文件名：`qingdan-backup-20261117-150312.json`
  static String suggestedFileName(DateTime now) =>
      '${backupBaseName(now)}.json';

  /// 不带后缀的备份名：`qingdan-backup-20261117-150312`。
  static String backupBaseName(DateTime now) {
    String two(int v) => v.toString().padLeft(2, '0');
    final date = '${now.year}${two(now.month)}${two(now.day)}';
    final time = '${two(now.hour)}${two(now.minute)}${two(now.second)}';
    return 'qingdan-backup-$date-$time';
  }

  /// 读出全部数据并编码成备份文件内容。
  Future<String> buildContent() async {
    final tasks = await _db.select(_db.tasks).get();
    final sessions = await _db.select(_db.focusSessions).get();
    final payload = BackupPayload(
      exportedAt: DateTime.now(),
      schemaVersion: _db.schemaVersion,
      tasks: <Map<String, dynamic>>[
        for (final t in tasks) _taskToJson(t),
      ],
      focusSessions: <Map<String, dynamic>>[
        for (final f in sessions) _sessionToJson(f),
      ],
    );
    // 两格缩进：文件依旧很小，用文本编辑器能直接看懂
    return const JsonEncoder.withIndent('  ').convert(payload.toJson());
  }

  /// 把内容写到 App 文档目录下的 `backups/`，返回文件。
  ///
  /// 这个目录在 Android 上是 `/data/data/<包名>/app_flutter/backups/`，
  /// **卸载会被一起删掉**，所以默认还会通过 [PublicBackupExporter] 往
  /// 公共「文档/朝暮Todo」再写一份 —— 那份卸载不丢，重装后能直接找回来。
  ///
  /// 只写一个 `.json`：它既是给人看的（文本、可审），也是能原样恢复的。
  ///
  /// 写公共目录失败不会让整个导出失败：[ExportResult.publicExportError]
  /// 会带上原因，界面再引导用户手动「另存为」。
  Future<ExportResult> exportToAppDirectory({
    bool alsoPublic = true,
  }) async {
    final content = await buildContent();

    final base = await _documentsDirectory();
    final sep = Platform.pathSeparator;
    final dir = Directory('${base.path}${sep}backups');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final now = DateTime.now();
    final baseName = backupBaseName(now);
    final file = File('${dir.path}$sep$baseName.json');
    await file.writeAsString(content, flush: true);

    PublicExportResult? publicExport;
    String? publicExportError;
    if (alsoPublic && !kIsWeb) {
      try {
        publicExport = await _publicExporter.save(<String, String>{
          '$baseName.json': content,
        });
      } catch (error) {
        publicExportError = error.toString();
      }
    }

    final payload = BackupPayload.fromJson(
      jsonDecode(content) as Object?,
      currentSchemaVersion: _db.schemaVersion,
    );
    return ExportResult(
      file: file,
      taskCount: payload.tasks.length,
      sessionCount: payload.focusSessions.length,
      publicExport: publicExport,
      publicExportError: publicExportError,
    );
  }

  /// 校验用户选中的文件能不能用来恢复数据。
  ///
  /// * 选 `.json`：原样返回内容。
  /// * 选 `.md`：Markdown 只是展示文件，不含 UUID、更新时间戳等字段，
  ///   拿它恢复会造出重复任务，所以直接给出说明性错误。
  Future<String> resolveImportContent(
    String fileName,
    String content,
  ) async {
    final lower = fileName.toLowerCase();
    if (!lower.endsWith('.md')) return content;
    throw BackupException(
      '「${File(fileName).uri.pathSegments.last}」是文本展示文件，'
      '里面没有恢复数据所需的字段。\n\n'
      '请选择备份导出的 .json 文件（数据迁移只认这一种）。',
    );
  }

  /// 把手里的内容导入数据库。
  ///
  /// [overwrite] 为 true 时先清空现有数据再写入（等于「恢复」）；
  /// 为 false 时按主键合并：备份里更新的行覆盖旧的，较旧的行忽略，
  /// 这样误点也不会把现有新数据冲掉。
  Future<ImportResult> importContent(
    String content, {
    required bool overwrite,
  }) async {
    final Object? decoded;
    try {
      decoded = jsonDecode(content);
    } on FormatException {
      throw const BackupException('文件不是合法的 JSON，可能已损坏');
    }
    final payload = BackupPayload.fromJson(
      decoded,
      currentSchemaVersion: _db.schemaVersion,
    );

    var skipped = 0;
    var taskCount = 0;
    var sessionCount = 0;

    await _db.transaction(() async {
      if (overwrite) {
        await _db.delete(_db.tasks).go();
        await _db.delete(_db.focusSessions).go();
        taskCount = payload.tasks.length;
        sessionCount = payload.focusSessions.length;
        await _db.batch((batch) {
          for (final row in payload.tasks) {
            batch.insert(
              _db.tasks,
              _taskFromJson(row),
              mode: InsertMode.insertOrReplace,
            );
          }
          for (final row in payload.focusSessions) {
            batch.insert(
              _db.focusSessions,
              _sessionFromJson(row),
              mode: InsertMode.insertOrReplace,
            );
          }
        });
        return;
      }

      // 合并模式：先取库里已有行的 updatedAt，只写入更新的
      final existingTasks = <String, DateTime>{
        for (final t in await _db.select(_db.tasks).get()) t.id: t.updatedAt,
      };
      final existingSessions = <String, DateTime>{
        for (final f in await _db.select(_db.focusSessions).get())
          f.id: f.updatedAt,
      };

      await _db.batch((batch) {
        for (final row in payload.tasks) {
          final task = _taskFromJson(row);
          final current = existingTasks[task.id];
          if (current != null && !task.updatedAt.isAfter(current)) {
            skipped++;
            continue;
          }
          taskCount++;
          batch.insert(_db.tasks, task, mode: InsertMode.insertOrReplace);
        }
        for (final row in payload.focusSessions) {
          final session = _sessionFromJson(row);
          final current = existingSessions[session.id];
          if (current != null && !session.updatedAt.isAfter(current)) {
            skipped++;
            continue;
          }
          sessionCount++;
          batch.insert(
            _db.focusSessions,
            session,
            mode: InsertMode.insertOrReplace,
          );
        }
      });
    });

    return ImportResult(
      taskCount: taskCount,
      sessionCount: sessionCount,
      skipped: skipped,
      overwritten: overwrite,
    );
  }

  // ---- 行 <-> JSON ----
  //
  // 时间统一写 ISO-8601 字符串（可读、跨平台），读的时候容错：
  // 也接受 `yyyy-MM-dd HH:mm:ss` 与毫秒时间戳。未知字段一律忽略，
  // 将来加列不会让旧版本 App 崩。

  static Map<String, dynamic> _taskToJson(Task t) => <String, dynamic>{
        'id': t.id,
        'title': t.title,
        'notes': t.notes,
        'noteMarkdown': t.noteMarkdown,
        'dueAt': t.dueAt?.toIso8601String(),
        'priority': t.priority,
        'done': t.done,
        'deleted': t.deleted,
        'sortOrder': t.sortOrder,
        'priorityRank': t.priorityRank,
        'createdAt': t.createdAt.toIso8601String(),
        'updatedAt': t.updatedAt.toIso8601String(),
        'completedAt': t.completedAt?.toIso8601String(),
        'recurrence': t.recurrence,
      };

  static Map<String, dynamic> _sessionToJson(FocusSession f) =>
      <String, dynamic>{
        'id': f.id,
        'taskId': f.taskId,
        'startedAt': f.startedAt.toIso8601String(),
        'endedAt': f.endedAt.toIso8601String(),
        'durationSeconds': f.durationSeconds,
        'completed': f.completed,
        'deleted': f.deleted,
        'updatedAt': f.updatedAt.toIso8601String(),
      };

  static DateTime? _dateIn(Object? value, {DateTime? fallback}) {
    if (value == null) return fallback;
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    final text = value.toString().trim();
    if (text.isEmpty) return fallback;
    final parsed = DateTime.tryParse(text) ??
        DateTime.tryParse(text.replaceFirst(' ', 'T'));
    return parsed ?? fallback;
  }

  static int _intIn(Object? value, int fallback) {
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) return int.tryParse(value) ?? fallback;
    return fallback;
  }

  static double _doubleIn(Object? value, double fallback) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? fallback;
    return fallback;
  }

  static bool _boolIn(Object? value, bool fallback) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final lower = value.toLowerCase();
      if (lower == 'true' || lower == '1') return true;
      if (lower == 'false' || lower == '0') return false;
    }
    return fallback;
  }

  static String _stringIn(Object? value, [String fallback = '']) =>
      value == null ? fallback : value.toString();

  static Task _taskFromJson(Map<String, dynamic> row) {
    final now = DateTime.now();
    final title = _stringIn(row['title']).trim();
    final createdAt = _dateIn(row['createdAt'], fallback: now) ?? now;
    final id = _stringIn(row['id']);
    // 老备份里没有这个字段；空串也归一成 null，语义是「没有笔记」。
    final noteMarkdown = _stringIn(row['noteMarkdown']).trim();
    return Task(
      id: id.isEmpty
          ? 'imported-${createdAt.microsecondsSinceEpoch}-${title.hashCode}'
          : id,
      // title 有 1..300 的长度约束：空标题换成占位文本、超长截断，
      // 否则一行脏数据就会让整份备份导入失败。
      title: title.isEmpty
          ? '(无标题)'
          : (title.length > 300 ? title.substring(0, 300) : title),
      notes: _stringIn(row['notes']),
      noteMarkdown: noteMarkdown.isEmpty ? null : noteMarkdown,
      dueAt: _dateIn(row['dueAt']),
      priority: _intIn(row['priority'], 1).clamp(0, 2),
      done: _boolIn(row['done'], false),
      deleted: _boolIn(row['deleted'], false),
      sortOrder: _doubleIn(row['sortOrder'], 0),
      // 老备份里没有这个字段：留空就是「这个优先级组还没拖过顺序」，
      // 组内继续按时间排。
      priorityRank: row['priorityRank'] == null
          ? null
          : _doubleIn(row['priorityRank'], 0),
      createdAt: createdAt,
      updatedAt: _dateIn(row['updatedAt'], fallback: createdAt) ?? createdAt,
      completedAt: _dateIn(row['completedAt']),
      recurrence: _stringIn(row['recurrence']),
    );
  }

  static FocusSession _sessionFromJson(Map<String, dynamic> row) {
    final now = DateTime.now();
    final startedAt = _dateIn(row['startedAt'], fallback: now) ?? now;
    final id = _stringIn(row['id']);
    return FocusSession(
      id: id.isEmpty ? 'imported-${startedAt.microsecondsSinceEpoch}' : id,
      taskId: row['taskId'] == null ? null : _stringIn(row['taskId']),
      startedAt: startedAt,
      endedAt: _dateIn(row['endedAt'], fallback: startedAt) ?? startedAt,
      durationSeconds: _intIn(row['durationSeconds'], 0),
      completed: _boolIn(row['completed'], true),
      deleted: _boolIn(row['deleted'], false),
      updatedAt: _dateIn(row['updatedAt'], fallback: startedAt) ?? startedAt,
    );
  }
}

/// 把任意值安全转成 Map，供调试或测试使用。
@visibleForTesting
Map<String, dynamic> asJsonMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
