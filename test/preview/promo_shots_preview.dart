// 宣传片素材出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/promo_shots_preview.dart --update-goldens
//
// 只出宣传片缺的那几张：专注页的空闲 / 运行中 / 完成。其余场景用已有 golden。
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/focus_repository.dart';
import 'package:todo/features/focus/focus_page.dart';
import 'package:todo/features/focus/focus_providers.dart';
import 'package:todo/features/focus/pomodoro_controller.dart';
import 'package:todo/features/focus/pomodoro_engine.dart';

Future<void> _loadFonts() async {
  final loader = FontLoader(kAppFontFamily);
  for (final path in [
    'assets/fonts/NotoSansSC-Regular.ttf',
    'assets/fonts/NotoSansSC-Medium.ttf',
    'assets/fonts/NotoSansSC-SemiBold.ttf',
  ]) {
    final bytes = await File(path).readAsBytes();
    loader.addFont(
      Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)),
    );
  }
  await loader.load();
}

Future<ByteData?> _loadIconsFromSdk() async {
  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 8; i++) {
    final file = File(
      '${dir.path}/bin/cache/artifacts/material_fonts/'
      'materialicons-regular.otf',
    );
    if (file.existsSync()) {
      final bytes = await file.readAsBytes();
      return ByteData.view(Uint8List.fromList(bytes).buffer);
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return null;
}

Future<void> _loadMaterialIcons() async {
  ByteData? data;
  for (final asset in const [
    'fonts/MaterialIcons-Regular.otf',
    'packages/material_ui/fonts/MaterialIcons-Regular.otf',
  ]) {
    try {
      data = await rootBundle.load(asset);
      break;
    } catch (_) {
      continue;
    }
  }
  data ??= await _loadIconsFromSdk();
  if (data == null) return;

  final loader = FontLoader('MaterialIcons');
  loader.addFont(Future.value(data));
  await loader.load();
}

/// 让这次的番茄钟停在指定状态，不接真实时钟（测试里 `DateTime.now()`
/// 不会前进，走真控制器只会永远停在 25:00）。
class _FrozenPomodoro extends PomodoroController {
  _FrozenPomodoro(
    super.repository, {
    required PomodoroViewState initial,
  }) : super(preset: initial.preset) {
    state = initial;
  }

  @override
  void dispose() {
    // 不启动 ticker，也就没有需要收尾的东西；父类 dispose 会取消通知，直接沿用。
    super.dispose();
  }
}

Task _linkedTask() => Task(
      id: 'focus-1',
      title: '把每台设备都改成滑窗偏移特征点算法',
      notes: '',
      priority: 2,
      done: false,
      deleted: false,
      sortOrder: 0,
      createdAt: DateTime(2026, 12, 8, 9),
      updatedAt: DateTime(2026, 12, 8, 9),
      recurrence: '',
    );

PomodoroViewState _state({
  required PomodoroStatus status,
  required String remaining,
  required double progress,
  bool withTask = true,
}) {
  const preset = PomodoroPreset(focusMinutes: 25, breakMinutes: 5);
  return PomodoroViewState(
    phase: PomodoroPhase.focus,
    status: status,
    remaining: Duration(minutes: int.parse(remaining.split(':')[0]),
        seconds: int.parse(remaining.split(':')[1])),
    progress: progress,
    total: preset.focusDuration,
    preset: preset,
    linkedTask: withTask ? _linkedTask() : null,
  );
}

void main() {
  late AppDatabase db;

  setUpAll(() async {
    await _loadFonts();
    await _loadMaterialIcons();
  });

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await db.close();
  });

  Future<void> pumpPreview(
    WidgetTester tester, {
    required PomodoroViewState state,
    bool dark = false,
    Size logical = const Size(360, 780),
  }) async {
    tester.view.physicalSize = Size(logical.width * 3, logical.height * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pomodoroProvider.overrideWith(
            (ref) => _FrozenPomodoro(
              FocusRepository(db),
              initial: state,
            ),
          ),
          todayFocusStatsProvider.overrideWith(
            (ref) => Stream.value(
              const FocusStats(sessions: 4, focused: Duration(minutes: 100)),
            ),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          home: const FocusPage(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> captureGolden(WidgetTester tester, String name) async {
    try {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  testWidgets('preview: 专注空闲', (tester) async {
    await pumpPreview(
      tester,
      state: _state(status: PomodoroStatus.idle, remaining: '25:00', progress: 0),
    );
    await captureGolden(tester, 'focus_idle');
  });

  testWidgets('preview: 专注运行中', (tester) async {
    await pumpPreview(
      tester,
      state: _state(
        status: PomodoroStatus.running,
        remaining: '17:24',
        progress: 0.304,
      ),
    );
    await captureGolden(tester, 'focus_running');
  });

  testWidgets('preview: 专注运行中（深色）', (tester) async {
    await pumpPreview(
      tester,
      dark: true,
      state: _state(
        status: PomodoroStatus.running,
        remaining: '06:12',
        progress: 0.752,
      ),
    );
    await captureGolden(tester, 'focus_running_dark');
  });

  testWidgets('preview: 专注未关联任务', (tester) async {
    await pumpPreview(
      tester,
      state: _state(
        status: PomodoroStatus.paused,
        remaining: '12:40',
        progress: 0.493,
        withTask: false,
      ),
    );
    await captureGolden(tester, 'focus_no_task');
  });
}
