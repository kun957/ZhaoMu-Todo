import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/task_sort.dart';
import '../../../core/theme.dart';
import '../../../data/database.dart';
import '../task_providers.dart';
import 'delete_feedback.dart';
import 'reorder_proxy.dart';
import 'tag_group_header.dart';
import 'tag_group_reorder.dart';
import 'task_auto_scroll.dart';
import 'task_tile.dart';

/// 任务列表：未完成的排在上面、可以拖拽调整顺序；
/// 完成的**不折叠**，直接划掉变灰、放到列表最后。
///
/// 首页、收件箱共用这一份实现，差别只在空态文案。
///
/// 列表顺序由 [sortMode] 决定，**拖动范围也跟着排序方式走**：
/// * 时间：按截止日期排，不可拖。同一天里的先后本来就是「谁先加进来」，
///   想自己排顺序请切「自定义」；
/// * 紧急程度：按 高 / 中 / 低 分组，**只能在同一组内拖**（组与组之间
///   有标题隔开，拖出去会弹回），结果存在 `priorityRank` 里；
/// * 自定义：整列随便拖，结果存在 `sortOrder` 里。
///
/// 两种手动顺序分开存，所以「紧急程度里拖」不会弄乱「自定义」，
/// 反过来也不会。
///
/// 勾选一条待办不是「啪一下消失」，而是分两拍（见 [_TaskListViewState._complete]）：
/// 先原地变成已完成的样子（勾选框弹一下、标题划掉变灰）停约 0.3 秒，
/// 再整条往下沉、淡出、把高度收掉；动画播完才真正写库，
/// 所以它落到「已完成」区时还能再淡入一次。写库提前（像最初那样）的话，
/// 数据流会在点击后的下一帧就把这条抽走，动画根本来不及播。
class TaskListView extends ConsumerStatefulWidget {
  const TaskListView({
    super.key,
    required this.tasks,
    this.sortMode = TaskSortMode.custom,
    this.groupByTag = false,
    this.allowReorder = true,
    this.emptyTitle = '这一天是空的',
    this.emptyHint = '留白也是一种安排，或者现在就加一条',
    this.allDoneText = '全部完成，休息一下 ☕',
  });

  final List<Task> tasks;

  /// 当前排序方式（组内 / 平铺都用它），由页面从 [taskSortProvider] 读出来传进来。
  final TaskSortMode sortMode;

  /// 是否按标签分组。由页面从 [taskGroupingProvider] 读出来传进来。
  final bool groupByTag;

  /// 页面是否允许拖动。时间排序下即使传 true 也不会启用——
  /// 具体能拖哪里由 [sortMode] 和 [groupByTag] 决定。
  final bool allowReorder;

  final String emptyTitle;
  final String emptyHint;
  final String allDoneText;

  @override
  ConsumerState<TaskListView> createState() => _TaskListViewState();
}

class _TaskListViewState extends ConsumerState<TaskListView>
    with TickerProviderStateMixin {
  /// 勾上之后的停顿 + 下沉动画的总时长。
  ///
  /// 前 55% 停在「已完成」的样子上（≈0.29 秒），让人看清自己勾中的是哪条；
  /// 后面 0.55→0.75 淡出下沉、0.62→1 把高度收掉。再短就来不及看，
  /// 再长会觉得点了没反应。
  static const Duration _completionDuration = Duration(milliseconds: 520);

  /// 正在播「勾上 → 沉下去」动画的条目：id → 原始（未完成）任务 + 控制器。
  final Map<String, _Transition> _completions = {};

  /// 正在播「取消勾选 → 浮回上面」动画的条目：id → 原始（已完成）任务 + 控制器。
  ///
  /// 和 [_completions] 分开存：两边的方向、渲染样子、清理时机都不一样，
  /// 同一条任务也不可能同时处于「正在完成」和「正在恢复」。
  final Map<String, _Transition> _restorations = {};

  /// 刚由用户勾掉的条目 id。它们出现在「已完成」区时补一段淡入；
  /// 只认自己勾的——页面打开时本来就已完成的那批不动，免得一进来满屏在动。
  final Set<String> _justCompleted = {};

  /// 刚由用户恢复的条目 id。它们回到「未完成」区时补一段淡入。
  final Set<String> _justRestored = {};

  /// 本轮构建里真正露过面的「刚恢复」条目。
  ///
  /// 未完成区的条目是 [SliverList] 懒构建的，只能在 itemBuilder（由
  /// [_pendingTile] 负责）里收集；build 末尾再拿它去收敛 [_justRestored]。
  final List<String> _renderedJustRestored = [];

  /// 待办拖动时的边缘自动滚动（滚外层 CustomScrollView，跟分组拖动手感一致）。
  final TaskDragAutoScroller _taskAutoScroller = TaskDragAutoScroller();

  @override
  void dispose() {
    _taskAutoScroller.dispose();
    for (final transition in [
      ..._completions.values,
      ..._restorations.values
    ]) {
      transition.controller.dispose();
    }
    _completions.clear();
    _restorations.clear();
    super.dispose();
  }

  /// 勾选一条待办：先播动画，动画结束再写库。
  ///
  /// 这里刻意不用控制器「播完」的回调去写库：那 0.5 秒里如果页面被切走、
  /// 列表被销毁，控制器会被回收、回调不会执行，用户那一下点击就丢了。
  /// `Future.delayed` 不依赖 widget 活着，点击一定生效。
  void _complete(Task task) {
    if (_completions.containsKey(task.id)) return;
    final repository = ref.read(taskRepositoryProvider);
    final controller = AnimationController(
      vsync: this,
      duration: _completionDuration,
    );
    _completions[task.id] = _Transition(task: task, controller: controller);
    _justCompleted.add(task.id);
    // 先让这一条换上「已完成」的渲染，再开始播。
    setState(() {});
    unawaited(controller.forward());
    unawaited(
      Future<void>.delayed(
        _completionDuration,
        () => repository.toggle(task),
      ),
    );
  }

  /// 取消勾选：把一条已完成的待办放回未完成区。
  ///
  /// 和 [_complete] 正好相反，所以动画也反着来：先原地变回没做完的样子
  /// （勾选框空掉、划线撤掉、颜色回来），再向上浮走、淡出、收掉高度，
  /// 动画结束才写库；它随后会以淡入的方式回到上面的未完成区。
  ///
  /// 不做「从列表底部一路飞回顶部」的位移动画：那得跨过中间所有任务，
  /// 顶部还可能不在视口里，看着比现在更乱。
  void _restore(Task task) {
    if (_restorations.containsKey(task.id)) return;
    final repository = ref.read(taskRepositoryProvider);
    final controller = AnimationController(
      vsync: this,
      duration: _completionDuration,
    );
    _restorations[task.id] = _Transition(task: task, controller: controller);
    _justRestored.add(task.id);
    setState(() {});
    unawaited(controller.forward());
    unawaited(
      Future<void>.delayed(
        _completionDuration,
        // 写库之后还要等数据流把这条推回未完成区，入场淡入也才播得完；
        // 提前撤掉「刚恢复」标记会让那段入场动画被结构替换掐断。
        () async {
          await repository.toggle(task);
          await Future<void>.delayed(const Duration(milliseconds: 400));
          if (!mounted) return;
          setState(() => _justRestored.remove(task.id));
        },
      ),
    );
  }

  void _delete(Task task) {
    final repository = ref.read(taskRepositoryProvider);
    unawaited(repository.softDelete(task.id));
    showMovedToTrashSnackBar(
      ScaffoldMessenger.of(context),
      repository,
      task,
    );
  }

  /// 数据库的流把状态推回来之后，回收对应的动画控制器。
  ///
  /// 不在这里 setState：条目已经离开原来那一段了，
  /// 下次构建自然少它，没必要再触发一轮重建。
  void _pruneTransitions() {
    if (_completions.isEmpty && _restorations.isEmpty) return;
    final byId = {for (final task in widget.tasks) task.id: task};
    // 查不到的也算结束（切了日期、在别处被删）：控制器不必留着。
    final finished = <String>[
      for (final entry in _completions.entries)
        if (byId[entry.key]?.done ?? true) entry.key,
      for (final entry in _restorations.entries)
        if (!(byId[entry.key]?.done ?? false)) entry.key,
    ];
    if (finished.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final id in finished) {
        _completions.remove(id)?.controller.dispose();
        _restorations.remove(id)?.controller.dispose();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tasks = widget.tasks;
    if (tasks.isEmpty) {
      return EmptyTasks(title: widget.emptyTitle, hint: widget.emptyHint);
    }

    // 先整体排一次序，再按完成状态拆成两段：未完成在前，已完成沉底。
    final sorted = sortedTasks(tasks, widget.sortMode);
    final pending = <Task>[
      for (final task in sorted)
        if (!task.done) task,
    ];
    final done = <Task>[
      for (final task in sorted)
        if (task.done) task,
    ];
    // 时间排序没有可拖的「组」：同日先后由加入时间决定。标签分组下由
    // 每个标签段各自决定（只有组内自定义时可拖）。
    final canReorder = widget.allowReorder && widget.sortMode != TaskSortMode.dueDate;
    final tagOrder = widget.groupByTag
        ? ref.watch(effectiveTagOrderProvider)
        : const <String>[];
    // 收起的分组：点组头切换，全局一份，三个页面看到的是同一份。
    final collapsedTags = widget.groupByTag
        ? ref.watch(taskTagCollapsedProvider)
        : const <String>{};
    final wide = MediaQuery.sizeOf(context).width >= 900;

    _pruneTransitions();

    // 本轮真正露过面的「刚完成 / 刚恢复」条目：等这一帧画完就把它们从集合里
    // 划掉，下次重建时入场动画收到 animate: false，但 key 没变、State 还在，
    // 正在播的入场动画不会被掐断。
    final renderedJustCompleted = <String>[];
    _renderedJustRestored.clear();

    final slivers = <Widget>[
      if (pending.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: Text(widget.allDoneText),
          ),
        )
      else if (widget.groupByTag)
        ..._tagSlivers(pending, wide, tagOrder, collapsedTags)
      else if (widget.sortMode == TaskSortMode.priority)
        ..._prioritySlivers(pending, canReorder, wide)
      else
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: canReorder
              ? SliverReorderableList(
                  proxyDecorator: taskDragProxyDecorator,
                  itemCount: pending.length,
                  onReorderStart: (_) => _taskAutoScroller.start(),
                  onReorderEnd: (_) => _taskAutoScroller.stop(),
                  onReorderItem: (oldIndex, newIndex) {
                    final ids = pending.map((t) => t.id).toList();
                    final moved = ids.removeAt(oldIndex);
                    ids.insert(newIndex, moved);
                    unawaited(ref.read(taskRepositoryProvider).reorder(ids));
                  },
                  itemBuilder: (context, index) => _pendingTile(
                    pending[index],
                    index: index,
                    draggable: true,
                    wide: wide,
                  ),
                )
              : SliverList.builder(
                  itemCount: pending.length,
                  itemBuilder: (context, index) => _pendingTile(
                    pending[index],
                    index: index,
                    draggable: false,
                    wide: false,
                  ),
                ),
        ),
      if (done.isNotEmpty) ...[
        // 紧急程度 / 标签分组下上面是分成几段的，已完成的再直接堆在后面
        // 会像是某个组里的一部分，所以单独标一条分隔。
        if ((widget.groupByTag ||
                widget.sortMode == TaskSortMode.priority) &&
            pending.isNotEmpty)
          const SliverToBoxAdapter(child: _DoneHeader()),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.builder(
            itemCount: done.length,
            itemBuilder: (context, index) {
              final task = done[index];
              final restoring = _restorations[task.id];
              if (restoring != null) {
                // 正在变回未完成：先原地换回没做完的样子，再向上浮走。
                return _TransitionTaskTile(
                  key: ValueKey('done_${task.id}'),
                  transition: restoring,
                  reversing: true,
                );
              }
              final fresh = _justCompleted.contains(task.id);
              if (fresh) renderedJustCompleted.add(task.id);
              return _FadeSlideIn(
                // key 只用任务 id：收敛「刚完成」标记时结构不变，
                // 入场动画的 State 才不会被重建掐断。
                key: ValueKey('done_${task.id}'),
                animate: fresh,
                child: TaskTile(
                  task: task,
                  onToggle: () => _restore(task),
                  onTap: () => openTaskEditor(context, task),
                  onDelete: () => _delete(task),
                ),
              );
            },
          ),
        ),
      ],
      // 底部留出 FAB 的高度：滚到最底时最后一条不会被圆形按钮压住。
      const SliverToBoxAdapter(child: SizedBox(height: 96)),
    ];

    if (_justCompleted.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || renderedJustCompleted.isEmpty) return;
        setState(() => _justCompleted.removeAll(renderedJustCompleted));
      });
    }
    if (_justRestored.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _renderedJustRestored.isEmpty) return;
        setState(() => _justRestored.removeAll(_renderedJustRestored));
      });
    }

    // AlwaysScrollable：内容不足一屏时也能下拉，首页据此接下拉同步。
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: slivers,
    );
  }

  /// 未完成区的一条。正在播完成动画的那条换成 [_TransitionTaskTile]，
  /// 并且**不再挂拖拽监听**——那 0.5 秒里它的高度一直在变，
  /// 拖起来位置会飘。
  Widget _pendingTile(
    Task task, {
    required int index,
    required bool draggable,
    required bool wide,
    bool showTag = true,
  }) {
    final completion = _completions[task.id];
    if (completion != null) {
      return _TransitionTaskTile(
        key: ValueKey(task.id),
        transition: completion,
      );
    }

    final fresh = _justRestored.contains(task.id);
    if (fresh) _renderedJustRestored.add(task.id);

    // 每条都套一层 _FadeSlideIn：从「已完成」区放回来的时候靠它淡入。
    // 结构固定不变，收敛「刚恢复」标记时才不会把入场动画重建掐断。
    final tile = _FadeSlideIn(
      key: draggable ? null : ValueKey(task.id),
      animate: fresh,
      child: TaskTile(
        task: task,
        showTag: showTag,
        showDragHandle: draggable && wide,
        dragIndex: draggable ? index : null,
        onToggle: () => _complete(task),
        onTap: () => openTaskEditor(context, task),
        onDelete: () => _delete(task),
      ),
    );
    if (!draggable) return tile;
    return TaskDragPointerListener(
      key: ValueKey(task.id),
      autoScroller: _taskAutoScroller,
      child: ReorderableDelayedDragStartListener(
        index: index,
        child: tile,
      ),
    );
  }

  /// 紧急程度模式：按 高 / 中 / 低 拆成几段，每段一个独立的可拖列表。
  ///
  /// 分段的另一个好处是拖动天然被限制在组内——SliverReorderableList
  /// 只认识自己那一段，跨组拖会被弹回原处，不需要自己写越界判断。
  List<Widget> _prioritySlivers(
    List<Task> pending,
    bool canReorder,
    bool wide,
  ) {
    final groups = <int, List<Task>>{};
    for (final task in pending) {
      groups.putIfAbsent(task.priority, () => <Task>[]).add(task);
    }
    // 只有一种优先级时不显示分组标题：列表本来就只有一组，
    // 也没有「拖出组」的问题，多一行标题反而占地方。
    final showHeaders = groups.length > 1;

    final slivers = <Widget>[];
    for (final level in const [2, 1, 0]) {
      final items = groups[level];
      if (items == null || items.isEmpty) continue;
      if (showHeaders) {
        slivers.add(
          SliverToBoxAdapter(
            key: ValueKey('priority-header-$level'),
            child: _PriorityHeader(priority: level),
          ),
        );
      }
      slivers.add(
        SliverPadding(
          key: ValueKey('priority-list-$level'),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: canReorder
              ? SliverReorderableList(
                  proxyDecorator: taskDragProxyDecorator,
                  itemCount: items.length,
                  onReorderStart: (_) => _taskAutoScroller.start(),
                  onReorderEnd: (_) => _taskAutoScroller.stop(),
                  onReorderItem: (oldIndex, newIndex) {
                    final ids = [for (final task in items) task.id];
                    final moved = ids.removeAt(oldIndex);
                    ids.insert(newIndex, moved);
                    unawaited(
                      ref.read(taskRepositoryProvider).reorderPriorityGroup(
                            priority: level,
                            orderedIds: ids,
                          ),
                    );
                  },
                  itemBuilder: (context, index) => _pendingTile(
                    items[index],
                    index: index,
                    draggable: true,
                    wide: wide,
                  ),
                )
              : SliverList.builder(
                  itemCount: items.length,
                  itemBuilder: (context, index) => _pendingTile(
                    items[index],
                    index: index,
                    draggable: false,
                    wide: false,
                  ),
                ),
        ),
      );
    }
    return slivers;
  }

  /// 标签分组：每个标签一段，未分类固定最后；组内按当前排序方式排。
  ///
  /// 组头可长按拖动调整分组顺序（未分类固定最后，不参与拖动），顺序存进
  /// [taskTagOrderProvider]；组内是「自定义」时每段各自可拖，拖出来的顺序
  /// 写进该标签的 `tagRank`；组头已经写了标签名，组内卡片不再重复显示标签。
  /// 点组头还能把这一组收起来（[collapsedTags]），收起来的组只留一行组头。
  List<Widget> _tagSlivers(
    List<Task> pending,
    bool wide,
    List<String> tagOrder,
    Set<String> collapsedTags,
  ) {
    final groups = groupTasksByTag(
      pending,
      widget.sortMode,
      tagOrder: tagOrder,
    );
    final named = [for (final group in groups) if (!group.untagged) group];
    final untagged = [for (final group in groups) if (group.untagged) group];
    final canReorderGroups = widget.allowReorder && named.length > 1;
    final namedNames = [for (final group in named) group.tag!];
    final slivers = <Widget>[];

    if (named.isNotEmpty) {
      slivers.add(
        SliverPadding(
          key: const ValueKey('tag-groups'),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: TagGroupReorderSliver(
            tags: namedNames,
            onReorder: (oldIndex, newIndex) {
              if (!canReorderGroups) return;
              final after = [...namedNames];
              final moved = after.removeAt(oldIndex);
              after.insert(newIndex, moved);
              final merged = mergeReorderedTagOrder(
                tagOrder,
                namedNames,
                after,
              );
              unawaited(
                ref.read(taskTagOrderProvider.notifier).save(merged),
              );
            },
            itemBuilder: (context, index, wrapWithHandle) => _tagGroupBlock(
              group: named[index],
              groupIndex: null,
              wrapWithHandle: canReorderGroups ? wrapWithHandle : null,
              wide: wide,
              collapsedTags: collapsedTags,
            ),
          ),
        ),
      );
    }

    for (final group in untagged) {
      slivers.add(
        SliverPadding(
          key: const ValueKey('tag-group-untagged'),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverToBoxAdapter(
            child: _tagGroupBlock(
              group: group,
              groupIndex: null,
              wide: wide,
              collapsedTags: collapsedTags,
            ),
          ),
        ),
      );
    }
    return slivers;
  }

  /// 一个标签分组：组头 + 组内任务。
  ///
  /// 作为外层分组拖动列表的一个条目时整块跟着移动。组内能否拖、写哪种顺序
  /// 由 [widget.sortMode] 决定：
  /// * 自定义：整组一个可拖列表，写 `tagRank`；
  /// * 紧急程度：组内再按高 / 中 / 低拆段，段内可拖、跨段弹回，写
  ///   `priorityRank`（和首页不分组、全部待办共用同一份同优先级顺序）；
  /// * 时间：组内先后由截止日期决定，不可拖。
  ///
  /// [collapsedTags] 里有这一组时只画组头，组内卡片整块不渲染——
  /// 收起来的组不该还占着一份列表的构建开销。
  Widget _tagGroupBlock({
    required TaskTagGroup group,
    required int? groupIndex,
    required bool wide,
    required Set<String> collapsedTags,
    Widget Function(Widget child)? wrapWithHandle,
  }) {
    final key = group.tag ?? '__untagged__';
    final tasks = group.tasks;
    final taskAutoScroller = _taskAutoScroller;

    Widget run({
      required String keyName,
      required List<Task> items,
      required void Function(int oldIndex, int newIndex) onReorder,
    }) =>
        ReorderableListView.builder(
          key: ValueKey(keyName),
          proxyDecorator: taskDragProxyDecorator,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          buildDefaultDragHandles: false,
          itemCount: items.length,
          onReorderStart: (_) => taskAutoScroller.start(),
          onReorderEnd: (_) => taskAutoScroller.stop(),
          onReorderItem: onReorder,
          itemBuilder: (context, index) => _pendingTile(
            items[index],
            index: index,
            draggable: true,
            wide: wide,
            showTag: false,
          ),
        );

    // 收起来的组只画组头：组内卡片整块不构建，既省一份列表的开销，
    // 也免得收起之后那张看不见的列表还挂着拖拽监听。
    final collapsed = collapsedTags.contains(tagCollapseKey(group.tag));
    final body = <Widget>[];
    if (collapsed) {
      // 什么都不画，下面的 AnimatedSize 收到一个 0 高的块。
    } else if (widget.sortMode == TaskSortMode.priority && widget.allowReorder) {
      // 组内任务已按紧急程度排好（高→中→低），按优先级拆成几段，
      // 每段各自一个可拖列表：段内能调顺序，跨段拖会被弹回。
      final byPriority = <int, List<Task>>{};
      for (final task in tasks) {
        byPriority.putIfAbsent(task.priority, () => <Task>[]).add(task);
      }
      for (final level in const [2, 1, 0]) {
        final items = byPriority[level];
        if (items == null || items.isEmpty) continue;
        body.add(
          run(
            keyName: 'tag-$key-priority-$level',
            items: items,
            onReorder: (oldIndex, newIndex) {
              final ids = [for (final task in items) task.id];
              final moved = ids.removeAt(oldIndex);
              ids.insert(newIndex, moved);
              unawaited(
                ref.read(taskRepositoryProvider).reorderPriorityGroup(
                      priority: level,
                      orderedIds: ids,
                    ),
              );
            },
          ),
        );
      }
    } else if (widget.sortMode == TaskSortMode.custom && widget.allowReorder) {
      body.add(
        run(
          keyName: 'tag-$key-custom',
          items: tasks,
          onReorder: (oldIndex, newIndex) {
            final ids = [for (final task in tasks) task.id];
            final moved = ids.removeAt(oldIndex);
            ids.insert(newIndex, moved);
            unawaited(
              ref.read(taskRepositoryProvider).reorderTagGroup(
                    tag: group.tag,
                    orderedIds: ids,
                  ),
            );
          },
        ),
      );
    } else {
      for (var i = 0; i < tasks.length; i++) {
        body.add(
          _pendingTile(
            tasks[i],
            index: i,
            draggable: false,
            wide: false,
            showTag: false,
          ),
        );
      }
    }

    return Column(
      key: ValueKey('tag-group-$key'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TagGroupHeader(
          tag: group.tag,
          count: tasks.length,
          collapsed: collapsed,
          onToggle: () => unawaited(
            ref.read(taskTagCollapsedProvider.notifier).toggle(group.tag),
          ),
          dragIndex: groupIndex,
          wrapWithHandle: wrapWithHandle,
        ),
        // 收放给一段高度动画：直接跳变的话，下面的组会瞬移一截。
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: collapsed
              ? const SizedBox(width: double.infinity)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: body,
                ),
        ),
      ],
    );
  }
}

/// 一条正在过渡的待办：完成时「勾上 → 沉下去」，恢复时「取消勾选 → 向上浮走」。
///
/// 两个方向共用同一条时间轴（[_TaskListViewState._completionDuration] 为总长 520ms）：
/// * 0 → 0.55（≈0.29 秒）：原地停在新的样子上（完成时勾上、划掉、变灰；
///   恢复时勾掉、划线撤掉、颜色回来），让人看清自己点中了哪条；
/// * 0.55 → 0.75：淡出，同时沿 [reversing] 给的方向挪 18dp，
/// * 0.62 → 1：高度收掉，把位置让给相邻那条。
///
/// 淡出比收高度早一步，是为了不让人看见「卡片缩到一半、文字被切掉半截」：
/// 等高度明显变小时内容已经看不见了，剩下的只是空间平滑地合上。
class _TransitionTaskTile extends StatelessWidget {
  const _TransitionTaskTile({
    super.key,
    required this.transition,
    this.reversing = false,
  });

  final _Transition transition;

  /// true 表示正在从「已完成」变回「未完成」：渲染成未完成的样子，并且向上浮走。
  final bool reversing;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: transition.controller,
      builder: (context, _) {
        final t = transition.controller.value;
        final fade = Curves.easeOut.transform(
          ((t - 0.55) / 0.20).clamp(0.0, 1.0),
        );
        final shrink = Curves.easeInOutCubic.transform(
          ((t - 0.62) / 0.38).clamp(0.0, 1.0),
        );
        // 顶边固定、底边向上收：这条「走掉」时，上面那条不会被一起拽动。
        //
        // 用 Align(heightFactor) + ClipRect（也就是 SizeTransition 内部
        // 做的事），免得为了一个立刻可算出来的比例再造一个 Animation。
        return ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: 1 - shrink,
            child: Opacity(
              opacity: 1 - fade,
              child: Transform.translate(
                // 完成往下沉、恢复往上浮：方向跟它要去的地方一致。
                offset: Offset(0, (reversing ? -1 : 1) * 18 * fade),
                child: TaskTile(
                  // 直接借用目标状态的渲染（已完成 / 未完成）；列表数据要等
                  // 动画播完才改，所以这里拿 task 的副本，不动原对象。
                  task: transition.task.copyWith(done: !reversing),
                  // 正在消失的条目不再响应点击：勾选框留作显示，点开编辑也没意义。
                  onToggle: () {},
                  onTap: () {},
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 入场：淡入，并从上方一点落到位置上。
///
/// 两处会用到：用户勾掉的条目落进「已完成」区、用户恢复的条目回到
/// 「未完成」区。页面打开时本来就在列表里的条目不播（[animate] 为 false，
/// 直接停在终点），免得一进页面满屏都在动。
class _FadeSlideIn extends StatefulWidget {
  const _FadeSlideIn({
    super.key,
    required this.animate,
    required this.child,
  });

  final bool animate;
  final Widget child;

  @override
  State<_FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<_FadeSlideIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    // 不播的条目直接停在终点，省得整列都在 0 上等。
    value: widget.animate ? 0 : 1,
  );

  late final Animation<double> _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) unawaited(_controller.forward());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _curve,
      builder: (context, child) {
        final v = _curve.value;
        return Opacity(
          opacity: v,
          child: Transform.translate(
            offset: Offset(0, -8 * (1 - v)),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// 参与过渡动画的一条记录：操作前的任务 + 驱动动画的控制器。
///
/// 完成方向记的是勾选之前的任务（done == false），恢复方向记的是取消勾选
/// 之前的任务（done == true）；两边都用这份原始状态写库。
class _Transition {
  _Transition({required this.task, required this.controller});

  final Task task;
  final AnimationController controller;
}

/// 「已完成」分隔：只在紧急程度分组下面出现，色带用灰色，
/// 和上面的优先级色带区分开。
class _DoneHeader extends StatelessWidget {
  const _DoneHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 12,
            decoration: BoxDecoration(
              color: theme.colorScheme.outlineVariant,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '已完成',
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 首页、收件箱在「按紧急程度」下的分组标题。
///
/// 比全部待办页的轻一档：只有一条色带和组名，不带条数——
/// 这两个页面要的是「这一组到哪儿结束」，不是统计。
class _PriorityHeader extends StatelessWidget {
  const _PriorityHeader({required this.priority});

  /// 0 低 / 1 中 / 2 高，和 [Task.priority] 一致。
  final int priority;

  String get _label {
    switch (priority) {
      case 2:
        return '高优先级';
      case 1:
        return '中优先级';
      default:
        return '低优先级';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      // 左边 20 和页面标题对齐，右边 20 让标题不贴着滚动条。
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 12,
            decoration: BoxDecoration(
              color: priorityColor(priority),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            _label,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
