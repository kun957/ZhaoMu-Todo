import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../core/task_sort.dart';
import '../../core/theme.dart';
import '../../data/database.dart';
import '../../data/task_repository.dart';
import 'task_providers.dart';
import 'widgets/delete_feedback.dart';
import 'widgets/reorder_proxy.dart';
import 'widgets/tag_group_header.dart';
import 'widgets/tag_group_reorder.dart';
import 'widgets/task_auto_scroll.dart';
import 'widgets/task_sort_button.dart';
import 'widgets/task_tile.dart';

/// 全部待办：一屏看完所有没做完的事。
///
/// 默认（时间 / 自定义排序）按日期分组：日期只作为分组标题出现，
/// 组之间留白比卡片间距大一倍，避免一排排挤成表格。
///
/// 切成「紧急程度」后不再按日期分组——那样高优先级的事会被后面的日期
/// 拆散。改成按高 / 中 / 低三组排，日期补到每条任务的第二行，
/// 这样既能把最急的顶到最前面，又不丢「这件事哪天要做」。
class AllTasksPage extends ConsumerWidget {
  const AllTasksPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final today = ref.watch(todayProvider);
    final async = ref.watch(openTasksProvider);
    final sortMode = ref.watch(taskSortProvider);
    final grouping = ref.watch(taskGroupingProvider);
    final tagOrder = grouping == TaskGrouping.tag
        ? ref.watch(effectiveTagOrderProvider)
        : const <String>[];
    final repository = ref.read(taskRepositoryProvider);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 8, 12, 6),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back),
                        tooltip: '返回',
                      ),
                      const SizedBox(width: 2),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '全部待办',
                              style: theme.textTheme.headlineSmall,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              async.maybeWhen(
                                data: (tasks) => '${tasks.length} 项未完成'
                                    ' · ${grouping == TaskGrouping.tag ? '按标签分组 · ' : ''}'
                                    '${sortMode.label}排序',
                                orElse: () => '正在读取…',
                              ),
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      const TaskGroupButton(),
                      const TaskSortButton(),
                    ],
                  ),
                ),
                Expanded(
                  child: async.when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (error, _) => Center(child: Text('读取失败：$error')),
                    data: (tasks) {
                      if (tasks.isEmpty) {
                        return const EmptyTasks(
                          title: '没有未完成的事',
                          hint: '都做完了，或者还没开始记',
                        );
                      }
                      if (grouping == TaskGrouping.tag) {
                        return _buildTagGroupView(
                          context,
                          ref,
                          tasks,
                          today,
                          repository,
                          sortMode,
                          tagOrder,
                        );
                      }
                      if (sortMode == TaskSortMode.priority) {
                        return _buildPriorityView(
                          context,
                          tasks,
                          today,
                          repository,
                        );
                      }
                      return ListView(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                        children: _buildGroups(
                          context,
                          tasks,
                          today,
                          repository,
                          sortMode,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tile(
    BuildContext context,
    Task task,
    DateTime today,
    TaskRepository repository,
    TaskSortMode sortMode, {
    bool showTag = true,
    String? metaText,
    bool draggable = false,
    int? dragIndex,
    bool showDragHandle = false,
  }) {
    return TaskTile(
      key: ValueKey(task.id),
      task: task,
      showTag: showTag,
      showDragHandle: showDragHandle,
      dragIndex: dragIndex,
      // 按紧急程度排的时候失去了日期分组标题，把日期补到卡片第二行，
      // 否则分不清哪条是今天、哪条是一周后。
      metaText: metaText ??
          (sortMode == TaskSortMode.priority
              ? _dueText(task.dueAt, today)
              : null),
      onToggle: () => repository.toggle(task),
      onTap: () => openTaskEditor(context, task),
      onDelete: () {
        final repo = repository;
        unawaited(repo.softDelete(task.id));
        showMovedToTrashSnackBar(
          ScaffoldMessenger.of(context),
          repo,
          task,
        );
      },
    );
  }

  /// 按紧急程度：高 / 中 / 低各成一段，段内长按可拖动调整顺序。
  ///
  /// 拖动只改这一组的 `priorityRank`，别的优先级组和按天的 `sortOrder` 都不碰；
  /// 写库走的是首页 / 收件箱同一个 [TaskRepository.reorderPriorityGroup]，
  /// 所以在哪一页拖出来的组内顺序，其它页看到的是同一份。
  Widget _buildPriorityView(
    BuildContext context,
    List<Task> tasks,
    DateTime today,
    TaskRepository repository,
  ) {
    final ordered = sortedTasks(tasks, TaskSortMode.priority);
    final groups = <int, List<Task>>{};
    for (final task in ordered) {
      groups.putIfAbsent(task.priority, () => <Task>[]).add(task);
    }

    return TaskDragAutoScrollScope(
      child: Builder(
        builder: (context) {
          final slivers = <Widget>[];
          for (final priority in const [2, 1, 0]) {
            final items = groups[priority];
            if (items == null || items.isEmpty) continue;
            slivers.add(
              SliverToBoxAdapter(
                key: ValueKey('all-priority-header-$priority'),
                child: _PriorityGroupHeader(priority: priority, count: items.length),
              ),
            );
            slivers.add(
              SliverPadding(
                key: ValueKey('all-priority-list-$priority'),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverReorderableList(
                  proxyDecorator: taskDragProxyDecorator,
                  itemCount: items.length,
                  onReorderStart: (_) =>
                      TaskDragAutoScroller.of(context).start(),
                  onReorderEnd: (_) => TaskDragAutoScroller.of(context).stop(),
                  onReorderItem: (oldIndex, newIndex) {
                    final ids = [for (final task in items) task.id];
                    final moved = ids.removeAt(oldIndex);
                    ids.insert(newIndex, moved);
                    unawaited(
                      repository.reorderPriorityGroup(
                        priority: priority,
                        orderedIds: ids,
                      ),
                    );
                  },
                  itemBuilder: (context, index) {
                    final task = items[index];
                    return TaskDragPointerListener(
                      key: ValueKey(task.id),
                      autoScroller: TaskDragAutoScroller.of(context),
                      child: ReorderableDelayedDragStartListener(
                        index: index,
                        child: _tile(
                          context,
                          task,
                          today,
                          repository,
                          TaskSortMode.priority,
                        ),
                      ),
                    );
                  },
                ),
              ),
            );
            slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 18)));
          }
          slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 32)));
          return CustomScrollView(slivers: slivers);
        },
      ),
    );
  }

  /// 按标签分组：组头可长按拖动调整顺序，未分类固定最后。
  Widget _buildTagGroupView(
    BuildContext context,
    WidgetRef ref,
    List<Task> tasks,
    DateTime today,
    TaskRepository repository,
    TaskSortMode sortMode,
    List<String> tagOrder,
  ) {
    final groups = groupTasksByTag(tasks, sortMode, tagOrder: tagOrder);
    final named = [for (final group in groups) if (!group.untagged) group];
    final untagged = [for (final group in groups) if (group.untagged) group];
    final namedNames = [for (final group in named) group.tag!];
    final canReorderGroups = named.length > 1;
    // 和首页 / 收件箱共用同一份折叠状态。
    final collapsedTags = ref.watch(taskTagCollapsedProvider);

    final wide = MediaQuery.sizeOf(context).width >= 900;

    Widget block(
      BuildContext scopeContext,
      TaskTagGroup group, {
      Widget Function(Widget child)? wrapWithHandle,
    }) {
      final key = group.tag ?? '__untagged__';
      final tasks = group.tasks;
      final autoScroller = TaskDragAutoScroller.of(scopeContext);

      // 组内可拖的列表：自定义写 tagRank（整组），紧急程度写 priorityRank
      // （按优先级拆段、段内可拖），和首页 / 收件箱共用同一份手动顺序。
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
            onReorderStart: (_) => autoScroller.start(),
            onReorderEnd: (_) => autoScroller.stop(),
            onReorderItem: onReorder,
            itemBuilder: (context, index) => TaskDragPointerListener(
              key: ValueKey(items[index].id),
              autoScroller: autoScroller,
              child: ReorderableDelayedDragStartListener(
                index: index,
                child: _tile(
                  context,
                  items[index],
                  today,
                  repository,
                  sortMode,
                  showTag: false,
                  metaText: _dueText(items[index].dueAt, today),
                  draggable: true,
                  dragIndex: index,
                  showDragHandle: wide,
                ),
              ),
            ),
          );

      // 收起来的组只画组头：组内卡片整块不构建。
      final collapsed = collapsedTags.contains(tagCollapseKey(group.tag));
      final body = <Widget>[];
      if (collapsed) {
        // 什么都不画，下面的 AnimatedSize 收到一个 0 高的块。
      } else if (sortMode == TaskSortMode.priority) {
        final byPriority = <int, List<Task>>{};
        for (final task in tasks) {
          byPriority.putIfAbsent(task.priority, () => <Task>[]).add(task);
        }
        for (final level in const [2, 1, 0]) {
          final items = byPriority[level];
          if (items == null || items.isEmpty) continue;
          body.add(
            run(
              keyName: 'all-tag-$key-priority-$level',
              items: items,
              onReorder: (oldIndex, newIndex) {
                final ids = [for (final task in items) task.id];
                final moved = ids.removeAt(oldIndex);
                ids.insert(newIndex, moved);
                unawaited(
                  repository.reorderPriorityGroup(
                    priority: level,
                    orderedIds: ids,
                  ),
                );
              },
            ),
          );
        }
      } else if (sortMode == TaskSortMode.custom) {
        body.add(
          run(
            keyName: 'all-tag-$key-custom',
            items: tasks,
            onReorder: (oldIndex, newIndex) {
              final ids = [for (final task in tasks) task.id];
              final moved = ids.removeAt(oldIndex);
              ids.insert(newIndex, moved);
              unawaited(
                repository.reorderTagGroup(tag: group.tag, orderedIds: ids),
              );
            },
          ),
        );
      } else {
        for (final task in tasks) {
          body.add(
            _tile(
              context,
              task,
              today,
              repository,
              sortMode,
              showTag: false,
              metaText: _dueText(task.dueAt, today),
            ),
          );
        }
      }

      return Column(
        key: ValueKey('all-tag-group-$key'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TagGroupHeader(
            tag: group.tag,
            count: tasks.length,
            collapsed: collapsed,
            onToggle: () => unawaited(
              ref.read(taskTagCollapsedProvider.notifier).toggle(group.tag),
            ),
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
          // 组间距照旧留着：几组都收起来的时候，组头之间也要有呼吸。
          const SizedBox(height: 18),
        ],
      );
    }

    return TaskDragAutoScrollScope(
      child: Builder(
        builder: (scopeContext) => CustomScrollView(
          slivers: [
            if (named.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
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
                  itemBuilder: (context, index, wrapWithHandle) => block(
                    scopeContext,
                    named[index],
                    wrapWithHandle: canReorderGroups ? wrapWithHandle : null,
                  ),
                ),
              ),
            for (final group in untagged)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                sliver: SliverToBoxAdapter(
                  child: block(scopeContext, group),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 32)),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildGroups(
    BuildContext context,
    List<Task> tasks,
    DateTime today,
    TaskRepository repository,
    TaskSortMode sortMode,
  ) {
    final ordered = sortedTasks(tasks, sortMode);
    final children = <Widget>[];

    void emit(Task task) {
      children.add(_tile(context, task, today, repository, sortMode));
    }

    // 时间和自定义都按日期分组（日期本身就是「时间」），组内顺序由排序方式决定：
    // 时间＝先建在前，自定义＝拖出来的 sortOrder。紧急程度走 _buildPriorityView。
    final grouped = <DateTime?, List<Task>>{};
    for (final task in ordered) {
      final due = task.dueAt;
      final key = due == null ? null : startOfDay(due);
      grouped.putIfAbsent(key, () => <Task>[]).add(task);
    }

    void emitGroup(DateTime? day, List<Task> items) {
      children.add(_GroupHeader(day: day, today: today, count: items.length));
      for (final task in items) {
        emit(task);
      }
      children.add(const SizedBox(height: 18));
    }

    final dated = grouped.keys.whereType<DateTime>().toList()..sort();
    for (final day in dated) {
      emitGroup(day, grouped[day]!);
    }
    final undated = grouped[null];
    if (undated != null) {
      emitGroup(null, undated);
    }
    return children;
  }

  /// 卡片第二行上的日期：没有日期就说「无日期」，其余沿用全局的日期说法。
  static String _dueText(DateTime? due, DateTime today) =>
      due == null ? '无日期' : dueLabel(due, today);
}

/// 日期分组标题（时间 / 自定义排序）。
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    required this.day,
    required this.today,
    required this.count,
  });

  final DateTime? day;
  final DateTime today;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = day;
    final String label;
    if (date == null) {
      label = '无日期';
    } else if (isSameDay(date, today)) {
      label = '今天 · ${headerDateLabel(date)}';
    } else if (isSameDay(date, addDays(today, 1))) {
      label = '明天 · ${headerDateLabel(date)}';
    } else if (date.isBefore(today)) {
      label = '${headerDateLabel(date)} · 已过期';
    } else {
      label = headerDateLabel(date);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 10),
      child: Row(
        children: [
          Text(
            label,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
          ),
          const Spacer(),
          Text(
            '$count 项',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 优先级分组标题（按紧急程度排序）：色块和卡片左侧的竖线同色。
class _PriorityGroupHeader extends StatelessWidget {
  const _PriorityGroupHeader({required this.priority, required this.count});

  /// 0 低 / 1 中 / 2 高，和 [Task.priority] 一致。
  final int priority;
  final int count;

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
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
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
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
          ),
          const Spacer(),
          Text(
            '$count 项',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
