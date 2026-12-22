import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/notification_service.dart';
import '../../data/database.dart';
import '../../data/focus_repository.dart';
import 'pomodoro_engine.dart';
import 'pomodoro_session_store.dart';

/// 界面要渲染的那一份番茄钟状态。
class PomodoroViewState {
  const PomodoroViewState({
    required this.phase,
    required this.status,
    required this.remaining,
    required this.progress,
    required this.total,
    required this.preset,
    this.linkedTask,
  });

  final PomodoroPhase phase;
  final PomodoroStatus status;
  final Duration remaining;
  final double progress;

  /// 当前这一轮的总时长（专注途中改了设置也不会变，见 [PomodoroEngine.total]）。
  final Duration total;

  /// 用户选定的时长配置。
  final PomodoroPreset preset;

  /// 「轻触选择专注事件」选中的任务；null 表示这轮不关联任务。
  final Task? linkedTask;

  bool get isRunning => status == PomodoroStatus.running;
  bool get isPaused => status == PomodoroStatus.paused;
  bool get isFinished => status == PomodoroStatus.finished;
  bool get isFocus => phase == PomodoroPhase.focus;

  /// 已经开始倒了（含暂停），界面上「本轮时长」就不该再随手改。
  bool get isInProgress => status != PomodoroStatus.idle;

  /// 下一轮实际会用的时长：专注阶段看 focus，休息阶段看 break。
  int get plannedMinutes => isFocus ? preset.focusMinutes : preset.breakMinutes;

  PomodoroViewState copyWith({
    PomodoroPhase? phase,
    PomodoroStatus? status,
    Duration? remaining,
    double? progress,
    Duration? total,
    PomodoroPreset? preset,
    Task? linkedTask,
    bool clearLinkedTask = false,
  }) {
    return PomodoroViewState(
      phase: phase ?? this.phase,
      status: status ?? this.status,
      remaining: remaining ?? this.remaining,
      progress: progress ?? this.progress,
      total: total ?? this.total,
      preset: preset ?? this.preset,
      linkedTask: clearLinkedTask ? null : (linkedTask ?? this.linkedTask),
    );
  }
}

/// 把纯逻辑状态机接到真实时钟、数据库、本地持久化与通知上。
///
/// 每 500ms 刷新一次界面；时间到的那一刻写一条专注记录并发通知，
/// 然后自动切到下一个阶段。进行中的会话落在 SharedPreferences，
/// 杀后台 / 重启后按绝对结束时间继续，不会丢失这一轮专注。
class PomodoroController extends StateNotifier<PomodoroViewState> {
  PomodoroController(
    this._repository, {
    required PomodoroPreset preset,
    PomodoroEngine? engine,
    PomodoroNotifier? notifications,
    PomodoroSessionStore? sessionStore,
    DateTime Function()? now,
  })  : _notifications = notifications ?? NotificationService.instance,
        _sessionStore = sessionStore,
        _clock = now ?? DateTime.now,
        super(_initial(preset)) {
    _linkedTaskId = _sessionStore?.readLinkedTaskId();
    if (engine != null) {
      _engine = engine;
    } else {
      final snapshot = _sessionStore?.readSession();
      if (snapshot == null) {
        _engine = PomodoroEngine(preset: preset);
      } else {
        final nowTime = _clock();
        _engine = PomodoroEngine.restored(
          preset: snapshot.preset,
          phase: snapshot.phase,
          status: snapshot.status,
          total: snapshot.totalMs,
          remaining: snapshot.remainingMs,
          endsAt: snapshot.endsAtMs == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(snapshot.endsAtMs!),
        );
        if (snapshot.status == PomodoroStatus.running &&
            _engine.endsAt != null) {
          if (nowTime.isBefore(_engine.endsAt!)) {
            // 还在倒计时：接着走，并把系统闹钟重新挂回（覆盖安装 / 重启会清掉它）。
            _startTicker();
            _scheduleEndNotice(nowTime);
          } else {
            // 杀后台 / 关机期间已经到点：系统闹钟当时已响（或开机时被清理），
            // 这里补写这一轮专注记录并推进阶段，不再重复弹闹钟。
            _completeRound(_engine.endsAt!, notify: false);
          }
        }
      }
    }
    _emit();
  }

  static PomodoroViewState _initial(PomodoroPreset preset) => PomodoroViewState(
        phase: PomodoroPhase.focus,
        status: PomodoroStatus.idle,
        remaining: preset.focusDuration,
        progress: 0,
        total: preset.focusDuration,
        preset: preset,
      );

  final FocusRepository _repository;
  final PomodoroNotifier _notifications;
  final PomodoroSessionStore? _sessionStore;
  final DateTime Function() _clock;
  final StreamController<String> _notices =
      StreamController<String>.broadcast();

  late final PomodoroEngine _engine;

  Timer? _ticker;

  /// 已预定的「这一轮结束」提醒：原生系统闹钟 or 插件定时通知 id。
  bool _focusAlarmScheduled = false;
  int? _scheduledId;

  /// 调度代数：暂停 / 放弃 / 重排时 +1，让还没返回的异步调度自行撤掉，
  /// 免得在取消之后又把一个闹钟挂回系统。
  int _scheduleVersion = 0;

  /// 关联任务的 id（持久保存；即使没开始计时也记得选了哪件事）。
  String? _linkedTaskId;

  /// 恢复会话时发现上一轮已在后台到点，等页面订阅后再弹的提示。
  String? _pendingRestoreNotice;

  /// 一轮结束时向界面推一条提示（页面用它弹 SnackBar）。
  Stream<String> get notices => _notices.stream;

  /// 引擎实际生效的时长配置（恢复时可能与设置页里的值短暂不同）。
  PomodoroPreset get preset => _engine.preset;

  /// 恢复后还没填回界面对象的关联任务 id。
  String? get restoredLinkedTaskId =>
      state.linkedTask == null ? _linkedTaskId : null;

  /// 是否有一条恢复会话产生的延迟提示（页面订阅 notices 后取走）。
  String? takePendingRestoreNotice() {
    final message = _pendingRestoreNotice;
    _pendingRestoreNotice = null;
    return message;
  }

  /// 页面打开后按持久化的 id 把关联任务对象填回界面。
  void applyRestoredLinkedTask(Task? task) {
    if (task == null || _linkedTaskId != task.id || state.linkedTask != null) {
      return;
    }
    _emit(linkedTask: task);
  }

  void start() {
    final now = _clock();
    _engine.start(now);
    _startTicker();
    _scheduleEndNotice(now);
    _persist();
    _emit();
  }

  void pause() {
    _engine.pause(_clock());
    _stopTicker();
    unawaited(_cancelEndNotice());
    _persist();
    _emit();
  }

  /// 放弃当前这一轮：不写记录。
  void reset() {
    _stopTicker();
    unawaited(_cancelEndNotice());
    _engine.reset();
    _clearSession();
    _emit();
  }

  /// 跳过当前阶段：不写记录，直接进入下一阶段。
  void skip() {
    _stopTicker();
    unawaited(_cancelEndNotice());
    _engine.skip();
    _clearSession();
    _emit();
  }

  /// 换一套时长。正在跑的那一轮被强行重置时返回 true，好让界面说一声。
  bool applyPreset(PomodoroPreset preset) {
    final now = _clock();
    final restarted = _engine.applyPreset(preset, now);
    if (restarted) {
      _stopTicker();
      unawaited(_cancelEndNotice());
      _clearSession();
    } else if (_engine.isRunning) {
      // 终点挪了，系统通知也得跟着挪
      _scheduleEndNotice(now);
      _persist();
    } else if (_engine.isPaused) {
      _persist();
    }
    _emit();
    return restarted;
  }

  /// 关联这一轮要专注的任务；传 null 表示取消关联。
  ///
  /// 允许在计时途中改关联 —— 用户常常是「先开始，再想清楚这一轮做哪件事」，
  /// 只要在这一轮结算之前定下来，记录里的 taskId 就是对的。
  void linkTask(Task? task) {
    _linkedTaskId = task?.id;
    unawaited(_sessionStore?.writeLinkedTaskId(_linkedTaskId));
    _persist();
    _emit(linkedTask: task, clearLinkedTask: task == null);
  }

  /// 把「这一轮结束」预定到系统闹钟里 —— 切后台、息屏、Doze 都能准时响铃。
  void _scheduleEndNotice(DateTime now) {
    unawaited(_cancelEndNotice());
    final version = _scheduleVersion;
    final isFocus = _engine.isFocus;
    final minutes = _engine.total.inMinutes;
    final when = _engine.endsAt ?? now.add(_engine.remainingAt(now));
    final title = isFocus ? '专注结束' : '休息结束';
    final body = isFocus
        ? '$minutes 分钟完成了，起来活动一下吧'
        : '准备好开始下一轮专注了吗';
    unawaited(() async {
      if (await _notifications.scheduleFocusAlarm(
        when: when,
        title: title,
        body: body,
      )) {
        if (version == _scheduleVersion) {
          _focusAlarmScheduled = true;
        } else {
          // 调度还没返回时用户暂停 / 放弃了，立刻撤掉。
          await _notifications.cancelFocusAlarm();
        }
        return;
      }
      // 非 Android 或原生通道不可用时退回插件定时通知。
      final id = await _notifications.scheduleAt(
        when: when,
        title: title,
        body: body,
      );
      if (version == _scheduleVersion) {
        _scheduledId = id;
      } else if (id != null) {
        await _notifications.cancel(id);
      }
    }());
  }

  Future<void> _cancelEndNotice() async {
    _scheduleVersion++;
    _focusAlarmScheduled = false;
    final id = _scheduledId;
    _scheduledId = null;
    await _notifications.cancelFocusAlarm();
    await _notifications.cancel(id);
  }

  void _persist() {
    final store = _sessionStore;
    if (store == null) return;
    final status = _engine.status;
    if (status != PomodoroStatus.running && status != PomodoroStatus.paused) {
      unawaited(store.clearSession());
      return;
    }
    unawaited(store.writeSession(PomodoroSessionSnapshot(
      phase: _engine.phase,
      status: status,
      totalMs: _engine.total,
      remainingMs: _engine.remainingAt(_clock()),
      endsAtMs: status == PomodoroStatus.running
          ? _engine.endsAt?.millisecondsSinceEpoch
          : null,
      preset: _engine.preset,
      linkedTaskId: _linkedTaskId,
    )));
  }

  void _clearSession() => unawaited(_sessionStore?.clearSession());

  void _startTicker() {
    _stopTicker();
    _ticker =
        Timer.periodic(const Duration(milliseconds: 500), (_) => _onTick());
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  void _onTick() {
    final now = _clock();
    if (!_engine.tick(now)) {
      _emit();
      return;
    }
    _completeRound(now, notify: true);
  }

  /// 结算完成的一轮，并进入下一阶段。
  ///
  /// [endsAt] 是本轮理论结束时间（后台恢复时用快照里的绝对时间，补写记录才准）。
  void _completeRound(DateTime endsAt, {required bool notify}) {
    _stopTicker();
    final wasFocus = _engine.isFocus;
    final total = _engine.total;

    // 已经预定过系统闹钟 / 通知的话到点会自己响，这里只补推送给界面的提示，
    // 避免前台结算时再弹一条普通通知造成双响；后台恢复时闹钟也已响过。
    final hadReminder = _focusAlarmScheduled || _scheduledId != null;
    _focusAlarmScheduled = false;
    _scheduledId = null;

    final nextBreak = _engine.preset.breakMinutes;
    if (wasFocus) {
      unawaited(
        _repository.record(
          startedAt: endsAt.subtract(total),
          duration: total,
          // 结算时把这一轮关联的任务一起写进记录
          taskId: _linkedTaskId,
        ),
      );
      if (notify && !hadReminder) {
        unawaited(
          _notifications.show(
            title: '专注结束',
            body: '${total.inMinutes} 分钟完成了，起来活动一下吧',
          ),
        );
      }
      _announce('专注完成，休息 $nextBreak 分钟', notify: notify);
    } else {
      if (notify && !hadReminder) {
        unawaited(
          _notifications.show(
            title: '休息结束',
            body: '准备好开始下一轮专注了吗',
          ),
        );
      }
      _announce('休息结束，开始下一轮吧', notify: notify);
    }

    _engine.advance();
    _clearSession();
    _emit();
  }

  void _announce(String message, {required bool notify}) {
    if (notify) {
      _notices.add(message);
    } else {
      _pendingRestoreNotice = message;
    }
  }

  void _emit({
    Task? linkedTask,
    bool clearLinkedTask = false,
  }) {
    final now = _clock();
    state = state.copyWith(
      phase: _engine.phase,
      status: _engine.status,
      remaining: _engine.remainingAt(now),
      progress: _engine.progressAt(now),
      total: _engine.total,
      preset: _engine.preset,
      linkedTask: linkedTask,
      clearLinkedTask: clearLinkedTask,
    );
  }

  @override
  void dispose() {
    _stopTicker();
    _notices.close();
    super.dispose();
  }
}
