import 'package:flutter_test/flutter_test.dart';
import 'package:todo/features/focus/pomodoro_engine.dart';

void main() {
  final t0 = DateTime(2026, 11, 16, 9);

  group('番茄钟状态机', () {
    test('初始处于 25 分钟专注空闲态', () {
      final engine = PomodoroEngine();
      expect(engine.phase, PomodoroPhase.focus);
      expect(engine.status, PomodoroStatus.idle);
      expect(engine.remainingAt(t0), const Duration(minutes: 25));
    });

    test('开始后倒计时，暂停后冻结，继续后接着走', () {
      final engine = PomodoroEngine();
      engine.start(t0);
      expect(engine.remainingAt(t0.add(const Duration(minutes: 5))),
          const Duration(minutes: 20));

      engine.pause(t0.add(const Duration(minutes: 5)));
      expect(engine.status, PomodoroStatus.paused);
      expect(engine.remainingAt(t0.add(const Duration(minutes: 30))),
          const Duration(minutes: 20));

      final resumeAt = t0.add(const Duration(minutes: 30));
      engine.start(resumeAt);
      expect(engine.remainingAt(resumeAt.add(const Duration(minutes: 20))),
          Duration.zero);
    });

    test('时间到 tick 返回 true 并进入 finished', () {
      final engine = PomodoroEngine();
      engine.start(t0);
      final doneAt = t0.add(const Duration(minutes: 25));
      expect(engine.tick(doneAt.subtract(const Duration(seconds: 1))), isFalse);
      expect(engine.tick(doneAt), isTrue);
      expect(engine.status, PomodoroStatus.finished);
      expect(engine.remainingAt(doneAt), Duration.zero);
    });

    test('完成后进入 5 分钟短休息', () {
      final engine = PomodoroEngine();
      engine.start(t0);
      engine.tick(t0.add(const Duration(minutes: 25)));
      engine.advance();
      expect(engine.phase, PomodoroPhase.shortBreak);
      expect(engine.status, PomodoroStatus.idle);
      expect(engine.remainingAt(t0), const Duration(minutes: 5));
    });

    test('休息结束回到专注阶段', () {
      final engine = PomodoroEngine();
      engine.advance();
      expect(engine.phase, PomodoroPhase.shortBreak);
      engine.advance();
      expect(engine.phase, PomodoroPhase.focus);
      expect(engine.remainingAt(t0), const Duration(minutes: 25));
    });

    test('reset 清空进度回到本阶段起点', () {
      final engine = PomodoroEngine();
      engine.start(t0);
      engine.tick(t0.add(const Duration(minutes: 25)));
      engine.reset();
      expect(engine.status, PomodoroStatus.idle);
      expect(engine.remainingAt(t0), const Duration(minutes: 25));
    });

    test('进度环比例在 0 到 1 之间', () {
      final engine = PomodoroEngine();
      expect(engine.progressAt(t0), 0);
      engine.start(t0);
      final half = t0.add(const Duration(minutes: 12, seconds: 30));
      expect(engine.progressAt(half), closeTo(0.5, 0.01));
      // 时间走过头（还没来得及 tick）时，进度停在满格而不是溢出
      expect(engine.progressAt(t0.add(const Duration(hours: 1))), 1.0);
    });
  });

  group('可调专注时长', () {
    test('按预设时长装填，进度环按新总时长算', () {
      final engine =
          PomodoroEngine(preset: const PomodoroPreset(focusMinutes: 50));
      expect(engine.remainingAt(t0), const Duration(minutes: 50));
      expect(engine.total, const Duration(minutes: 50));
      engine.start(t0);
      expect(
        engine.progressAt(t0.add(const Duration(minutes: 25))),
        closeTo(0.5, 0.001),
      );
    });

    test('时长卡在 5 到 120 分钟之间', () {
      expect(PomodoroPreset.clampFocusMinutes(1), kMinFocusMinutes);
      expect(PomodoroPreset.clampFocusMinutes(0), kMinFocusMinutes);
      expect(PomodoroPreset.clampFocusMinutes(-30), kMinFocusMinutes);
      expect(PomodoroPreset.clampFocusMinutes(121), kMaxFocusMinutes);
      expect(PomodoroPreset.clampFocusMinutes(999), kMaxFocusMinutes);
      expect(PomodoroPreset.clampFocusMinutes(30), 30);
      expect(PomodoroPreset.clampFocusMinutes(29.6), 30);
    });

    test('休息时长跟着专注时长走：长轮次给 10 分钟', () {
      final short = const PomodoroPreset().copyWithFocusMinutes(45);
      expect(short.focusMinutes, 45);
      expect(short.breakMinutes, 5);

      final long = const PomodoroPreset().copyWithFocusMinutes(60);
      expect(long.breakMinutes, 10);
      expect(
        const PomodoroPreset().copyWithFocusMinutes(120).breakMinutes,
        10,
      );
    });

    test('空闲时改时长立刻生效，且不算「被迫重来」', () {
      final engine = PomodoroEngine();
      engine.start(t0);
      engine.reset();
      final restarted =
          engine.applyPreset(const PomodoroPreset(focusMinutes: 45), t0);
      expect(restarted, isFalse);
      expect(engine.status, PomodoroStatus.idle);
      expect(engine.remainingAt(t0), const Duration(minutes: 45));
    });

    test('休息阶段改时长只影响休息时长', () {
      final engine = PomodoroEngine();
      engine.advance();
      expect(engine.phase, PomodoroPhase.shortBreak);
      engine.applyPreset(
        const PomodoroPreset(focusMinutes: 90, breakMinutes: 10),
        t0,
      );
      expect(engine.remainingAt(t0), const Duration(minutes: 10));
    });

    test('计时中把时长拖长：保留已过去的时间，只挪终点', () {
      final engine = PomodoroEngine();
      engine.start(t0);
      final at = t0.add(const Duration(minutes: 10));
      final restarted =
          engine.applyPreset(const PomodoroPreset(focusMinutes: 60), at);
      expect(restarted, isFalse);
      expect(engine.status, PomodoroStatus.running);
      // 已经过了 10 分钟：60 - 10 = 剩 50 分钟
      expect(engine.remainingAt(at), const Duration(minutes: 50));
      expect(
        engine.progressAt(at),
        closeTo(10 / 60, 0.001),
      );
    });

    test('计时中把时长拖短到已用时间以内：只能重来', () {
      final engine = PomodoroEngine();
      engine.start(t0);
      final at = t0.add(const Duration(minutes: 20));
      final restarted =
          engine.applyPreset(const PomodoroPreset(focusMinutes: 15), at);
      expect(restarted, isTrue);
      expect(engine.status, PomodoroStatus.idle);
      expect(engine.remainingAt(at), const Duration(minutes: 15));
    });

    test('同一份时长重复设置不触发任何改动', () {
      final engine = PomodoroEngine();
      engine.start(t0);
      final at = t0.add(const Duration(minutes: 5));
      expect(
        engine.applyPreset(const PomodoroPreset(), at),
        isFalse,
      );
      expect(engine.status, PomodoroStatus.running);
      expect(engine.remainingAt(at), const Duration(minutes: 20));
    });

    test('换时长后下一次 advance 按新配置排期', () {
      final engine = PomodoroEngine();
      engine.applyPreset(
        const PomodoroPreset(focusMinutes: 120, breakMinutes: 10),
        t0,
      );
      engine.start(t0);
      expect(engine.tick(t0.add(const Duration(minutes: 120))), isTrue);
      engine.advance();
      expect(engine.phase, PomodoroPhase.shortBreak);
      expect(engine.remainingAt(t0), const Duration(minutes: 10));
      engine.advance();
      expect(engine.remainingAt(t0), const Duration(minutes: 120));
    });
  });
}
