import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:path_provider/path_provider.dart';

import '../core/task_tag.dart';
import 'database.dart';
import 'note_attachment_backup.dart';
import 'note_attachments.dart';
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
    this.spaceId = '',
    this.spaceLabel = '',
  });

  final DateTime exportedAt;
  final int schemaVersion;
  final List<Map<String, dynamic>> tasks;
  final List<Map<String, dynamic>> focusSessions;

  /// 导出这份备份时所在的「空间」。
  ///
  /// 老版本没有这个概念，字段为空串；导入时如果和当前空间对不上，
  /// 界面会提示一句「这是另一个空间的数据」，让用户确认后再覆盖。
  final String spaceId;

  /// 空间的人类可读名字（「本机」或账号名），只用于提示。
  final String spaceLabel;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'app': '朝暮Todo',
        'formatVersion': kBackupFormatVersion,
        'schemaVersion': schemaVersion,
        'exportedAt': exportedAt.toIso8601String(),
        'spaceId': spaceId,
        'spaceLabel': spaceLabel,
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
      spaceId: '${map['spaceId'] ?? ''}',
      spaceLabel: '${map['spaceLabel'] ?? ''}',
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
    this.attachmentCount = 0,
    this.attachmentError,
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

  /// 公共目录里已经跟着备份的笔记图片数量。
  final int attachmentCount;

  /// 图片同步失败的原因。失败不影响 JSON 备份，但要告诉用户
  /// 「这次只有文字进去了」。
  final String? attachmentError;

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
    this.attachmentCount = 0,
    this.expectedAttachmentCount = 0,
  });

  final int taskCount;
  final int sessionCount;
  final int skipped;

  /// true = 用备份里的数据覆盖了现有数据。
  final bool overwritten;

  /// 从公共目录一起恢复回来的笔记图片数量。
  final int attachmentCount;

  /// 备份的笔记里一共引用了多少张图片。
  ///
  /// 比 [attachmentCount] 大，说明有图没在备份目录找到 —— 界面要提醒用户
  /// 把 attachments 目录一起放回去，否则笔记里会显示「图片缺失」。
  final int expectedAttachmentCount;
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
    Future<Directory> Function()? attachmentsDirectory,
    this.spaceId = '',
    this.spaceLabel = '',
  })  : _publicExporter = publicExporter ?? const PublicBackupExporter(),
        _documentsDirectory =
            documentsDirectory ?? getApplicationDocumentsDirectory,
        _attachmentsDirectory = attachmentsDirectory ?? NoteAttachments.root;

  final AppDatabase _db;

  /// 当前空间的 id 和名字，写进备份文件，导入时用来提示「这是哪个空间的数据」。
  final String spaceId;
  final String spaceLabel;

  /// 负责把备份再写一份到公共目录（Android 的「文档/朝暮Todo」等）。
  final PublicBackupExporter _publicExporter;

  /// 应用私有文档目录；测试里可以注入临时目录，避免碰真实文件系统。
  final Future<Directory> Function() _documentsDirectory;

  /// 笔记图片在应用私有目录下的 `attachments/`。
  final Future<Directory> Function() _attachmentsDirectory;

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
      spaceId: spaceId,
      spaceLabel: spaceLabel,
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
    var attachmentCount = 0;
    String? attachmentError;
    if (alsoPublic && !kIsWeb) {
      try {
        publicExport = await _publicExporter.save(<String, String>{
          '$baseName.json': content,
        });
      } catch (error) {
        publicExportError = error.toString();
      }

      // 图片旁挂在同一个目录下，JSON 写成功后再增量同步。
      // 失败只记录，不影响文字备份 —— 用户至少拿得到正文。
      if (publicExport != null) {
        try {
          final keep = await referencedAttachments();
          final sync = await NoteAttachmentBackup(_publicExporter).syncOut(
            await _attachmentsDirectory(),
            keep: keep,
            // 空库导出（或即将恢复的空库）绝不能删公共目录里的图
            pruneRemote: await _hasBusinessData(),
          );
          attachmentCount = sync.total;
          attachmentError = sync.error;
        } catch (error) {
          attachmentError = '$error';
        }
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
      attachmentCount: attachmentCount,
      attachmentError: attachmentError,
    );
  }

  /// 库里有没有真实数据。
  ///
  /// 只看任务：图片都挂在任务上，没有任务就没有需要保留的图片。
  Future<bool> _hasBusinessData() async {
    final query = _db.select(_db.tasks)..limit(1);
    final rows = await query.get();
    return rows.isNotEmpty;
  }

  /// 笔记正文里引用着的所有图片文件名。
  ///
  /// 同步公共目录时用它决定该留哪些：正文还引用着的图，哪怕本地暂时没有，
  /// 也不能从备份目录删掉 —— 否则一次不完整的恢复就会把唯一副本清掉。
  Future<Set<String>> referencedAttachments() async {
    final tasks = await _db.select(_db.tasks).get();
    return <String>{
      for (final task in tasks)
        if (task.noteMarkdown != null && task.noteMarkdown!.isNotEmpty)
          ...NoteAttachments.referencedFiles(task.noteMarkdown!),
    };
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

    // 文字数据落库之后，再把旁挂的图片从公共目录读回来。
    // 单独一步、失败只当 0：图片没恢复不该让整次导入报错。
    final restore = await _restoreAttachments();

    return ImportResult(
      taskCount: taskCount,
      sessionCount: sessionCount,
      skipped: skipped,
      overwritten: overwrite,
      attachmentCount: restore.restored,
      expectedAttachmentCount: restore.expected,
    );
  }

  /// 从公共目录把笔记图片读回私有目录，并重建附件表。
  ///
  /// 备份 JSON 里只有 `![](attachments/xxx.jpg)` 这样的相对路径，图片本体
  /// 在公共目录的 `attachments/` 下。恢复时按「笔记里还引用着哪些图」筛一遍，
  /// 既能把图带回来，也不会把早已删掉的残图重新拷进来。
  ///
  /// 附件表不参与渲染（渲染直接认文件），但「N 张图」、体积统计、孤儿清理
  /// 都靠它，所以恢复后要按正文引用重建一遍。
  Future<({int restored, int expected})> _restoreAttachments() async {
    try {
      final dir = await _attachmentsDirectory();
      final tasks = await _db.select(_db.tasks).get();
      if (tasks.isEmpty) return (restored: 0, expected: 0);

      final referenced = <String>{
        for (final task in tasks)
          if (task.noteMarkdown != null && task.noteMarkdown!.isNotEmpty)
            ...NoteAttachments.referencedFiles(task.noteMarkdown!),
      };
      if (referenced.isEmpty) return (restored: 0, expected: 0);

      final restored = await NoteAttachmentBackup(_publicExporter).restoreInto(
        dir,
        only: referenced,
      );
      if (restored.files.isEmpty) {
        return (restored: 0, expected: referenced.length);
      }

      final seen = <String>{};
      final rows = <AttachmentsCompanion>[];
      for (final task in tasks) {
        final text = task.noteMarkdown;
        if (text == null || text.isEmpty) continue;
        for (final name in NoteAttachments.referencedFiles(text)) {
          final size = restored.files[name];
          if (size == null || !seen.add(name)) continue;
          rows.add(
            AttachmentsCompanion.insert(
              id: _attachmentId(name),
              taskId: task.id,
              fileName: name,
              byteSize: size,
              createdAt: DateTime.now(),
            ),
          );
        }
      }
      if (rows.isNotEmpty) {
        await _db.batch(
          (batch) => batch.insertAll(
            _db.attachments,
            rows,
            mode: InsertMode.insertOrReplace,
          ),
        );
      }
      return (restored: rows.length, expected: referenced.length);
    } catch (_) {
      return (restored: 0, expected: 0);
    }
  }

  /// 附件 id 就是文件名去掉扩展名（插入图片时就是这么生成的）。
  static String _attachmentId(String fileName) {
    final dot = fileName.lastIndexOf('.');
    return dot > 0 ? fileName.substring(0, dot) : fileName;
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
        'remindAt': t.remindAt?.toIso8601String(),
        'remindMode': t.remindMode,
        'priority': t.priority,
        'color': t.color,
        'tag': t.tag,
        'done': t.done,
        'deleted': t.deleted,
        'deletedAt': t.deletedAt?.toIso8601String(),
        'sortOrder': t.sortOrder,
        'priorityRank': t.priorityRank,
        'tagRank': t.tagRank,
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
      // 老备份里没有这个字段：null 就是「这条没有提醒」。
      remindAt: _dateIn(row['remindAt']),
      // 老备份没有这个字段：默认 0 = 通知栏提醒。
      remindMode: _intIn(row['remindMode'], 0).clamp(0, 1),
      priority: _intIn(row['priority'], 1).clamp(0, 2),
      // 老备份里没有这个字段：null 就是「没选颜色」，按优先级兜底。
      color: row['color'] == null ? null : _intIn(row['color'], 0),
      // 老备份没有这个字段：空就是「未分类」。
      tag: normalizeTag(row['tag'] == null ? null : _stringIn(row['tag'])),
      done: _boolIn(row['done'], false),
      deleted: _boolIn(row['deleted'], false),
      // 老备份里没有这个字段：回收站显示删除时间时会退回 updatedAt。
      deletedAt: _dateIn(row['deletedAt']),
      sortOrder: _doubleIn(row['sortOrder'], 0),
      // 老备份里没有这个字段：留空就是「这个优先级组还没拖过顺序」，
      // 组内继续按时间排。
      priorityRank: row['priorityRank'] == null
          ? null
          : _doubleIn(row['priorityRank'], 0),
      // 老备份没有这个字段：留空就是「这个标签组还没拖过顺序」。
      tagRank: row['tagRank'] == null ? null : _doubleIn(row['tagRank'], 0),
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
