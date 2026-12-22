// 重进 App 时若上一次番茄专注还没结束，界面应直接落在专注页延续那一轮。
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/focus/pomodoro_engine.dart';
import 'package:todo/features/focus/pomodoro_session_store.dart';
import 'package:todo/features/tasks/home_shell.dart';
import 'package:todo/features/tasks/task_providers.dart';

Future<void> _pumpShell(
  WidgetTester tester, {
  required SharedPreferences prefs,
  required AppDatabase db,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        databaseProvider.overrideWithValue(db),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: const HomeShell(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<SharedPreferences> freshPrefs() async {
    SharedPreferences.setMockInitialValues({});
    return SharedPreferences.getInstance();
  }

  testWidgets('有未结束的番茄专注时，启动直接落在专注页', (tester) async {
    final prefs = await freshPrefs();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final endsAt = DateTime.now().add(const Duration(minutes: 15));
    await PomodoroSessionStore(prefs).writeSession(
      PomodoroSessionSnapshot(
        phase: PomodoroPhase.focus,
        status: PomodoroStatus.running,
        totalMs: const Duration(minutes: 25),
        remainingMs: const Duration(minutes: 15),
        endsAtMs: endsAt.millisecondsSinceEpoch,
        preset: const PomodoroPreset(focusMinutes: 25, breakMinutes: 5),
      ),
    );

    await _pumpShell(tester, prefs: prefs, db: db);
    // HomeShell 启动后有两个 5 秒的延迟任务（图片补传 / 版本检查），跑完它们。
    await tester.pump(const Duration(seconds: 6));

    expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 2);
    expect(find.text('轻触选择专注事件'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('暂停中的番茄专注也会落在专注页', (tester) async {
    final prefs = await freshPrefs();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await PomodoroSessionStore(prefs).writeSession(
      PomodoroSessionSnapshot(
        phase: PomodoroPhase.focus,
        status: PomodoroStatus.paused,
        totalMs: const Duration(minutes: 25),
        remainingMs: const Duration(minutes: 18),
        endsAtMs: null,
        preset: const PomodoroPreset(focusMinutes: 25, breakMinutes: 5),
      ),
    );

    await _pumpShell(tester, prefs: prefs, db: db);
    await tester.pump(const Duration(seconds: 6));

    expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 2);
    expect(find.text('轻触选择专注事件'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('后台已到点的旧会话不会把启动页拽去专注页', (tester) async {
    final prefs = await freshPrefs();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await PomodoroSessionStore(prefs).writeSession(
      PomodoroSessionSnapshot(
        phase: PomodoroPhase.focus,
        status: PomodoroStatus.running,
        totalMs: const Duration(minutes: 25),
        remainingMs: Duration.zero,
        endsAtMs: DateTime.now().subtract(const Duration(minutes: 5))
            .millisecondsSinceEpoch,
        preset: const PomodoroPreset(focusMinutes: 25, breakMinutes: 5),
      ),
    );

    await _pumpShell(tester, prefs: prefs, db: db);
    await tester.pump(const Duration(seconds: 6));

    expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('没有进行中的专注时，启动仍落在首页', (tester) async {
    final prefs = await freshPrefs();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    await _pumpShell(tester, prefs: prefs, db: db);
    await tester.pump(const Duration(seconds: 6));

    expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
