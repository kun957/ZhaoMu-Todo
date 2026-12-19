import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/task_sort.dart';
import 'task_providers.dart';
import 'widgets/add_task_fab.dart';
import 'widgets/quick_add_sheet.dart';
import 'widgets/task_list_view.dart';
import 'widgets/task_sort_button.dart';

/// 收件箱：临时记下来、还没安排日期的事。
class InboxPage extends ConsumerWidget {
  const InboxPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncTasks = ref.watch(inboxTasksProvider);
    final sortMode = ref.watch(taskSortProvider);
    final grouping = ref.watch(taskGroupingProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('收件箱'),
        centerTitle: false,
        actions: const [TaskGroupButton(), TaskSortButton()],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Stack(
              children: [
                Positioned.fill(
                  child: asyncTasks.when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (error, _) => Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text('数据读取失败：$error'),
                      ),
                    ),
                    data: (tasks) => TaskListView(
                      tasks: tasks,
                      sortMode: sortMode,
                      groupByTag: grouping == TaskGrouping.tag,
                      // 能拖哪里由排序方式和分组决定（紧急程度组内可拖，
                      // 标签分组+自定义按标签组内可拖，时间排序不可拖）。
                      allowReorder: true,
                      emptyTitle: '收件箱是空的',
                      emptyHint: '没安排日期的任务会先落在这里',
                    ),
                  ),
                ),
                // 新增任务：和首页一样放在右下角，点开快速添加面板。
                Positioned(
                  right: 16,
                  bottom: 16,
                  child: AddTaskFab(
                    onTap: () => showQuickAddSheet(
                      context,
                      dueAt: null,
                      hint: '丢进收件箱，稍后再安排',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
