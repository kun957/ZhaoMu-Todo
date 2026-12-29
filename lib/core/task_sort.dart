/// 待办列表的排序与分组。
///
/// 排序方式：时间 / 紧急程度 / 自定义；三种都只决定**未完成**任务的先后——
/// 已完成永远沉在列表最下面，这一点由列表组件负责，不随排序方式变化。
///
/// 分组方式是独立的一轴：不分组 / 按标签分组。按标签分组时，每个标签一组，
/// 组内继续用当前排序方式（时间、紧急程度，或者拖出来的自定义顺序）；
/// 没有标签的任务落在最后的「未分类」组。
///
/// 排序与分组都是**全局一份**（存在本地偏好里），首页、收件箱、全部待办共用。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show IconData, Icons;
import 'package:shared_preferences/shared_preferences.dart';

import '../data/database.dart';
import 'task_tag.dart';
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

/// 列表的分组方式（和排序方式各管一轴）。
enum TaskGrouping {
  /// 不分组：沿用原来的平铺 / 按日期 / 按优先级。
  none(label: '不分组'),

  /// 按标签分组：组内用当前排序方式；未分类固定最后。
  tag(label: '按标签分组');

  const TaskGrouping({required this.label});

  final String label;

  static TaskGrouping parse(String? raw) => values.firstWhere(
        (grouping) => grouping.name == raw,
        orElse: () => TaskGrouping.none,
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

/// 当前分组方式，读写本地偏好。
class TaskGroupingController extends StateNotifier<TaskGrouping> {
  TaskGroupingController(this._prefs)
      : super(TaskGrouping.parse(_prefs.getString(_key)));

  final SharedPreferences _prefs;

  static const String _key = 'task_grouping';

  Future<void> select(TaskGrouping grouping) async {
    if (state == grouping) return;
    state = grouping;
    await _prefs.setString(_key, grouping.name);
  }

  Future<void> toggleTag() => select(
        state == TaskGrouping.tag ? TaskGrouping.none : TaskGrouping.tag,
      );
}

/// 分组偏好。默认不分组——老用户升级上来看到的列表和以前完全一样。
final taskGroupingProvider =
    StateNotifierProvider<TaskGroupingController, TaskGrouping>(
  (ref) => TaskGroupingController(ref.watch(sharedPreferencesProvider)),
);

/// 用户手动拖出来的标签分组顺序（只存有名字的标签，未分类固定最后）。
///
/// 存的是标签名列表；已经不存在 / 被删掉的标签在合并时会被过滤掉。
class TaskTagOrderController extends StateNotifier<List<String>> {
  TaskTagOrderController(this._prefs)
      : super(_clean(_prefs.getStringList(_key) ?? const <String>[]));

  final SharedPreferences _prefs;

  static const String _key = 'task_tag_order';

  static List<String> _clean(Iterable<String> raw) {
    final out = <String>[];
    final seen = <String>{};
    for (final item in raw) {
      final tag = normalizeTag(item);
      if (tag != null && seen.add(tag)) out.add(tag);
    }
    return out;
  }

  static bool _same(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<void> save(List<String> order) async {
    final next = _clean(order);
    if (_same(next, state)) return;
    state = next;
    await _prefs.setStringList(_key, next);
  }

  /// 标签改名时同步改掉手动顺序里的名字，别让顺序丢失。
  Future<void> renameTag(String from, String to) async {
    final edited = [for (final tag in state) tag == from ? to : tag];
    await save(edited);
  }

  /// 标签被删掉时从手动顺序里移除。
  Future<void> removeTag(String tag) async {
    await save([for (final item in state) if (item != tag) item]);
  }
}

final taskTagOrderProvider =
    StateNotifierProvider<TaskTagOrderController, List<String>>(
  (ref) => TaskTagOrderController(ref.watch(sharedPreferencesProvider)),
);

/// 「未分类」这一组在折叠偏好里的标识。
///
/// 有名标签存成 `tag:<标签名>`，未分类没有名字、单独存一个词，
/// 这样就算真有标签叫「untagged」也不会和它撞在一起。
const String _untaggedKey = 'untagged';

/// 一个标签分组的折叠标识（存进偏好用）。
String tagCollapseKey(String? tag) {
  final normalized = normalizeTag(tag);
  return normalized == null ? _untaggedKey : 'tag:$normalized';
}

/// 被折叠起来的标签分组。
///
/// 用户暂时不想做某一组的事时，点组头把它收起来；组头留下标签名和条数，
/// 想看了再点开。和排序方式、分组方式、分组顺序一样**全局一份**，
/// 首页、收件箱、全部待办看到的是同一份折叠状态。
class TaskTagCollapseController extends StateNotifier<Set<String>> {
  TaskTagCollapseController(this._prefs)
      : super((_prefs.getStringList(_key) ?? const <String>[]).toSet());

  final SharedPreferences _prefs;

  /// 存的是 [tagCollapseKey] 的结果。
  static const String _key = 'task_tag_collapsed';

  /// 这个分组现在是不是收着的。
  bool isCollapsed(String? tag) => state.contains(tagCollapseKey(tag));

  /// 收起 / 展开一个分组。
  Future<void> toggle(String? tag) async {
    final key = tagCollapseKey(tag);
    final next = <String>{...state};
    if (!next.remove(key)) next.add(key);
    await _save(next);
  }

  /// 标签改名时把折叠记录跟着改过去，别让这一组悄悄变回展开。
  Future<void> renameTag(String from, String to) async {
    final fromKey = tagCollapseKey(from);
    if (!state.contains(fromKey)) return;
    await _save({...state}
      ..remove(fromKey)
      ..add(tagCollapseKey(to)));
  }

  /// 标签被删掉时把它的折叠记录清掉。
  Future<void> removeTag(String tag) async {
    final key = tagCollapseKey(tag);
    if (!state.contains(key)) return;
    await _save({...state}..remove(key));
  }

  Future<void> _save(Set<String> next) async {
    if (next.length == state.length && next.containsAll(state)) return;
    state = next;
    await _prefs.setStringList(_key, next.toList());
  }
}

/// 当前被折叠的标签分组。
final taskTagCollapsedProvider =
    StateNotifierProvider<TaskTagCollapseController, Set<String>>(
  (ref) => TaskTagCollapseController(ref.watch(sharedPreferencesProvider)),
);

/// 合并「从任务里归纳出的标签顺序」和「用户手动拖出来的顺序」。
///
/// 手动顺序里还存在的标签按手动顺序排；没排过的（新出现的）按归纳顺序
/// 接在后面。已经删掉的标签会被自动过滤。
List<String> mergeTagOrder(List<String> derived, List<String> manual) {
  final existing = derived.toSet();
  final out = <String>[];
  final seen = <String>{};
  for (final tag in manual) {
    if (existing.contains(tag) && seen.add(tag)) out.add(tag);
  }
  for (final tag in derived) {
    if (seen.add(tag)) out.add(tag);
  }
  return out;
}

/// 把「可见的一批标签分组」拖成 [after] 之后，合并回完整顺序 [full]。
///
/// 不在当前列表里的标签位置保持不变（比如首页只看到今天有任务的标签，
/// 拖动后别的标签不会被打乱）；新出现的标签追加在末尾。
List<String> mergeReorderedTagOrder(
  List<String> full,
  List<String> before,
  List<String> after,
) {
  final visible = before.toSet();
  final queue = [...after];
  final placed = <String>{};
  final out = <String>[];
  for (final tag in full) {
    if (visible.contains(tag)) {
      if (queue.isNotEmpty) {
        final next = queue.removeAt(0);
        if (placed.add(next)) out.add(next);
      }
    } else if (placed.add(tag)) {
      out.add(tag);
    }
  }
  for (final tag in queue) {
    if (placed.add(tag)) out.add(tag);
  }
  return out;
}

/// 按 [mode] 排好序的副本（不改动传入的列表）。
///
/// 已完成的任务也会按同一套规则排，列表组件再把它们整体挪到最后。
List<Task> sortedTasks(Iterable<Task> tasks, TaskSortMode mode) {
  final list = tasks.toList();
  list.sort((a, b) => _compare(a, b, mode));
  return list;
}

/// 标签组内按 [mode] 排序的副本。
///
/// 时间和紧急程度直接用全局比较器；自定义在标签组里有自己的一套手动顺序
/// （`tagRank`，没拖过时按截止日期/创建时间），不会把按天拖出来的顺序弄乱，
/// 也不会被它弄乱。
List<Task> sortedTasksInTagGroup(Iterable<Task> tasks, TaskSortMode mode) {
  final list = tasks.toList();
  if (mode != TaskSortMode.custom) {
    list.sort((a, b) => _compare(a, b, mode));
    return list;
  }
  list.sort((a, b) {
    final byRank = _compareRank(a.tagRank, b.tagRank);
    if (byRank != 0) return byRank;
    final byDue = _compareDue(a.dueAt, b.dueAt);
    if (byDue != 0) return byDue;
    final byCreated = a.createdAt.compareTo(b.createdAt);
    if (byCreated != 0) return byCreated;
    return a.id.compareTo(b.id);
  });
  return list;
}

/// 从一批任务里归纳出标签顺序：按标签首次出现（最早创建）的时间排，
/// 新标签自然排在后面；回收站里的任务不算。
List<String> tagOrderFromTasks(Iterable<Task> tasks) {
  final firstUse = <String, DateTime>{};
  for (final task in tasks) {
    if (task.deleted) continue;
    final tag = normalizeTag(task.tag);
    if (tag == null) continue;
    final seen = firstUse[tag];
    if (seen == null || task.createdAt.isBefore(seen)) {
      firstUse[tag] = task.createdAt;
    }
  }
  final tags = firstUse.keys.toList();
  tags.sort((a, b) {
    final byTime = firstUse[a]!.compareTo(firstUse[b]!);
    return byTime != 0 ? byTime : a.compareTo(b);
  });
  return tags;
}

/// 按标签分组后的一个组；[tag] 为 null 表示「未分类」。
class TaskTagGroup {
  const TaskTagGroup({required this.tag, required this.tasks});

  final String? tag;
  final List<Task> tasks;

  bool get untagged => tag == null;
}

/// 按单标签分组，组内按 [mode] 排好序；不做修改，返回新列表。
///
/// 组顺序优先按 [tagOrder]（标签首次使用顺序），没在里面的标签按名称排；
/// 「未分类」固定排在最后。空组不会出现。
List<TaskTagGroup> groupTasksByTag(
  Iterable<Task> tasks,
  TaskSortMode mode, {
  List<String> tagOrder = const <String>[],
}) {
  final grouped = <String, List<Task>>{};
  for (final task in tasks) {
    final tag = normalizeTag(task.tag) ?? '';
    grouped.putIfAbsent(tag, () => <Task>[]).add(task);
  }

  final rank = <String, int>{
    for (var i = 0; i < tagOrder.length; i++) tagOrder[i]: i,
  };
  final named = grouped.keys.where((tag) => tag.isNotEmpty).toList();
  named.sort((a, b) {
    final ra = rank[a];
    final rb = rank[b];
    if (ra != null && rb != null) return ra.compareTo(rb);
    if (ra != null) return -1;
    if (rb != null) return 1;
    return a.compareTo(b);
  });

  return <TaskTagGroup>[
    for (final tag in named)
      TaskTagGroup(tag: tag, tasks: sortedTasksInTagGroup(grouped[tag]!, mode)),
    if (grouped.containsKey(''))
      TaskTagGroup(
        tag: null,
        tasks: sortedTasksInTagGroup(grouped['']!, mode),
      ),
  ];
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
