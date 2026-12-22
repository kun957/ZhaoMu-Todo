/// 番茄钟的纯逻辑状态机。
///
/// 刻意不依赖 Flutter、不读取系统时钟：所有时间点都由调用方传入，
/// 这样单元测试可以用固定时间驱动，不用等真实的两分钟。
library;

/// 专注 / 短休息。长休息留到后续版本再加，避免 MVP 阶段状态过多。
enum PomodoroPhase { focus, shortBreak }

enum PomodoroStatus { idle, running, paused, finished }

/// 专注时长可以调的范围（分钟）。下限 5 分钟还能算一次有效专注，
/// 上限 120 分钟对应「一个上午的深度工作」，两头都不至于离谱。
const int kMinFocusMinutes = 5;
const int kMaxFocusMinutes = 120;

/// 用户选定的一轮时长：专注 + 休息。
///
/// 是一个不可变值，改时长就等于换一份新配置，界面据此判断「这一轮要不要重来」。
class PomodoroPreset {
  const PomodoroPreset({
    this.focusMinutes = 25,
    this.breakMinutes = 5,
  });

  static const PomodoroPreset fallback = PomodoroPreset();

  final int focusMinutes;
  final int breakMinutes;

  Duration get focusDuration => Duration(minutes: focusMinutes);
  Duration get breakDuration => Duration(minutes: breakMinutes);

  /// 分钟数卡到 5–120，顺手四舍五入到整数分钟。
  static int clampFocusMinutes(num minutes) =>
      minutes.round().clamp(kMinFocusMinutes, kMaxFocusMinutes);

  /// 休息时长跟专注时长走：短轮次配短休息，长轮次（≥60 分钟）给 10 分钟缓冲，
  /// 这样拖到 120 分钟也不会出现「专注两小时只歇 5 分钟」的割裂感。
  PomodoroPreset copyWithFocusMinutes(int minutes) {
    final focus = clampFocusMinutes(minutes);
    return PomodoroPreset(
      focusMinutes: focus,
      breakMinutes: focus >= 60 ? 10 : 5,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PomodoroPreset &&
      other.focusMinutes == focusMinutes &&
      other.breakMinutes == breakMinutes;

  @override
  int get hashCode => Object.hash(focusMinutes, breakMinutes);

  @override
  String toString() => 'PomodoroPreset($focusMinutes + $breakMinutes)';
}

class PomodoroEngine {
  PomodoroEngine({PomodoroPreset preset = PomodoroPreset.fallback})
      : _preset = preset,
        _total = preset.focusDuration,
        _remaining = preset.focusDuration;

  /// 从持久化的会话恢复（杀进程 / 重启后继续倒计时）。
  ///
  /// running 以绝对的 [endsAt] 为准，paused 以 [remaining] 为准；
  /// 只接受这两种状态，空闲态直接用默认构造即可。
  PomodoroEngine.restored({
    required PomodoroPreset preset,
    required PomodoroPhase phase,
    required PomodoroStatus status,
    required Duration total,
    Duration? remaining,
    DateTime? endsAt,
  })  : assert(status == PomodoroStatus.running || status == PomodoroStatus.paused),
        assert(status != PomodoroStatus.running || endsAt != null),
        _preset = preset,
        _phase = phase,
        _status = status,
        _total = total,
        _remaining = status == PomodoroStatus.paused && remaining != null
            ? remaining
            : total,
        _endsAt = status == PomodoroStatus.running ? endsAt : null;

  PomodoroPreset _preset;

  PomodoroPhase _phase = PomodoroPhase.focus;
  PomodoroStatus _status = PomodoroStatus.idle;

  /// 暂停 / 空闲时保存的剩余时长；运行中则以 [_endsAt] 为准。
  Duration _remaining;
  DateTime? _endsAt;

  /// 当前阶段的原始总时长，进度环按它算比例。
  ///
  /// 不直接在 getter 里读 preset —— 用户在专注途中改了时长，
  /// 正在跑的这一轮仍要按改动之前约定的时长走完，否则计时会莫名其妙地跳。
  Duration _total;

  PomodoroPreset get preset => _preset;
  PomodoroPhase get phase => _phase;
  PomodoroStatus get status => _status;

  /// 运行中的绝对结束时间，用于持久化与重新挂系统闹钟。
  DateTime? get endsAt => _endsAt;

  bool get isRunning => _status == PomodoroStatus.running;
  bool get isPaused => _status == PomodoroStatus.paused;
  bool get isFocus => _phase == PomodoroPhase.focus;

  /// 当前阶段的总时长，用于画进度环。
  Duration get total => _total;

  /// 当前剩余时长（四舍五入到秒，避免界面显示 24:59.999）。
  Duration remainingAt(DateTime now) {
    final endsAt = _endsAt;
    if (_status == PomodoroStatus.running && endsAt != null) {
      final left = endsAt.difference(now);
      if (left.isNegative) return Duration.zero;
      return Duration(seconds: left.inSeconds);
    }
    return _remaining;
  }

  /// 0..1 的完成比例。
  double progressAt(DateTime now) {
    final t = _total.inMilliseconds;
    if (t <= 0) return 1;
    final done = (t - remainingAt(now).inMilliseconds) / t;
    return done.clamp(0.0, 1.0);
  }

  /// 开始或继续。
  void start(DateTime now) {
    if (_status == PomodoroStatus.running) return;
    if (_remaining <= Duration.zero) _remaining = _total;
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
    _remaining = _total;
  }

  /// 由外部定时器每秒调用一次；返回 true 表示这一轮刚刚走完。
  bool tick(DateTime now) {
    final endsAt = _endsAt;
    if (_status != PomodoroStatus.running || endsAt == null) return false;
    if (now.isBefore(endsAt)) return false;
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
    _reloadTotal();
  }

  /// 跳过当前阶段（不记录为完成）。
  void skip() => advance();

  /// 换一套时长配置，返回 true 表示正在计时的这一轮被重置了。
  ///
  /// 只改时长不影响「此刻在做什么」：
  /// * 空闲 / 已暂停 / 刚结束 —— 直接按新时长重新装填，没什么可惜的；
  /// * 正在跑且新时长比已过去的时间还长 —— 保留进度，只挪动终点；
  /// * 正在跑但新时长已经追不上已过去的时间 —— 只能重来，否则进度环会溢出。
  bool applyPreset(PomodoroPreset preset, DateTime now) {
    if (preset == _preset) return false;
    final wasRunning = isRunning;
    final elapsed = _total - remainingAt(now);

    _preset = preset;

    if (!wasRunning) {
      _reloadTotal();
      return false;
    }

    final next = _phase == PomodoroPhase.focus
        ? preset.focusDuration
        : preset.breakDuration;
    if (next > elapsed) {
      _total = next;
      _endsAt = now.add(next - elapsed);
      return false;
    }

    _reloadTotal();
    _status = PomodoroStatus.idle;
    _endsAt = null;
    return true;
  }

  /// 按当前阶段装上最新时长，并回到空闲态。
  void _reloadTotal() {
    _total = _phase == PomodoroPhase.focus
        ? _preset.focusDuration
        : _preset.breakDuration;
    _remaining = _total;
  }
}
