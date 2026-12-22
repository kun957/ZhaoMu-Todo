// 番茄专注会话持久化的回归测试：杀掉后台 / 重启后按绝对结束时间继续，
// 若期间已经到点则补写专注记录并推进阶段，不能让这一轮凭空消失。
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/notification_service.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/focus_repository.dart';
import 'package:todo/features/focus/pomodoro_controller.dart';
import 'package:todo/features/focus/pomodoro_engine.dart';
import 'package:todo/features/focus/pomodoro_session_store.dart';

typedef _Scheduled = ({DateTime when, String title, String body});

final DateTime _base = DateTime(2026, 12, 22, 10);

Task _task(String id) => Task(
      id: id,
      title: '写周报',
      notes: '',
      dueAt: null,
      priority: 2,
      done: false,
      deleted: false,
      sortOrder: 1000,
      createdAt: _base,
      updatedAt: _base,
      completedAt: null,
      recurrence: '',
    );

class _FakeNotifier implements PomodoroNotifier {
  final List<_Scheduled> nativeScheduled = [];
  final List<({String title, String body})> shown = [];

  @override
  Future<bool> scheduleFocusAlarm({
    required DateTime when,
    required String title,
    required String body,
  }) async {
    nativeScheduled.add((when: when, title: title, body: body));
    return true;
  }

  @override
  Future<void> cancelFocusAlarm() async {}

  @override
  Future<int?> scheduleAt({
    required DateTime when,
    required String title,
    required String body,
  }) async =>
      1;

  @override
  Future<void> cancel(int? id) async {}

  @override
  Future<void> show({required String title, required String body}) async {
    shown.add((title: title, body: body));
  }
}

class _Harness {
  _Harness({Map<String, Object> seed = const {}}) {
    SharedPreferences.setMockInitialValues(seed);
  }

  late final SharedPreferences prefs;
  late final AppDatabase db;
  late final PomodoroSessionStore store;
  late final _FakeNotifier notifier;
  DateTime now = _base;

  Future<void> init() async {
    prefs = await SharedPreferences.getInstance();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    store = PomodoroSessionStore(prefs);
    notifier = _FakeNotifier();
  }

  PomodoroController controller() => PomodoroController(
        FocusRepository(db),
        preset: const PomodoroPreset(focusMinutes: 25, breakMinutes: 5),
        notifications: notifier,
        sessionStore: store,
        now: () => now,
      );

  Future<void> close() async {
    await db.close();
  }
}

void main() {
  late _Harness h;

  setUp(() async {
    h = _Harness();
    await h.init();
  });

  tearDown(() async {
    await h.close();
  });

  test('杀掉后台重进，仍在倒计时的专注按原结束时间恢复并重挂闹钟', () async {
    final first = h.controller();
    first.start();
    first.linkTask(_task('task-1'));
    await pumpEventQueue();
    expect(h.notifier.nativeScheduled, hasLength(1));

    // 模拟过了 10 分钟后进程被杀，重新启动一个 controller
    h.now = _base.add(const Duration(minutes: 10));
    first.dispose();
    final second = h.controller();
    addTearDown(second.dispose);
    await pumpEventQueue();

    expect(second.state.isRunning, isTrue);
    expect(second.state.phase, PomodoroPhase.focus);
    expect(second.state.remaining, const Duration(minutes: 15));
    expect(second.restoredLinkedTaskId, 'task-1');
    expect(h.notifier.nativeScheduled, hasLength(2));
    expect(h.notifier.nativeScheduled.last.when,
        _base.add(const Duration(minutes: 25)));
    expect(h.store.readSession(), isNotNull);
  });

  test('暂停后重进保持暂停态与剩余时长，不重新挂闹钟', () async {
    final first = h.controller();
    first.start();
    await pumpEventQueue();
    h.now = _base.add(const Duration(minutes: 7));
    first.pause();
    await pumpEventQueue();
    first.dispose();

    final second = h.controller();
    addTearDown(second.dispose);
    await pumpEventQueue();

    expect(second.state.isPaused, isTrue);
    expect(second.state.remaining, const Duration(minutes: 18));
    expect(h.notifier.nativeScheduled, hasLength(1));
    expect(h.store.readSession()?.status, PomodoroStatus.paused);
  });

  test('后台期间已到点，重进补写专注记录并进入下一阶段，不重复响铃', () async {
    final first = h.controller();
    first.start();
    first.linkTask(_task('task-9'));
    await pumpEventQueue();
    first.dispose();

    h.now = _base.add(const Duration(minutes: 40));
    final second = h.controller();
    addTearDown(second.dispose);
    await pumpEventQueue();

    final sessions = await h.db.select(h.db.focusSessions).get();
    expect(sessions, hasLength(1));
    expect(sessions.first.taskId, 'task-9');
    expect(sessions.first.durationSeconds, 25 * 60);
    expect(sessions.first.endedAt, _base.add(const Duration(minutes: 25)));
    expect(sessions.first.startedAt, _base);

    expect(second.state.phase, PomodoroPhase.shortBreak);
    expect(second.state.status, PomodoroStatus.idle);
    expect(h.store.readSession(), isNull);
    expect(h.notifier.nativeScheduled, hasLength(1));
    expect(h.notifier.shown, isEmpty);
    expect(second.takePendingRestoreNotice(), '专注完成，休息 5 分钟');
  });

  test('放弃与跳过会清掉会话，下次进入不再恢复', () async {
    final first = h.controller();
    first.start();
    await pumpEventQueue();
    expect(h.store.readSession(), isNotNull);

    first.reset();
    await pumpEventQueue();
    expect(h.store.readSession(), isNull);

    first.start();
    await pumpEventQueue();
    first.skip();
    await pumpEventQueue();
    expect(h.store.readSession(), isNull);
  });

  test('损坏的持久化数据不会让专注页起不来', () async {
    await h.close();
    final broken = _Harness(seed: {
      PomodoroSessionStore.sessionKey: '{not-json',
      PomodoroSessionStore.linkedTaskKey: 'task-x',
    });
    await broken.init();
    addTearDown(broken.close);
    final controller = broken.controller();
    addTearDown(controller.dispose);
    await pumpEventQueue();

    expect(controller.state.status, PomodoroStatus.idle);
    expect(controller.restoredLinkedTaskId, 'task-x');
  });
}
