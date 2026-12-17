import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database.dart';
import '../features/tasks/task_providers.dart';
import 'notification_service.dart';

/// 待办提醒调度器：把「任务表里哪些提醒该响」同步到系统通知。
///
/// 不把调度挂在编辑面板的保存按钮上——那样云同步下拉、备份恢复、桌面
/// 小组件写库、重复任务自动生成这些路径全都会漏。这里改成监听任务流，
/// 每次流推送都做一次增量 diff：只注册新增 / 时刻变了的，只取消删掉的、
/// 完成的、清空提醒的。App 启动时流会推第一版，顺带把开机后清空的闹钟
/// 全部重建。
class TaskReminderScheduler {
  TaskReminderScheduler(this._notifications, {DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final TaskReminderNotifications _notifications;
  final DateTime Function() _now;

  /// 已经注册到系统的提醒：task id →（时刻精确到分钟 + 提醒方式）。
  ///
  /// diff 的基准。mode 也要记：用户只把「通知栏」改成「闹钟」时时刻没变，
  /// 但必须重新注册才能换通道生效。只记「成功注册」的，失败下轮重试。
  final Map<String, ({DateTime at, int mode})> _scheduled =
      <String, ({DateTime at, int mode})>{};

  StreamSubscription<Object?>? _subscription;

  /// 开始监听任务流。[tasks] 应当是「所有未删除任务」的流。
  void start(Stream<List<Task>> tasks) {
    _subscription?.cancel();
    _subscription = tasks.listen(
      (rows) => unawaited(_sync(rows)),
      // 数据库出错不该让调度器崩掉；下一流事件会再试。
      onError: (Object _, StackTrace __) {},
    );
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
  }

  /// 供测试直接调用的一次同步。
  Future<void> sync(List<Task> tasks) => _sync(tasks);

  Future<void> _sync(List<Task> tasks) async {
    final now = _now();
    final wanted = <String, ({DateTime at, int mode})>{};

    for (final task in tasks) {
      final at = task.remindAt;
      // 只管未完成、未删除、且还没到点的提醒。已过期的不再补注册——
      // 开机很久才打开 App，不该突然收到一串早该响过的旧通知。
      if (task.done || task.deleted || at == null) continue;
      if (!at.isAfter(now)) continue;
      // remindMode 是可空列：null（老数据）按通知栏兜底。
      wanted[task.id] = (
        at: at,
        mode: task.remindMode ?? ReminderMode.notification,
      );
    }

    // 1. 取消：任务没了 / 完成了 / 清空了提醒 / 时刻或方式改了（下面重注册）。
    final toCancel = <String>[];
    for (final entry in _scheduled.entries) {
      final target = wanted[entry.key];
      if (target == null ||
          !_sameMinute(target.at, entry.value.at) ||
          target.mode != entry.value.mode) {
        toCancel.add(entry.key);
      }
    }
    for (final id in toCancel) {
      await _notifications.cancelTask(id);
      _scheduled.remove(id);
    }

    // 2. 注册：新出现的，或时刻变了的。
    for (final entry in wanted.entries) {
      if (_scheduled.containsKey(entry.key)) continue;
      final task = tasks.firstWhere((t) => t.id == entry.key);
      final registered = await _notifications.scheduleTask(
        taskId: task.id,
        when: entry.value.at,
        title: task.title,
        body: _bodyFor(task),
        mode: entry.value.mode,
      );
      if (registered != null) {
        _scheduled[task.id] = entry.value;
      }
    }
  }

  String _bodyFor(Task task) {
    final at = task.remindAt!;
    final time = '${at.month}月${at.day}日 '
        '${at.hour.toString().padLeft(2, '0')}:'
        '${at.minute.toString().padLeft(2, '0')}';
    return task.dueAt == null ? '提醒时间：$time' : '待办时间：$time';
  }

  static bool _sameMinute(DateTime a, DateTime b) =>
      a.year == b.year &&
      a.month == b.month &&
      a.day == b.day &&
      a.hour == b.hour &&
      a.minute == b.minute;

  /// 供测试观察当前注册情况。
  Map<String, ({DateTime at, int mode})> get scheduled =>
      Map.unmodifiable(_scheduled);
}

/// 常驻调度器：在 HomeShell 初始化时读一次就会一直活着，直到 App 退出。
///
/// 关键：必须 `keepAlive()`。HomeShell 只在 initState 里 `read` 一次，没有
/// 任何 widget `watch` 它；普通 Provider 一旦没有监听者就会被 Riverpod 回收，
/// `onDispose` 里会把任务流的订阅取消掉 —— 表现就是「设了提醒却永远不注册
/// 闹钟，到点没反应」。keepAlive 之后它才真正常驻到 App 退出。
/// 切换空间时由上层显式 invalidate 触发重建（见 space 切换逻辑）。
final taskReminderSchedulerProvider = Provider<TaskReminderScheduler>((ref) {
  // 先声明常驻，再建立订阅，避免任何一帧的空窗被回收。
  ref.keepAlive();
  final scheduler = TaskReminderScheduler(NotificationService.instance);
  final tasks = ref.watch(taskRepositoryProvider).watchAll();
  scheduler.start(tasks);
  ref.onDispose(() => unawaited(scheduler.dispose()));
  return scheduler;
});
