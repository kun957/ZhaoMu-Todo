import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'task_providers.dart';
import 'widgets/quick_add_bar.dart';
import 'widgets/task_list_view.dart';

/// 收件箱：临时记下来、还没安排日期的事。
class InboxPage extends ConsumerWidget {
  const InboxPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(todayProvider);
    final asyncTasks = ref.watch(inboxTasksProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('收件箱'),
        centerTitle: false,
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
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
                      today: today,
                      emptyTitle: '收件箱是空的',
                      emptyHint: '没安排日期的任务会先落在这里',
                    ),
                  ),
                ),
                const QuickAddBar(
                  dueAt: null,
                  hint: '丢进收件箱，稍后再安排',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
