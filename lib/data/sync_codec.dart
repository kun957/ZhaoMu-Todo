import '../core/task_tag.dart';
import 'database.dart';

/// 同步行的编解码。
///
/// 云端存的就是「一整行的 JSON」（`payload` 字段），字段名刻意和
/// `backup_service.dart` 里的备份格式保持一致 —— 同一份任务在备份文件、
/// 同步载荷里长得一样，排查问题时不用在两套字段之间来回对照。
///
/// 和备份不同的是每行多一个 `rev`（HLC 版本戳），它是冲突裁决的依据，
/// 只用于同步，不写进备份文件。
///
/// 读取一律容错：未知字段忽略、缺失字段给默认值、脏数据不抛异常。
/// 云端的数据可能来自旧版本 App，一行坏数据不能让整次同步失败。
abstract final class SyncCodec {
  /// 任务行 → JSON。
  static Map<String, dynamic> taskToJson(Task task, {String rev = ''}) =>
      <String, dynamic>{
        'id': task.id,
        'title': task.title,
        'notes': task.notes,
        'noteMarkdown': task.noteMarkdown,
        'dueAt': task.dueAt?.toIso8601String(),
        'remindAt': task.remindAt?.toIso8601String(),
        'remindMode': task.remindMode,
        'priority': task.priority,
        'color': task.color,
        'tag': task.tag,
        'done': task.done,
        'deleted': task.deleted,
        'deletedAt': task.deletedAt?.toIso8601String(),
        'sortOrder': task.sortOrder,
        'priorityRank': task.priorityRank,
        'tagRank': task.tagRank,
        'createdAt': task.createdAt.toIso8601String(),
        'updatedAt': task.updatedAt.toIso8601String(),
        'completedAt': task.completedAt?.toIso8601String(),
        'recurrence': task.recurrence,
        'rev': rev,
      };

  /// 专注记录行 → JSON。
  static Map<String, dynamic> sessionToJson(
    FocusSession session, {
    String rev = '',
  }) =>
      <String, dynamic>{
        'id': session.id,
        'taskId': session.taskId,
        'startedAt': session.startedAt.toIso8601String(),
        'endedAt': session.endedAt.toIso8601String(),
        'durationSeconds': session.durationSeconds,
        'completed': session.completed,
        'deleted': session.deleted,
        'updatedAt': session.updatedAt.toIso8601String(),
        'rev': rev,
      };

  /// JSON → 任务行。[fallbackRev] 用于对端没带版本戳的老数据。
  static Task taskFromJson(Map<String, dynamic> row, {String fallbackRev = ''}) {
    final now = DateTime.now();
    final createdAt = _date(row['createdAt'], fallback: now) ?? now;
    final id = _string(row['id']);
    final title = _string(row['title']).trim();
    final note = _string(row['noteMarkdown']).trim();
    return Task(
      id: id.isEmpty
          ? 'remote-${createdAt.microsecondsSinceEpoch}'
          : id,
      title: title.isEmpty
          ? '(无标题)'
          : (title.length > 300 ? title.substring(0, 300) : title),
      notes: _string(row['notes']),
      noteMarkdown: note.isEmpty ? null : note,
      dueAt: _date(row['dueAt']),
      // 老数据没有这个字段：null 就是「这条没有提醒」。
      remindAt: _date(row['remindAt']),
      // 老数据没有这个字段：默认 0 = 通知栏提醒。
      remindMode: _int(row['remindMode'], 0).clamp(0, 1),
      priority: _int(row['priority'], 1).clamp(0, 2),
      color: _intOrNull(row['color']),
      // 老数据没有这个字段：空就是「未分类」。
      tag: normalizeTag(_string(row['tag'])),
      done: _bool(row['done'], false),
      deleted: _bool(row['deleted'], false),
      deletedAt: _date(row['deletedAt']),
      sortOrder: _double(row['sortOrder'], 0),
      priorityRank:
          row['priorityRank'] == null ? null : _double(row['priorityRank'], 0),
      tagRank: row['tagRank'] == null ? null : _double(row['tagRank'], 0),
      createdAt: createdAt,
      updatedAt: _date(row['updatedAt'], fallback: createdAt) ?? createdAt,
      completedAt: _date(row['completedAt']),
      recurrence: _string(row['recurrence']),
    );
  }

  /// JSON → 专注记录行。
  static FocusSession sessionFromJson(
    Map<String, dynamic> row, {
    String fallbackRev = '',
  }) {
    final now = DateTime.now();
    final startedAt = _date(row['startedAt'], fallback: now) ?? now;
    final id = _string(row['id']);
    return FocusSession(
      id: id.isEmpty ? 'remote-${startedAt.microsecondsSinceEpoch}' : id,
      taskId: row['taskId'] == null ? null : _string(row['taskId']),
      startedAt: startedAt,
      endedAt: _date(row['endedAt'], fallback: startedAt) ?? startedAt,
      durationSeconds: _int(row['durationSeconds'], 0),
      completed: _bool(row['completed'], true),
      deleted: _bool(row['deleted'], false),
      updatedAt: _date(row['updatedAt'], fallback: startedAt) ?? startedAt,
    );
  }

  /// payload 里自带的 rev 优先；没有就用调用方给的（通常是服务端那一行的 rev）。
  static String revOf(Map<String, dynamic> row, String fallback) {
    final embedded = _string(row['rev']).trim();
    return embedded.isNotEmpty ? embedded : fallback;
  }

  static DateTime? _date(Object? value, {DateTime? fallback}) {
    if (value == null) return fallback;
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    final text = value.toString().trim();
    if (text.isEmpty) return fallback;
    final parsed = DateTime.tryParse(text) ??
        DateTime.tryParse(text.replaceFirst(' ', 'T'));
    return parsed ?? fallback;
  }

  static int _int(Object? value, int fallback) {
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) return int.tryParse(value) ?? fallback;
    return fallback;
  }

  /// 「没有这个值」和「值是 0」要分开：标记色没选时是 null，不是 0。
  static int? _intOrNull(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  static double _double(Object? value, double fallback) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? fallback;
    return fallback;
  }

  static bool _bool(Object? value, bool fallback) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final lower = value.toLowerCase();
      if (lower == 'true' || lower == '1') return true;
      if (lower == 'false' || lower == '0') return false;
    }
    return fallback;
  }

  static String _string(Object? value, [String fallback = '']) =>
      value == null ? fallback : value.toString();
}
