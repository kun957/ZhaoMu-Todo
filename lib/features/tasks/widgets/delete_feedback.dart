import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../data/database.dart';
import '../../../data/task_repository.dart';

/// 任务被移进回收站之后的统一反馈。
///
/// 删除仍然是「点了就删」，但底部会弹出这条提示并带一个「撤销」：
/// 手滑划错、或者点编辑面板里的删除时后悔了，点一下就能原样放回去，
/// 不用专门跑一趟回收站。
void showMovedToTrashSnackBar(
  ScaffoldMessengerState messenger,
  TaskRepository repository,
  Task task,
) {
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text('已移到回收站：${task.title}'),
        behavior: SnackBarBehavior.floating,
        // Flutter 3.50 起，带 action 的 SnackBar 默认 `persist: true`，也就是
        // **永远不自动关闭**（Material 3 认为带操作的要等用户处理）。
        // 这里只是「删完顺手提示一下」，必须显式关掉，否则会一直挂在底部。
        persist: false,
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () => unawaited(repository.restore(task.id)),
        ),
      ),
    );
}
