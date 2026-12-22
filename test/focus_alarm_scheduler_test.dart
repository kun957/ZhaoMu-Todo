// 番茄专注到点提醒的调度回归测试。
//
// 番茄钟不能再只靠 App 进程内的 Timer / 插件定时通知：息屏进入 Doze 后会被
// 省电策略推迟。这里用假的 PomodoroNotifier 记录调用，核对开始计时优先挂
// 原生系统闹钟、暂停/放弃/换时长都撤掉、原生不可用时降级插件通知。
import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/notification_service.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/focus_repository.dart';
import 'package:todo/features/focus/pomodoro_controller.dart';
import 'package:todo/features/focus/pomodoro_engine.dart';

typedef _Scheduled = ({DateTime when, String title, String body});

class _FakeNotifier implements PomodoroNotifier {
  bool nativeResult = true;
  final List<_Scheduled> nativeScheduled = [];
  final List<_Scheduled> pluginScheduled = [];
  int nativeCancelCount = 0;
  final List<int?> pluginCancelled = [];
  final List<({String title, String body})> shown = [];

  /// 人为拖住原生调度返回，用来验证「调度期间被取消」的竞态。
  Future<void> Function()? beforeNativeReturns;

  @override
  Future<bool> scheduleFocusAlarm({
    required DateTime when,
    required String title,
    required String body,
  }) async {
    nativeScheduled.add((when: when, title: title, body: body));
    if (beforeNativeReturns != null) await beforeNativeReturns!();
    return nativeResult;
  }

  @override
  Future<void> cancelFocusAlarm() async {
    nativeCancelCount++;
  }

  @override
  Future<int?> scheduleAt({
    required DateTime when,
    required String title,
    required String body,
  }) async {
    pluginScheduled.add((when: when, title: title, body: body));
    return 4242;
  }

  @override
  Future<void> cancel(int? id) async {
    pluginCancelled.add(id);
  }

  @override
  Future<void> show({
    required String title,
    required String body,
  }) async {
    shown.add((title: title, body: body));
  }
}

Future<void> _withController(
  _FakeNotifier notifier,
  Future<void> Function(PomodoroController controller) body,
) async {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  addTearDown(db.close);
  final controller = PomodoroController(
    FocusRepository(db),
    preset: const PomodoroPreset(focusMinutes: 25, breakMinutes: 5),
    notifications: notifier,
  );
  try {
    await body(controller);
    await pumpEventQueue();
  } finally {
    controller.dispose();
  }
}

void main() {
  test('开始专注优先挂原生系统闹钟，而不是插件定时通知', () async {
    final notifier = _FakeNotifier();
    await _withController(notifier, (controller) async {
      controller.start();
      await pumpEventQueue();

      expect(notifier.nativeScheduled, hasLength(1));
      expect(notifier.nativeScheduled.first.title, '专注结束');
      expect(notifier.nativeScheduled.first.body, contains('25 分钟'));
      expect(notifier.pluginScheduled, isEmpty);
    });
  });

  test('暂停 / 放弃 / 跳过都会撤掉系统闹钟', () async {
    final notifier = _FakeNotifier();
    await _withController(notifier, (controller) async {
      controller.start();
      await pumpEventQueue();
      expect(notifier.nativeCancelCount, 1); // 调度前先清旧闹钟

      controller.pause();
      await pumpEventQueue();
      expect(notifier.nativeCancelCount, 2);

      controller.start();
      await pumpEventQueue();
      controller.reset();
      await pumpEventQueue();
      expect(notifier.nativeCancelCount, 4);

      controller.start();
      await pumpEventQueue();
      controller.skip();
      await pumpEventQueue();
      expect(notifier.nativeCancelCount, 6);
    });
  });

  test('原生闹钟失败时降级到插件定时通知，取消时两边都撤', () async {
    final notifier = _FakeNotifier()..nativeResult = false;
    await _withController(notifier, (controller) async {
      controller.start();
      await pumpEventQueue();

      expect(notifier.pluginScheduled, hasLength(1));
      expect(notifier.pluginScheduled.first.title, '专注结束');

      controller.pause();
      await pumpEventQueue();
      expect(notifier.pluginCancelled, contains(4242));
    });
  });

  test('调度还没返回就被暂停时，会补撤刚挂上的闹钟', () async {
    final notifier = _FakeNotifier();
    await _withController(notifier, (controller) async {
      final gate = Completer<void>();
      notifier.beforeNativeReturns = () => gate.future;
      controller.start();
      await pumpEventQueue();
      expect(notifier.nativeScheduled, hasLength(1));

      controller.pause();
      await pumpEventQueue();
      gate.complete();
      await pumpEventQueue();

      // pause 撤一次，迟到返回的调度再补撤一次。
      expect(notifier.nativeCancelCount, greaterThanOrEqualTo(3));
    });
  });
}
