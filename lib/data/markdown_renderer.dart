/// 把数据渲染成人类可读的 Markdown（数据视图）。
///
/// 定位：给「人」看的视图 —— App 内预览、分享、打印、贴到笔记软件里。
/// **不负责**数据备份与恢复：数据库迁移只认 `backup_service.dart` 导出的
/// `.json`。Markdown 里不含 UUID、更新时间戳、软删除墓碑、排序值等机器字段。
///
/// 渲染是纯函数，不碰数据库和文件系统，方便直接单测。
library;

import '../core/task_tag.dart';
import 'database.dart';

/// 一次展示覆盖的日期范围（按自然日，含首尾）。
///
/// 两端都可以为空：只给 [from] 表示「从这天起」，只给 [to] 表示「到这天为止」，
/// 都为空表示全部数据。
class MarkdownRange {
  const MarkdownRange({this.from, this.to});

  /// 不限制日期。
  const MarkdownRange.all()
      : from = null,
        to = null;

  /// 只有一天（当天 00:00 起到当天结束）。
  MarkdownRange.day(DateTime day) : this(from: day, to: day);

  final DateTime? from;
  final DateTime? to;

  bool get isAll => from == null && to == null;

  /// 范围起始那天的 00:00。
  DateTime? get startDay =>
      from == null ? null : DateTime(from!.year, from!.month, from!.day);

  /// 范围结束那天的 00:00（按「天」比较，包含这一天）。
  DateTime? get endDay =>
      to == null ? null : DateTime(to!.year, to!.month, to!.day);

  /// 是否为同一天。
  bool get isSingleDay {
    final start = startDay;
    final end = endDay;
    return start != null && end != null && start == end;
  }

  /// [value] 所在的自然日是否落在范围内。null 只在「全部」里算命中。
  bool contains(DateTime? value) {
    if (isAll) return true;
    if (value == null) return false;
    final day = DateTime(value.year, value.month, value.day);
    final start = startDay;
    final end = endDay;
    if (start != null && day.isBefore(start)) return false;
    if (end != null && day.isAfter(end)) return false;
    return true;
  }

  /// 范围的短标签：`2026-11-17 周一` / `2026-11-10 ~ 2026-11-16` / `全部数据`。
  String get label {
    if (isAll) return '全部数据';
    final start = startDay;
    final end = endDay;
    if (start != null && end != null && start == end) {
      return '${_formatDate(start)} ${_weekdayNames[start.weekday - 1]}';
    }
    final left = start == null ? '最早' : _formatDate(start);
    final right = end == null ? '最新' : _formatDate(end);
    return '$left ~ $right';
  }

  @override
  bool operator ==(Object other) =>
      other is MarkdownRange && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

/// 数据视图的标签筛选：全部标签 / 某个标签 / 未分类。
///
/// 和 [MarkdownRange] 一样是不可变的值对象，传进渲染函数后由纯函数自己筛，
/// 复制和另存为拿到的就是同一份筛选结果。
class MarkdownTagFilter {
  const MarkdownTagFilter.all()
      : _all = true,
        tag = null;

  const MarkdownTagFilter.tag(String this.tag) : _all = false;

  const MarkdownTagFilter.untagged()
      : _all = false,
        tag = null;

  final bool _all;

  /// 选中的标签名；为 null 且非 [isAll] 时表示「未分类」。
  final String? tag;

  bool get isAll => _all;

  bool get isUntagged => !_all && tag == null;

  /// 芯片和提示里显示的名字。
  String get label => _all ? '全部标签' : (tag ?? '未分类');

  /// 导出文档头部引用里的筛选说明；没筛选时为 null，不加任何字。
  String? get headerLabel {
    if (_all) return null;
    return isUntagged ? '未分类' : '标签：$tag';
  }

  bool matchesTag(String? raw) {
    if (_all) return true;
    final value = normalizeTag(raw);
    if (isUntagged) return value == null;
    return sameTag(value, tag);
  }

  @override
  bool operator ==(Object other) =>
      other is MarkdownTagFilter && other._all == _all && other.tag == tag;

  @override
  int get hashCode => Object.hash(_all, tag);
}

/// 优先级 → 中文标签。
String _priorityLabel(int priority) {
  switch (priority) {
    case 2:
      return '高';
    case 0:
      return '低';
    default:
      return '中';
  }
}

const List<String> _weekdayNames = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

String _formatDate(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

String _formatDateTime(DateTime d) =>
    '${_formatDate(d)} ${_two(d.hour)}:${_two(d.minute)}';

String _two(int v) => v.toString().padLeft(2, '0');

/// 正文里出现的方括号会被当成链接语法，转义掉保证渲染正确。
String _escapeInline(String text) =>
    text.replaceAll('[', r'\[').replaceAll(']', r'\]');

/// 专注时长的口语化写法：1500 秒 → 「25 分钟」，5400 秒 → 「1 小时 30 分钟」。
String _formatDuration(int seconds) {
  if (seconds <= 0) return '0 分钟';
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  if (hours > 0 && minutes > 0) return '$hours 小时 $minutes 分钟';
  if (hours > 0) return '$hours 小时';
  if (minutes > 0) return '$minutes 分钟';
  return '$seconds 秒';
}

/// 任务在范围内是否要展示。
///
/// 有日期范围时：安排日期落在范围内，或者（已完成且）完成日期落在范围内。
/// 「全部」时所有未删除任务都展示，包括没有日期的收集箱任务。
bool _taskInRange(Task task, MarkdownRange range) {
  if (task.deleted) return false;
  if (range.isAll) return true;
  if (range.contains(task.dueAt)) return true;
  return task.done && range.contains(task.completedAt);
}

/// 专注记录在范围内是否要展示（按开始时间）。
bool _sessionInRange(FocusSession session, MarkdownRange range) =>
    !session.deleted && range.contains(session.startedAt);

/// 专注记录是否命中标签筛选：跟着它关联的任务标签走。
///
/// 没关联任务（从专注页直接开始）或任务已删除的记录不算任何标签的，
/// 选中某个标签或「未分类」时都不出现。
bool _sessionMatchesTag(
  FocusSession session,
  MarkdownTagFilter filter,
  Map<String, String?> tagByTaskId,
) {
  if (filter.isAll) return true;
  final taskId = session.taskId;
  if (taskId == null || !tagByTaskId.containsKey(taskId)) return false;
  return filter.matchesTag(tagByTaskId[taskId]);
}

/// 汇总一次渲染需要的统计。
class _Summary {
  _Summary(List<Task> tasks, List<FocusSession> sessions, DateTime now)
      : total = tasks.length,
        done = tasks.where((t) => t.done).length,
        inbox = tasks.where((t) => !t.done && t.dueAt == null).length,
        overdue = tasks.where(
          (t) {
            if (t.done || t.dueAt == null) return false;
            final due = DateTime(t.dueAt!.year, t.dueAt!.month, t.dueAt!.day);
            final todayStart = DateTime(now.year, now.month, now.day);
            return due.isBefore(todayStart);
          },
        ).length,
        focusSessions = sessions.where((s) => s.completed).length,
        focusSeconds = sessions
            .where((s) => s.completed)
            .fold<int>(0, (sum, s) => sum + s.durationSeconds);

  final int total;
  final int done;
  final int inbox;
  final int overdue;
  final int focusSessions;
  final int focusSeconds;

  int get open => total - done;
}

/// 渲染任务清单。
///
/// [tasks] 传未删除的全部任务；[includeCompleted] 控制是否带上已完成任务；
/// [range] 控制只展示哪段时间的任务（默认全部）。
///
/// 未完成任务按「有日期在前、日期升序、同日按手动顺序」排；已完成沉底按完成时间倒序。
String renderTasksMarkdown(
  List<Task> tasks, {
  bool includeCompleted = false,
  MarkdownRange range = const MarkdownRange.all(),
  DateTime? now,
  int headingLevel = 1,
}) {
  final clock = now ?? DateTime.now();
  final live = [
    for (final task in tasks)
      if (_taskInRange(task, range)) task,
  ];
  final h = '#' * headingLevel;
  final h2 = '#' * (headingLevel + 1);

  final open = live.where((t) => !t.done).toList()
    ..sort((a, b) {
      final ad = a.dueAt;
      final bd = b.dueAt;
      if (ad == null && bd == null) return a.sortOrder.compareTo(b.sortOrder);
      if (ad == null) return 1;
      if (bd == null) return -1;
      final cmp = ad.compareTo(bd);
      return cmp != 0 ? cmp : a.sortOrder.compareTo(b.sortOrder);
    });

  final inbox = open.where((t) => t.dueAt == null).toList();
  final scheduled = open.where((t) => t.dueAt != null).toList();

  final completed = includeCompleted
      ? (live.where((t) => t.done).toList()
        ..sort((a, b) {
          final ac = a.completedAt ?? a.updatedAt;
          final bc = b.completedAt ?? b.updatedAt;
          return bc.compareTo(ac);
        }))
      : <Task>[];

  final today = DateTime(clock.year, clock.month, clock.day);

  final buffer = StringBuffer();
  buffer.writeln('$h 任务清单');
  buffer.writeln();
  buffer.writeln('> ${range.isAll ? '全部' : range.label}'
      ' · 共 ${open.length} 条待办'
      '${includeCompleted ? '、${completed.length} 条已完成' : ''}');
  buffer.writeln();

  // ---- 已安排日期 ----
  if (scheduled.isNotEmpty) {
    // 各日期本身就是 h2 起的分组标题，不再套一层「按日期安排」
    buffer.writeln();

    // 按日期分组
    final groups = <String, List<Task>>{};
    final order = <String>[];
    for (final task in scheduled) {
      final due = task.dueAt!;
      final key = _formatDate(due);
      if (!groups.containsKey(key)) order.add(key);
      groups.putIfAbsent(key, () => <Task>[]).add(task);
    }

    for (final key in order) {
      final day = groups[key]!.first.dueAt!;
      final dayStart = DateTime(day.year, day.month, day.day);
      final relative = _relativeDay(dayStart, today);
      buffer.writeln(
        '$h2 $key ${_weekdayNames[day.weekday - 1]}$relative',
      );
      buffer.writeln();
      for (final task in groups[key]!) {
        buffer.writeln(_taskLine(task));
      }
      buffer.writeln();
    }
  }

  // ---- 收集箱 ----
  //
  // 收集箱里的任务没有日期，不属于任何一天：只在「全部数据」里出现，
  // 指定日期查看时不该跑进来。
  if (range.isAll && inbox.isNotEmpty) {
    buffer.writeln('$h2 收集箱（未安排日期）');
    buffer.writeln();
    for (final task in inbox) {
      buffer.writeln(_taskLine(task));
    }
    buffer.writeln();
  }

  // ---- 已完成 ----
  //
  // 按完成日分组：一天一个三级标题，条目只留具体时刻。跨好几天时
  // 「完成于 2026-11-19」在每条后面重复一遍，混在一起分不清哪天干了什么。
  if (completed.isNotEmpty) {
    buffer.writeln('$h2 已完成');
    buffer.writeln();

    final h3 = '#' * (headingLevel + 2);
    final byDay = <String, List<Task>>{};
    final order = <String>[];
    final undated = <Task>[];
    for (final task in completed) {
      final when = task.completedAt;
      if (when == null) {
        undated.add(task);
        continue;
      }
      final key = _formatDate(when);
      if (!byDay.containsKey(key)) order.add(key);
      byDay.putIfAbsent(key, () => <Task>[]).add(task);
    }

    for (final key in order) {
      final when = byDay[key]!.first.completedAt!;
      final dayStart = DateTime(when.year, when.month, when.day);
      buffer.writeln(
        '$h3 $key ${_weekdayNames[when.weekday - 1]}'
        '${_relativeDoneDay(dayStart, today)}',
      );
      buffer.writeln();
      for (final task in byDay[key]!) {
        buffer.writeln(_completedLine(task));
      }
      buffer.writeln();
    }

    // 老数据或异常情况下可能没有完成时间：单独归一组，不给它编日期
    if (undated.isNotEmpty) {
      buffer.writeln('$h3 未记录完成时间');
      buffer.writeln();
      for (final task in undated) {
        buffer.writeln(_completedLine(task));
      }
      buffer.writeln();
    }
  }

  if (open.isEmpty && completed.isEmpty) {
    buffer.writeln(range.isAll ? '*（还没有任何任务）*' : '*（这段时间没有任务）*');
    buffer.writeln();
  }

  return _tidy(buffer.toString());
}

/// 收尾清理：去掉行尾空格、把连续空行压成一个、末尾只留一个换行。
String _tidy(String markdown) {
  final lines = markdown
      .split('\n')
      .map((line) => line.replaceAll(RegExp(r'[ \t]+$'), ''))
      .toList();
  final out = <String>[];
  for (final line in lines) {
    if (line.isEmpty && out.isNotEmpty && out.last.isEmpty) continue;
    out.add(line);
  }
  while (out.isNotEmpty && out.last.isEmpty) {
    out.removeLast();
  }
  return '${out.join('\n')}\n';
}

/// 单条任务的 Markdown 行：`- [ ] **标题** · `高` · 重复：每天`
String _taskLine(Task task) {
  final parts = <String>[];
  final tag = task.tag?.trim() ?? '';
  if (tag.isNotEmpty) {
    parts.add('标签：$tag');
  }
  if (task.priority != 1) {
    parts.add('优先级 ${_priorityLabel(task.priority)}');
  }
  if (task.recurrence.isNotEmpty) {
    parts.add('重复：${_recurrenceLabel(task.recurrence)}');
  }
  final suffix = parts.isEmpty ? '' : ' · ${parts.join(' · ')}';
  final title = _escapeInline(task.title);
  return '- [${task.done ? 'x' : ' '}] $title$suffix';
}

/// 单条已完成任务的 Markdown 行：`- [x] 标题 · 16:30`。
///
/// 日期写在上面的分组标题里，这里只补具体时刻（同一天内的先后顺序）。
String _completedLine(Task task) {
  final when = task.completedAt;
  final suffix =
      when == null ? '' : ' · ${_two(when.hour)}:${_two(when.minute)}';
  return '- [x] ${_escapeInline(task.title)}$suffix';
}

/// 已完成分组标题里的相对日期：只标「今天 / 昨天」。
///
/// 不能复用 [_relativeDay]：那是给待办排期用的，历史日期会算成「逾期 N 天」，
/// 挂在一条已经做完的事上读起来像还没做。
String _relativeDoneDay(DateTime day, DateTime today) {
  final diff = day.difference(today).inDays;
  if (diff == 0) return ' · 今天';
  if (diff == -1) return ' · 昨天';
  return '';
}

String _relativeDay(DateTime day, DateTime today) {
  final diff = day.difference(today).inDays;
  if (diff == 0) return ' · 今天';
  if (diff == 1) return ' · 明天';
  if (diff == -1) return ' · 昨天';
  if (diff < 0) return ' · 逾期 ${-diff} 天';
  return '';
}

/// 把数据库里存的规则串翻译成人话（不依赖 RecurrenceRule，避免循环导入）。
String _recurrenceLabel(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return '不重复';
  if (value == 'daily') return '每天';
  if (value == 'weekdays') return '工作日';
  if (value == 'weekly') return '每周';
  if (value.startsWith('weekly:')) {
    final days = value
        .substring('weekly:'.length)
        .split(',')
        .map((e) => int.tryParse(e.trim()))
        .whereType<int>()
        .where((d) => d >= 1 && d <= 7)
        .toList();
    if (days.isEmpty) return '每周';
    const names = ['一', '二', '三', '四', '五', '六', '日'];
    return '每周${days.map((d) => names[d - 1]).join('、')}';
  }
  if (value.startsWith('monthly:')) {
    final day = int.tryParse(value.substring('monthly:'.length));
    return day == null ? '每月' : '每月 $day 日';
  }
  return value;
}

/// 渲染专注记录与统计。
String renderFocusMarkdown(
  List<FocusSession> sessions, {
  bool includeSessions = false,
  MarkdownRange range = const MarkdownRange.all(),
  DateTime? now,
  int headingLevel = 1,
  bool showTimestamp = true,
}) {
  final clock = now ?? DateTime.now();
  final h = '#' * headingLevel;
  final h2 = '#' * (headingLevel + 1);
  final live = [
    for (final session in sessions)
      if (_sessionInRange(session, range)) session,
  ];
  final completed = live.where((s) => s.completed).toList()
    ..sort((a, b) => b.startedAt.compareTo(a.startedAt));

  final totalSeconds =
      completed.fold<int>(0, (sum, s) => sum + s.durationSeconds);

  final buffer = StringBuffer();
  buffer.writeln('$h 专注记录');
  buffer.writeln();
  if (showTimestamp) {
    buffer.writeln('> 生成于 ${_formatDateTime(clock)}');
    buffer.writeln();
  }

  // ---- 按天汇总 ----
  final byDay = <String, ({int count, int seconds})>{};
  for (final session in completed) {
    final key = _formatDate(session.startedAt);
    final prev = byDay[key] ?? (count: 0, seconds: 0);
    byDay[key] = (
      count: prev.count + 1,
      seconds: prev.seconds + session.durationSeconds
    );
  }
  final days = byDay.keys.toList()..sort((a, b) => b.compareTo(a));

  buffer.writeln('$h2 汇总');
  buffer.writeln();
  buffer.writeln('| 项目 | 数值 |');
  buffer.writeln('| --- | --- |');
  buffer.writeln('| 总番茄数 | ${completed.length} 个 |');
  buffer.writeln('| 总专注时长 | ${_formatDuration(totalSeconds)} |');
  buffer.writeln('| 有记录的天数 | ${days.length} 天 |');
  if (days.isNotEmpty) {
    final best = days.reduce(
      (a, b) => byDay[a]!.seconds >= byDay[b]!.seconds ? a : b,
    );
    buffer.writeln(
      '| 单日最长 | ${_formatDate(_parseDay(best))}'
      '（${_formatDuration(byDay[best]!.seconds)}） |',
    );
  }
  buffer.writeln();

  if (days.isEmpty) {
    buffer.writeln('*（还没有专注记录）*');
    buffer.writeln();
    return _tidy(buffer.toString());
  }

  // ---- 按天明细 ----
  buffer.writeln('$h2 每日明细');
  buffer.writeln();
  buffer.writeln('| 日期 | 番茄数 | 专注时长 |');
  buffer.writeln('| --- | ---: | --- |');
  for (final key in days) {
    final entry = byDay[key]!;
    buffer.writeln(
      '| $key | ${entry.count} | ${_formatDuration(entry.seconds)} |',
    );
  }
  buffer.writeln();

  // ---- 逐条记录 ----
  if (includeSessions) {
    buffer.writeln('$h2 全部记录');
    buffer.writeln();
    buffer.writeln('| 开始时间 | 结束时间 | 时长 | 状态 |');
    buffer.writeln('| --- | --- | --- | --- |');
    for (final session in completed) {
      buffer.writeln(
        '| ${_formatDateTime(session.startedAt)} '
        '| ${_formatDateTime(session.endedAt)} '
        '| ${_formatDuration(session.durationSeconds)} '
        '| ${session.completed ? '完成' : '中断'} |',
      );
    }
    buffer.writeln();
  }

  return _tidy(buffer.toString());
}

/// 从 `yyyy-MM-dd` 还原日期，供格式化用。
DateTime _parseDay(String key) {
  final parts = key.split('-');
  if (parts.length != 3) return DateTime(2000);
  return DateTime(
    int.tryParse(parts[0]) ?? 2000,
    int.tryParse(parts[1]) ?? 1,
    int.tryParse(parts[2]) ?? 1,
  );
}

/// 一次展示的完整 Markdown（总览 + 任务 + 专注）。
///
/// [range] 指定展示哪段时间：默认全部；给某一天就是「那天的清单」。
/// [includeCompleted] 决定任务部分是否带上已完成项，
/// [includeSessions] 决定专注部分是否列出逐条明细。
/// [showHeader] 为 false 时省掉文档大标题与「生成于」引用：App 预览里
/// 这两行和页面顶部重复，白占一屏开头；导出的 `.md` 仍然要带上。
String renderDataMarkdown(
  List<Task> tasks,
  List<FocusSession> sessions, {
  MarkdownRange range = const MarkdownRange.all(),
  MarkdownTagFilter tagFilter = const MarkdownTagFilter.all(),
  bool includeCompleted = true,
  bool includeSessions = false,
  bool showHeader = true,
  DateTime? now,
}) {
  final clock = now ?? DateTime.now();
  final tagByTaskId = <String, String?>{
    for (final task in tasks)
      if (!task.deleted) task.id: normalizeTag(task.tag),
  };
  final liveTasks = [
    for (final task in tasks)
      if (_taskInRange(task, range) && tagFilter.matchesTag(task.tag)) task,
  ];
  final liveSessions = [
    for (final session in sessions)
      if (_sessionInRange(session, range) &&
          _sessionMatchesTag(session, tagFilter, tagByTaskId))
        session,
  ];
  final summary = _Summary(liveTasks, liveSessions, clock);

  final buffer = StringBuffer();
  if (showHeader) {
    buffer.writeln('# 朝暮Todo 数据视图');
    buffer.writeln();
    final filterNote = tagFilter.headerLabel;
    buffer.writeln(
      '> ${range.label}${filterNote == null ? '' : ' · $filterNote'}'
      ' · 生成于 ${_formatDateTime(clock)}',
    );
    buffer.writeln();
  }
  buffer.writeln('| 项目 | 数量 |');
  buffer.writeln('| --- | ---: |');
  buffer.writeln('| 待办（未完成） | ${summary.open} |');
  buffer.writeln('| 已完成 | ${summary.done} |');
  buffer.writeln('| 收集箱 | ${summary.inbox} |');
  buffer.writeln('| 逾期 | ${summary.overdue} |');
  buffer.writeln('| 番茄数 | ${summary.focusSessions} |');
  buffer.writeln('| 专注时长 | ${_formatDuration(summary.focusSeconds)} |');
  buffer.writeln();

  // 子章节从二级标题开始，嵌在总览下面
  buffer.writeln(
    renderTasksMarkdown(
      liveTasks,
      includeCompleted: includeCompleted,
      range: range,
      now: clock,
      headingLevel: 2,
    ),
  );
  buffer.writeln('---');
  buffer.writeln();
  buffer.writeln(
    renderFocusMarkdown(
      liveSessions,
      includeSessions: includeSessions,
      range: range,
      now: clock,
      headingLevel: 2,
      showTimestamp: false,
    ),
  );

  return _tidy(buffer.toString());
}

/// 一条任务的笔记导出成可存档的 Markdown。
///
/// 正文原样保留：标题、清单、图片引用都不动，只在前面补一行任务元信息，
/// 末尾不再追加别的内容。图片是 `attachments/<文件名>` 相对路径，只在 App
/// 的私有目录里有效——导出后的 `.md` 拿不到图片，页面上会另外提示。
///
/// [markdown] 不传时用任务里已存的内容；编辑区里还没落库的改动可以直接传进来，
/// 保证导出的就是眼下看到的那份。
String renderTaskNoteMarkdown(
  Task task, {
  String? markdown,
  DateTime? now,
}) {
  final clock = now ?? DateTime.now();
  final body = (markdown ?? task.noteMarkdown ?? '').trim();

  final buffer = StringBuffer();
  buffer.writeln('# ${task.title.replaceAll('\n', ' ')}');
  buffer.writeln();
  buffer.writeln('> ${noteMetaLine(task, clock)}');
  buffer.writeln();
  if (body.isNotEmpty) {
    buffer.writeln(body);
    buffer.writeln();
  }
  return _tidy(buffer.toString());
}

/// 笔记头部的任务信息：安排日期、优先级、完成状态、导出时间。
///
/// Markdown 导出和 PDF 导出共用这一份，免得两边写的日期/状态对不上。
String noteMetaLine(Task task, DateTime clock) {
  final parts = <String>[
    if (task.dueAt != null) '安排 ${_formatDate(task.dueAt!)}',
    if ((task.tag ?? '').isNotEmpty) '标签 ${task.tag}',
    '优先级 ${_priorityLabel(task.priority)}',
    task.done ? '已完成' : '未完成',
    if (task.done && task.completedAt != null)
      '完成于 ${_formatDate(task.completedAt!)}',
    '导出于 ${_formatDateTime(clock)}',
  ];
  return parts.join(' · ');
}

