/// 番茄钟的纯逻辑状态机。
///
/// 刻意不依赖 Flutter、不读取系统时钟：所有时间点都由调用方传入，
/// 这样单元测试可以用固定时间驱动，不用等真实的两分钟。
library;

/// 专注 / 短休息。长休息留到后续版本再加，避免 MVP 阶段状态过多。
enum PomodoroPhase { focus, shortBreak }

enum PomodoroStatus { idle, running, paused, finished }

class PomodoroEngine {
  PomodoroEngine({
    this.focusDuration = const Duration(minutes: 25),
    this.breakDuration = const Duration(minutes: 5),
  }) : _remaining = focusDuration;

  final Duration focusDuration;
  final Duration breakDuration;

  PomodoroPhase _phase = PomodoroPhase.focus;
  PomodoroStatus _status = PomodoroStatus.idle;

  /// 暂停 / 空闲时保存的剩余时长；运行中则以 [_endsAt] 为准。
  Duration _remaining;
  DateTime? _endsAt;

  PomodoroPhase get phase => _phase;
  PomodoroStatus get status => _status;

  bool get isRunning => _status == PomodoroStatus.running;
  bool get isFocus => _phase == PomodoroPhase.focus;

  /// 当前阶段的总时长，用于画进度环。
  Duration get total =>
      _phase == PomodoroPhase.focus ? focusDuration : breakDuration;

  /// 当前剩余时长（四舍五入到秒，避免界面显示 24:59.999）。
  Duration remainingAt(DateTime now) {
    if (_status == PomodoroStatus.running && _endsAt != null) {
      final left = _endsAt!.difference(now);
      if (left.isNegative) return Duration.zero;
      return Duration(seconds: left.inSeconds);
    }
    return _remaining;
  }

  /// 0..1 的完成比例。
  double progressAt(DateTime now) {
    final t = total.inMilliseconds;
    if (t <= 0) return 1;
    final done = (t - remainingAt(now).inMilliseconds) / t;
    return done.clamp(0.0, 1.0);
  }

  /// 开始或继续。
  void start(DateTime now) {
    if (_status == PomodoroStatus.running) return;
    if (_remaining <= Duration.zero) _remaining = total;
    _endsAt = now.add(_remaining);
    _status = PomodoroStatus.running;
  }

  void pause(DateTime now) {
    if (_status != PomodoroStatus.running) return;
    _remaining = remainingAt(now);
    _endsAt = null;
    _status = PomodoroStatus.paused;
  }

  /// 放弃当前这一轮，回到本阶段的初始状态。
  void reset() {
    _status = PomodoroStatus.idle;
    _endsAt = null;
    _remaining = total;
  }

  /// 由外部定时器每秒调用一次；返回 true 表示这一轮刚刚走完。
  bool tick(DateTime now) {
    if (_status != PomodoroStatus.running || _endsAt == null) return false;
    if (now.isBefore(_endsAt!)) return false;
    _remaining = Duration.zero;
    _endsAt = null;
    _status = PomodoroStatus.finished;
    return true;
  }

  /// 结算完成的一轮，并进入下一个阶段（专注 → 休息 → 专注）。
  void advance() {
    _phase = _phase == PomodoroPhase.focus
        ? PomodoroPhase.shortBreak
        : PomodoroPhase.focus;
    _status = PomodoroStatus.idle;
    _endsAt = null;
    _remaining = total;
  }

  /// 跳过当前阶段（不记录为完成）。
  void skip() => advance();
}
