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
        action: SnackBarAction(
          label: '撤销',
          onPressed: () => unawaited(repository.restore(task.id)),
        ),
      ),
    );
}
