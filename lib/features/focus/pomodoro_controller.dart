import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/notification_service.dart';
import '../../data/database.dart';
import '../../data/focus_repository.dart';
import 'pomodoro_engine.dart';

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

/// 把纯逻辑状态机接到真实时钟、数据库与通知上。
///
/// 每 500ms 刷新一次界面；时间到的那一刻写一条专注记录并发通知，
/// 然后自动切到下一个阶段。
class PomodoroController extends StateNotifier<PomodoroViewState> {
  PomodoroController(
    this._repository, {
    required PomodoroPreset preset,
    PomodoroEngine? engine,
  })  : _engine = engine ?? PomodoroEngine(preset: preset),
        super(_initial(preset)) {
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
  final PomodoroEngine _engine;
  final StreamController<String> _notices =
      StreamController<String>.broadcast();

  Timer? _ticker;

  /// 已预定的「这一轮结束」通知 id，暂停/放弃时取消。
  int? _scheduledId;

  /// 一轮结束时向界面推一条提示（页面用它弹 SnackBar）。
  Stream<String> get notices => _notices.stream;

  void start() {
    final now = DateTime.now();
    _engine.start(now);
    _startTicker();
    _scheduleEndNotice(now);
    _emit();
  }

  void pause() {
    _engine.pause(DateTime.now());
    _stopTicker();
    unawaited(_cancelEndNotice());
    _emit();
  }

  /// 放弃当前这一轮：不写记录。
  void reset() {
    _stopTicker();
    unawaited(_cancelEndNotice());
    _engine.reset();
    _emit();
  }

  /// 跳过当前阶段：不写记录，直接进入下一阶段。
  void skip() {
    _stopTicker();
    unawaited(_cancelEndNotice());
    _engine.skip();
    _emit();
  }

  /// 换一套时长。正在跑的那一轮被强行重置时返回 true，好让界面说一声。
  bool applyPreset(PomodoroPreset preset) {
    final restarted = _engine.applyPreset(preset, DateTime.now());
    if (restarted) {
      _stopTicker();
      unawaited(_cancelEndNotice());
    } else if (_engine.isRunning) {
      // 终点挪了，系统通知也得跟着挪
      _scheduleEndNotice(DateTime.now());
    }
    _emit();
    return restarted;
  }

  /// 关联这一轮要专注的任务；传 null 表示取消关联。
  ///
  /// 允许在计时途中改关联 —— 用户常常是「先开始，再想清楚这一轮做哪件事」，
  /// 只要在这一轮结算之前定下来，记录里的 taskId 就是对的。
  void linkTask(Task? task) {
    _emit(linkedTask: task, clearLinkedTask: task == null);
  }

  /// 把「这一轮结束」预定到系统通知里 —— 这样切后台、锁屏也能响。
  void _scheduleEndNotice(DateTime now) {
    unawaited(_cancelEndNotice());
    final isFocus = _engine.isFocus;
    final minutes = _engine.total.inMinutes;
    unawaited(
      NotificationService.instance
          .scheduleAt(
            when: now.add(_engine.remainingAt(now)),
            title: isFocus ? '专注结束' : '休息结束',
            body: isFocus ? '$minutes 分钟完成了，起来活动一下吧' : '准备好开始下一轮专注了吗',
          )
          .then((id) => _scheduledId = id),
    );
  }

  Future<void> _cancelEndNotice() async {
    final id = _scheduledId;
    _scheduledId = null;
    await NotificationService.instance.cancel(id);
  }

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
    final now = DateTime.now();
    if (!_engine.tick(now)) {
      _emit();
      return;
    }

    // 这一轮刚刚结束：先结算，再进入下一阶段。
    _stopTicker();
    final wasFocus = _engine.isFocus;
    final total = _engine.total;

    // 已经预定过通知的话系统会自己弹，这里只补推送给界面的提示，避免重复。
    final scheduled = _scheduledId;
    _scheduledId = null;

    final nextBreak = _engine.preset.breakMinutes;
    if (wasFocus) {
      unawaited(
        _repository.record(
          startedAt: now.subtract(total),
          duration: total,
          // 结算时把这一轮关联的任务一起写进记录
          taskId: state.linkedTask?.id,
        ),
      );
      if (scheduled == null) {
        unawaited(
          NotificationService.instance.show(
            title: '专注结束',
            body: '${total.inMinutes} 分钟完成了，起来活动一下吧',
          ),
        );
      }
      _notices.add('专注完成，休息 $nextBreak 分钟');
    } else {
      if (scheduled == null) {
        unawaited(
          NotificationService.instance.show(
            title: '休息结束',
            body: '准备好开始下一轮专注了吗',
          ),
        );
      }
      _notices.add('休息结束，开始下一轮吧');
    }

    _engine.advance();
    _emit();
  }

  void _emit({
    Task? linkedTask,
    bool clearLinkedTask = false,
  }) {
    final now = DateTime.now();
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
