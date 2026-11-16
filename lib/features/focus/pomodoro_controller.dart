import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/notification_service.dart';
import '../../data/focus_repository.dart';
import 'pomodoro_engine.dart';

/// 界面要渲染的那一份番茄钟状态。
class PomodoroViewState {
  const PomodoroViewState({
    required this.phase,
    required this.status,
    required this.remaining,
    required this.progress,
  });

  final PomodoroPhase phase;
  final PomodoroStatus status;
  final Duration remaining;
  final double progress;

  bool get isRunning => status == PomodoroStatus.running;
  bool get isPaused => status == PomodoroStatus.paused;
  bool get isFocus => phase == PomodoroPhase.focus;
}

/// 把纯逻辑状态机接到真实时钟、数据库与通知上。
///
/// 每 500ms 刷新一次界面；时间到的那一刻写一条专注记录并发通知，
/// 然后自动切到下一个阶段。
class PomodoroController extends StateNotifier<PomodoroViewState> {
  PomodoroController(this._repository, {PomodoroEngine? engine})
      : _engine = engine ?? PomodoroEngine(),
        super(
          const PomodoroViewState(
            phase: PomodoroPhase.focus,
            status: PomodoroStatus.idle,
            remaining: Duration(minutes: 25),
            progress: 0,
          ),
        ) {
    _emit();
  }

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

  /// 把「这一轮结束」预定到系统通知里 —— 这样切后台、锁屏也能响。
  void _scheduleEndNotice(DateTime now) {
    unawaited(_cancelEndNotice());
    final isFocus = _engine.isFocus;
    final when = now.add(_engine.remainingAt(now));
    unawaited(
      NotificationService.instance
          .scheduleAt(
            when: when,
            title: isFocus ? '专注结束' : '休息结束',
            body: isFocus ? '25 分钟完成了，起来活动一下吧' : '准备好开始下一轮专注了吗',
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

    if (wasFocus) {
      unawaited(
        _repository.record(
          startedAt: now.subtract(total),
          duration: total,
        ),
      );
      if (scheduled == null) {
        unawaited(
          NotificationService.instance.show(
            title: '专注结束',
            body: '25 分钟完成了，起来活动一下吧',
          ),
        );
      }
      _notices.add('专注完成，休息 5 分钟');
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

  void _emit() {
    final now = DateTime.now();
    state = PomodoroViewState(
      phase: _engine.phase,
      status: _engine.status,
      remaining: _engine.remainingAt(now),
      progress: _engine.progressAt(now),
    );
  }

  @override
  void dispose() {
    _stopTicker();
    _notices.close();
    super.dispose();
  }
}
