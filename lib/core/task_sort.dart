/// 待办列表的排序方式：时间 / 紧急程度 / 自定义。
///
/// 三种排序都只决定**未完成**任务的先后 —— 已完成永远沉在列表最下面，
/// 这一点由列表组件负责，不随排序方式变化。
///
/// 排序方式是**全局一份**（存在本地偏好里），首页、收件箱、全部待办共用：
/// 在一个页面切成「按紧急程度」，切到另一个页面还是同一套顺序，
/// 不会出现「首页按紧急、收件箱按时间」这种前后不一致。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show IconData, Icons;
import 'package:shared_preferences/shared_preferences.dart';

import '../data/database.dart';
import 'theme_controller.dart';

/// 列表排序方式。
enum TaskSortMode {
  /// 截止日期近的在前；同一天里先建的在前。
  ///
  /// 任务的日期只精确到「天」，所以按时间排在看单日的时候（首页）会退化成
  /// 「先加的在前」；在全部待办里才是真正的「先到期的在前面」。
  dueDate(label: '时间', hint: '先到期的在前，同一天先加的在前'),

  /// 高优先级在前；同一优先级里默认按时间，拖过之后按拖出来的顺序。
  priority(label: '紧急程度', hint: '高优先级在前，同组按时间；组内可拖动'),

  /// 长按拖拽出来的顺序（沿用原有的 sortOrder）。
  custom(label: '自定义', hint: '长按任务拖动，按自己的顺序排');

  const TaskSortMode({required this.label, required this.hint});

  /// 菜单、提示条里显示的名字。
  final String label;

  /// 菜单里的一句话说明，告诉用户这个排序到底怎么排。
  final String hint;

  /// 只有这一种排序下允许拖拽，别的排序下拖动会和自动排序打架。
  bool get manual => this == TaskSortMode.custom;

  /// 解析偏好里存的字符串，认不出来（老版本、手改坏了）就回到自定义。
  static TaskSortMode parse(String? raw) => values.firstWhere(
        (mode) => mode.name == raw,
        orElse: () => TaskSortMode.custom,
      );
}

/// 排序方式对应的图标：时间用「钟」、紧急程度用「旗」，自定义用上下箭头
/// 表示「顺序可以自己调」。
///
/// 列表页右上角的排序按钮和桌面悬浮小窗的排序胶囊共用这一个映射，
/// 同一个排序方式在哪儿都是同一个图标，不用两处各维护一份。
IconData taskSortModeIcon(TaskSortMode mode) {
  switch (mode) {
    case TaskSortMode.dueDate:
      return Icons.schedule;
    case TaskSortMode.priority:
      return Icons.flag_outlined;
    case TaskSortMode.custom:
      return Icons.swap_vert;
  }
}

/// 当前排序方式，读写本地偏好。
class TaskSortController extends StateNotifier<TaskSortMode> {
  TaskSortController(this._prefs)
      : super(TaskSortMode.parse(_prefs.getString(_key)));

  final SharedPreferences _prefs;

  /// 存的是枚举名（`dueDate` / `priority` / `custom`），改枚举名会让偏好失效。
  static const String _key = 'task_sort_mode';

  Future<void> select(TaskSortMode mode) async {
    if (state == mode) return;
    state = mode;
    await _prefs.setString(_key, mode.name);
  }
}

/// 排序偏好。默认「自定义」——老用户升级上来看到的顺序和以前完全一样。
final taskSortProvider =
    StateNotifierProvider<TaskSortController, TaskSortMode>(
  (ref) => TaskSortController(ref.watch(sharedPreferencesProvider)),
);

/// 按 [mode] 排好序的副本（不改动传入的列表）。
///
/// 已完成的任务也会按同一套规则排，列表组件再把它们整体挪到最后。
List<Task> sortedTasks(Iterable<Task> tasks, TaskSortMode mode) {
  final list = tasks.toList();
  list.sort((a, b) => _compare(a, b, mode));
  return list;
}

int _compare(Task a, Task b, TaskSortMode mode) {
  switch (mode) {
    case TaskSortMode.priority:
      final byPriority = b.priority.compareTo(a.priority);
      if (byPriority != 0) return byPriority;
      final byRank = _compareRank(a.priorityRank, b.priorityRank);
      if (byRank != 0) return byRank;
      final byDue = _compareDue(a.dueAt, b.dueAt);
      if (byDue != 0) return byDue;
      final byCreated = a.createdAt.compareTo(b.createdAt);
      if (byCreated != 0) return byCreated;
      return a.id.compareTo(b.id);
    case TaskSortMode.dueDate:
      final byDue = _compareDue(a.dueAt, b.dueAt);
      if (byDue != 0) return byDue;
      final byCreated = a.createdAt.compareTo(b.createdAt);
      if (byCreated != 0) return byCreated;
      return _compareManual(a, b);
    case TaskSortMode.custom:
      return _compareManual(a, b);
  }
}

/// 同一优先级组内的手动顺序。没拖过的（null）排在拖过的后面，
/// 它们之间继续按时间走——对应「新加进一个已经拖过的组」的情况：
/// 新任务会拿到一个按时间算好的位置，所以正常情况下不会走到这条分支。
int _compareRank(double? a, double? b) {
  if (a == null && b == null) return 0;
  if (a == null) return 1;
  if (b == null) return -1;
  return a.compareTo(b);
}

/// 日期升序，**没有日期的排在最后**（收件箱里的任务不该插在今天的待办中间）。
int _compareDue(DateTime? a, DateTime? b) {
  if (a == null && b == null) return 0;
  if (a == null) return 1;
  if (b == null) return -1;
  return a.compareTo(b);
}

/// 手动顺序。sortOrder 相同时用创建时间、最后用 id 兜底，保证顺序稳定，
/// 列表不会因为两次排序的起点不同而随机抖动。
int _compareManual(Task a, Task b) {
  final byOrder = a.sortOrder.compareTo(b.sortOrder);
  if (byOrder != 0) return byOrder;
  final byCreated = a.createdAt.compareTo(b.createdAt);
  if (byCreated != 0) return byCreated;
  return a.id.compareTo(b.id);
}
