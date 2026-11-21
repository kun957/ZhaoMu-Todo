// 日期条从「左右箭头翻周」改成「滑动翻周」后的回归测试：
// 1) 箭头确实没了；2) 滑动能翻周且保留同一个星期几；
// 3) 滑到别的周后右下角浮出「回到今天」，点一下回到今天。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/catch_up.dart';
import 'package:todo/core/day.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/date_strip.dart';
import 'package:todo/features/tasks/day_page.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/back_to_today_button.dart';

void main() {
  // 2026-11-18 是周三，所在周为 11/16（周一）～ 11/22（周日）。
  final today = DateTime(2026, 11, 18);

  ProviderContainer makeContainer({
    bool withTasks = false,
    SharedPreferences? prefs,
  }) {
    final container = ProviderContainer(
      overrides: [
        // 首页的「每日遗留提醒」要读偏好；这里统一关掉，避免提示卡挤动布局。
        if (prefs != null) sharedPreferencesProvider.overrideWithValue(prefs),
        todayProvider.overrideWith((ref) => today),
        if (withTasks) ...[
          dayTasksProvider.overrideWith(
            (ref, day) => Stream<List<Task>>.value(const []),
          ),
          inboxTasksProvider.overrideWith(
            (ref) => Stream<List<Task>>.value(const []),
          ),
          // 首页同时会查一次逾期待办；这里给个空流，别真去开数据库。
          overdueTasksProvider.overrideWith(
            (ref) => Stream<List<Task>>.value(const []),
          ),
        ],
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Widget wrap(ProviderContainer container, Widget child) {
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: child),
    );
  }

  testWidgets('日期条上不再有左右箭头', (tester) async {
    final container = makeContainer();
    await tester.pumpWidget(
      wrap(container, const Scaffold(body: DateStrip())),
    );

    expect(find.byIcon(Icons.chevron_left), findsNothing);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    expect(find.byTooltip('上一周'), findsNothing);
    expect(find.byTooltip('下一周'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('向右滑回上一周，仍选中同一个星期几', (tester) async {
    final container = makeContainer();
    await tester.pumpWidget(
      wrap(container, const Scaffold(body: DateStrip())),
    );

    expect(container.read(selectedDateProvider), today);

    await tester.fling(find.byType(PageView), const Offset(320, 0), 1200);
    await tester.pumpAndSettle();

    expect(
      container.read(selectedDateProvider),
      addDays(today, -7),
      reason: '滑回上一周应该落在上周三（11/11）',
    );
  });

  testWidgets('向左滑到下一周，仍选中同一个星期几', (tester) async {
    final container = makeContainer();
    await tester.pumpWidget(
      wrap(container, const Scaffold(body: DateStrip())),
    );

    await tester.fling(find.byType(PageView), const Offset(-320, 0), 1200);
    await tester.pumpAndSettle();

    expect(
      container.read(selectedDateProvider),
      addDays(today, 7),
      reason: '滑到下一周应该落在下周三（11/25）',
    );
  });

  testWidgets('外部改日期时日期条会自己滑到那一周', (tester) async {
    final container = makeContainer();
    await tester.pumpWidget(
      wrap(container, const Scaffold(body: DateStrip())),
    );

    container.read(selectedDateProvider.notifier).state = DateTime(2026, 12, 9);
    await tester.pumpAndSettle();

    final jumped = container.read(selectedDateProvider);
    expect(isSameDay(jumped, DateTime(2026, 12, 9)), isTrue);
    expect(
      find.text('9'),
      findsWidgets,
      reason: '12/9 那一周应该已经滑到眼前',
    );
  });

  testWidgets('滑到别的周后出现「回到今天」，点一下回到今天', (tester) async {
    SharedPreferences.setMockInitialValues(
      {CatchUpController.enabledKey: false},
    );
    final prefs = await SharedPreferences.getInstance();
    final container = makeContainer(withTasks: true, prefs: prefs);
    await tester.pumpWidget(wrap(container, const DayPage()));
    await tester.pumpAndSettle();

    expect(
      find.byType(BackToTodayButton),
      findsNothing,
      reason: '停在今天时不该占版面',
    );

    await tester.fling(find.byType(PageView), const Offset(-320, 0), 1200);
    await tester.pumpAndSettle();

    expect(isSameDay(container.read(selectedDateProvider), addDays(today, 7)),
        isTrue);
    expect(
      find.byType(BackToTodayButton),
      findsOneWidget,
      reason: '离开今天之后右下角要浮出回到今天的圆钮',
    );

    await tester.tap(find.byType(BackToTodayButton));
    await tester.pumpAndSettle();

    expect(
      container.read(selectedDateProvider),
      today,
      reason: '点「今天」应该直接回到今天',
    );
    expect(find.byType(BackToTodayButton), findsNothing);
  });

  testWidgets('窄屏 + 大字号下日期条不溢出', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 780 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = makeContainer();
    await tester.pumpWidget(
      wrap(
        container,
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
          child: const Scaffold(body: DateStrip()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull, reason: '日期条高度要跟着字号放宽');
  });
}
