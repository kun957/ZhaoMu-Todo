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
}
