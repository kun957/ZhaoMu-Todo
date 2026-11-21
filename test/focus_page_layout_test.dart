import 'package:drift/native.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/focus/focus_page.dart';
import 'package:todo/features/tasks/task_providers.dart';

/// 用内存库顶掉真实 SQLite 文件：专注页要读「今日统计」，
/// 空库会立刻给出 0 个番茄，不会真的去动用户的本地数据。
Widget _harness(SharedPreferences prefs, AppDatabase db) {
  return ProviderScope(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      databaseProvider.overrideWithValue(db),
    ],
    child: MaterialApp(
      theme: AppTheme.light(),
      home: const FocusPage(),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<SharedPreferences> prefs([
    Map<String, Object> seed = const {},
  ]) async {
    SharedPreferences.setMockInitialValues(seed);
    return SharedPreferences.getInstance();
  }

  /// 把页面从树上摘掉，再把 drift 关闭流查询排的零延迟定时器跑完，
  /// 否则测试结束时会报「A Timer is still pending」。
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 1));
  }

  Future<SharedPreferences> pumpPage(
    WidgetTester tester, {
    Size size = const Size(1080, 2340),
    Map<String, Object> seed = const {},
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final store = await prefs(seed);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(_harness(store, db));
    await tester.pump();
    return store;
  }

  testWidgets('窄屏手机上不溢出，时长滑块不再常驻页面', (tester) async {
    await pumpPage(tester);

    expect(find.text('专注'), findsOneWidget);
    // 改版后：滑进去对话框了，页面上不该有 Slider
    expect(find.byType(Slider), findsNothing);
    expect(find.text('轻触修改时长'), findsOneWidget);
    expect(find.text('25:00'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('横屏/小高度时也不溢出（内容可滚动）', (tester) async {
    await pumpPage(tester, size: const Size(2340, 900));

    expect(tester.takeException(), isNull);
    expect(find.byType(SingleChildScrollView), findsWidgets);
    await unmount(tester);
  });

  testWidgets('轻触时间弹出时长对话框，确定后落盘并更新读数', (tester) async {
    final store = await pumpPage(tester);

    // 轻触中间的时间
    await tester.tap(find.text('25:00'));
    await tester.pumpAndSettle();

    expect(find.text('番茄专注时长：25 分钟'), findsOneWidget);
    expect(find.textContaining('科学建议'), findsOneWidget);

    // 把对话框里的滑块拖到最右端 = 120 分钟
    final slider = find.byType(Slider);
    final rect = tester.getRect(slider);
    await tester.dragFrom(
      rect.centerLeft + const Offset(12, 0),
      Offset(rect.width, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('番茄专注时长：120 分钟'), findsOneWidget);

    await tester.tap(find.text('确定修改'));
    await tester.pumpAndSettle();

    expect(find.byType(Slider), findsNothing);
    expect(find.text('120:00'), findsOneWidget);
    expect(store.getInt('pomodoro_focus_minutes'), 120);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('对话框「恢复默认」回到 25 分钟', (tester) async {
    await pumpPage(tester, seed: {
      'pomodoro_focus_minutes': 60,
      'pomodoro_break_minutes': 10,
    });

    await tester.tap(find.text('60:00'));
    await tester.pumpAndSettle();
    // 已经是默认值以外的值时，「恢复默认」可点
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();

    expect(find.text('番茄专注时长：25 分钟'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('超过 60 分钟时读数不取余（90 → 90:00）', (tester) async {
    await pumpPage(tester, seed: {
      'pomodoro_focus_minutes': 90,
      'pomodoro_break_minutes': 10,
    });

    // 曾经写成 inMinutes.remainder(60)，90 分钟会错显成 30:00
    expect(find.text('90:00'), findsOneWidget);
    expect(find.text('30:00'), findsNothing);
    await unmount(tester);
  });

  testWidgets('启动时从偏好里恢复上次的时长', (tester) async {
    await pumpPage(tester, seed: {
      'pomodoro_focus_minutes': 45,
      'pomodoro_break_minutes': 5,
    });

    expect(find.text('45:00'), findsOneWidget);
    expect(find.textContaining('专注 45 分钟'), findsWidgets);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('计时中轻触时间不弹对话框（时长锁定）', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.text('开始专注'));
    await tester.pump();

    // 锁定态下不显示「轻触修改时长」的提示
    expect(find.text('轻触修改时长'), findsNothing);
    await tester.tap(find.textContaining(':').first);
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsNothing);

    // 收尾：放弃这一轮，避免 500ms 计时器在测试结束后还在跑
    await tester.tap(find.text('放弃'));
    await tester.pump();
    await unmount(tester);
  });

  testWidgets('计时数字完整显示，不被圆环裁切', (tester) async {
    await pumpPage(tester);

    // 「文本存在」不等于「看得全」：FittedBox 松约束下 Text 会被折行/裁切，
    // 所以这里检查渲染出来的实际宽度是否足够放下整段文字。
    final clock = tester.renderObject<RenderParagraph>(
      find.text('25:00'),
    );
    final sized = tester.getSize(find.text('25:00'));
    final natural = clock.getMaxIntrinsicWidth(double.infinity);

    expect(clock.didExceedMaxLines, isFalse);
    expect(
      sized.width,
      greaterThanOrEqualTo(natural - 0.5),
      reason: '计时数字被裁切了：渲染宽 ${sized.width}，需要 $natural',
    );
    await unmount(tester);
  });

  testWidgets('未关联任务时显示「轻触选择专注事件」', (tester) async {
    await pumpPage(tester);

    expect(find.text('轻触选择专注事件'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('轻触选择专注事件 → 选中一条待办 → 页面显示关联', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    final store = await prefs();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    // 先造一条待办，供弹层选择
    await db.into(db.tasks).insert(
          TasksCompanion.insert(
            id: 'task-1',
            title: '修 R2 起弧偏移',
            createdAt: DateTime(2026, 11, 17, 9),
            updatedAt: DateTime(2026, 11, 17, 9),
          ),
        );

    await tester.pumpWidget(_harness(store, db));
    await tester.pump();

    await tester.tap(find.text('轻触选择专注事件'));
    await tester.pumpAndSettle();

    // 弹层里应当出现那条待办
    final row = find.text('修 R2 起弧偏移');
    expect(row, findsOneWidget);

    await tester.tap(row);
    await tester.pumpAndSettle();

    // 回到页面，关联区显示任务标题
    expect(find.text('修 R2 起弧偏移'), findsOneWidget);
    expect(find.text('本轮专注已关联这件事'), findsOneWidget);
    expect(find.text('轻触选择专注事件'), findsNothing);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('取消关联后回到「轻触选择专注事件」', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    final store = await prefs();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await db.into(db.tasks).insert(
          TasksCompanion.insert(
            id: 'task-1',
            title: '修 R2 起弧偏移',
            createdAt: DateTime(2026, 11, 17, 9),
            updatedAt: DateTime(2026, 11, 17, 9),
          ),
        );

    await tester.pumpWidget(_harness(store, db));
    await tester.pump();

    await tester.tap(find.text('轻触选择专注事件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('修 R2 起弧偏移'));
    await tester.pumpAndSettle();
    expect(find.text('本轮专注已关联这件事'), findsOneWidget);

    await tester.tap(find.byTooltip('取消关联'));
    await tester.pumpAndSettle();

    expect(find.text('轻触选择专注事件'), findsOneWidget);
    expect(find.text('本轮专注已关联这件事'), findsNothing);
    await unmount(tester);
  });
}
