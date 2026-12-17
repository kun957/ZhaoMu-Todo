// 待办提醒调度器的增量 diff 回归测试。
//
// 调度器监听任务流，只该在「新增 / 改时刻 / 删除 / 完成 / 清空」时动系统通知；
// 没变化的同步不该重复注册（否则每改一条待办都会重排全部闹钟）。这里用假的
// 通知后端记录每次 schedule / cancel，逐场景核对。
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/notification_service.dart';
import 'package:todo/core/task_reminder_scheduler.dart';
import 'package:todo/data/database.dart';

DateTime _at(int day, int hour, [int minute = 0]) =>
    DateTime(2026, 12, day, hour, minute);

Task _task(
  String id, {
  DateTime? remindAt,
  int? remindMode,
  String title = '',
  bool done = false,
  bool deleted = false,
}) =>
    Task(
      id: id,
      title: title.isEmpty ? '待办 $id' : title,
      notes: '',
      dueAt: _at(16, 0),
      remindAt: remindAt,
      remindMode: remindMode,
      priority: 1,
      done: done,
      deleted: deleted,
      sortOrder: 0,
      createdAt: _at(15, 0),
      updatedAt: _at(15, 0),
      recurrence: '',
    );

class _FakeNotifications implements TaskReminderNotifications {
  final scheduled = <String, DateTime>{};
  final modes = <String, int>{};
  final cancelled = <String>[];
  int scheduleCalls = 0;

  @override
  Future<int?> scheduleTask({
    required String taskId,
    required DateTime when,
    required String title,
    required String body,
    int mode = 0,
  }) async {
    scheduleCalls++;
    scheduled[taskId] = when;
    modes[taskId] = mode;
    return NotificationService.taskNotificationId(taskId);
  }

  @override
  Future<void> cancelTask(String taskId) async {
    cancelled.add(taskId);
    scheduled.remove(taskId);
  }
}

void main() {
  late _FakeNotifications notifications;
  late TaskReminderScheduler scheduler;

  setUp(() {
    notifications = _FakeNotifications();
    // 固定「现在」，避免测试随真实时间漂移。
    scheduler = TaskReminderScheduler(
      notifications,
      now: () => _at(16, 8),
    );
  });

  test('首次同步只注册未过期、未完成、设了提醒的任务', () async {
    await scheduler.sync([
      _task('a', remindAt: _at(16, 9)),
      _task('b', remindAt: _at(16, 10), done: true),
      _task('c', remindAt: _at(15, 9)), // 已过期
      _task('d'), // 没设提醒
      _task('e', remindAt: _at(16, 11), deleted: true),
    ]);

    expect(notifications.scheduled.keys, {'a'});
    expect(scheduler.scheduled, hasLength(1));
  });

  test('内容变化但提醒时刻没变时不重复注册', () async {
    await scheduler.sync([_task('a', remindAt: _at(16, 9))]);
    expect(notifications.scheduleCalls, 1);

    // 同 id、同一分钟再同步（哪怕内容变了）：不该重排闹钟。
    await scheduler.sync([
      _task('a', remindAt: _at(16, 9), title: '改了标题'),
    ]);
    expect(notifications.scheduleCalls, 1);
  });

  test('改时刻 / 完成 / 删除 / 清空提醒都会取消旧通知', () async {
    await scheduler.sync([
      _task('a', remindAt: _at(16, 9)),
      _task('b', remindAt: _at(16, 10)),
      _task('c', remindAt: _at(16, 11)),
      _task('d', remindAt: _at(16, 12)),
    ]);
    notifications.cancelled.clear();

    await scheduler.sync([
      _task('a', remindAt: _at(16, 14)), // 改时刻
      _task('b', remindAt: _at(16, 10), done: true), // 完成
      // c 被删掉
      _task('d'), // 清空提醒
    ]);

    expect(notifications.cancelled, containsAll(['a', 'b', 'c', 'd']));
    expect(notifications.scheduled.keys, {'a'});
    expect(notifications.scheduled['a'], _at(16, 14));
  });

  test('开机后已过期的提醒不会补注册', () async {
    // 模拟开机很久才打开 App：9 点的提醒现在已经 10 点了。
    final later = TaskReminderScheduler(
      notifications,
      now: () => _at(16, 10),
    );
    await later.sync([_task('a', remindAt: _at(16, 9))]);

    expect(notifications.scheduleCalls, 0);
    expect(later.scheduled, isEmpty);
  });

  test('同一任务 id 推导出的通知 id 稳定', () {
    expect(
      NotificationService.taskNotificationId('task-abc'),
      NotificationService.taskNotificationId('task-abc'),
    );
    expect(
      NotificationService.taskNotificationId('task-abc'),
      isNot(NotificationService.taskNotificationId('task-xyz')),
    );
  });

  test('提醒方式随任务传给通知服务，null 兜底为通知栏', () async {
    await scheduler.sync([
      _task('a', remindAt: _at(16, 9), remindMode: 1),
      _task('b', remindAt: _at(16, 10)), // 老数据：remindMode 为 null
    ]);
    expect(notifications.modes['a'], ReminderMode.alarm);
    expect(notifications.modes['b'], ReminderMode.notification);
  });

  test('只改提醒方式（时刻不变）也会取消旧通知并重注册', () async {
    await scheduler.sync([
      _task('a', remindAt: _at(16, 9), remindMode: 0),
    ]);
    expect(notifications.scheduleCalls, 1);
    expect(notifications.modes['a'], ReminderMode.notification);

    await scheduler.sync([
      _task('a', remindAt: _at(16, 9), remindMode: 1),
    ]);
    // 时刻没变，但方式从通知栏换成闹钟：必须重注册才生效。
    expect(notifications.cancelled, contains('a'));
    expect(notifications.scheduleCalls, 2);
    expect(notifications.modes['a'], ReminderMode.alarm);
  });
}
