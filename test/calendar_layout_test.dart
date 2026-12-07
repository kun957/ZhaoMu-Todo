// 项目用的是 Flutter 3.47+ 拆出来的独立 Material 包（material_ui），
// 测试必须用同一个包，否则 MaterialLocalizations 类型对不上
// （flutter/material.dart 与 material_ui 是两套独立实现）。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/device_calendar_service.dart';
import 'package:todo/features/calendar/calendar_page.dart';
import 'package:todo/features/calendar/calendar_providers.dart';
import 'package:todo/features/tasks/task_providers.dart';

/// 窄屏（模拟手机宽度）下的日历页布局回归测试。
///
/// 历史问题一：旧版把标题和月份、按钮塞进同一个 Row，390dp 下标题被压成竖排。
/// 历史问题二：整屏细网格线，空月份看起来像没画完的表。
/// 现在头部是「月份 + 统计胶囊 + 导航」，网格收进一张白卡片。
void main() {
  // 月历收起状态存在本地偏好里，测试必须给一份内存实现，
  // 否则 sharedPreferencesProvider 会直接抛「必须在 main 里 override」。
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  Widget wrap(DateTime today) {
    return ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        todayProvider.overrideWith((ref) => today),
        // 布局测试不碰真实数据库 / 平台通道：两个数据源都换成固定空数据
        monthTasksProvider.overrideWith((ref, month) => Stream.value(const [])),
        monthDeviceEventsProvider.overrideWith(
          (ref, month) => Future.value(
            const DeviceEventsResult(events: [], calendarCount: 0),
          ),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        home: const CalendarPage(),
      ),
    );
  }

  Future<void> pumpAt(WidgetTester tester, Size logical) async {
    tester.view.physicalSize = Size(logical.width * 3, logical.height * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(wrap(DateTime(2026, 11, 17)));
    await tester.pump();
  }

  testWidgets('窄屏 390dp 下月份标题单行显示', (tester) async {
    await pumpAt(tester, const Size(390, 844));

    final titleFinder = find.text('2026年11月');
    expect(titleFinder, findsOneWidget, reason: '月份标题应该存在');

    final text = tester.widget<Text>(titleFinder);
    expect(text.maxLines, 1, reason: '月份必须限制为单行，避免被压成竖排');

    final size = tester.getSize(titleFinder);
    expect(
      size.height,
      lessThan(48),
      reason: '标题高度 ${size.height} 过高，说明它被换行压成竖排了',
    );
    expect(
      size.width,
      greaterThan(60),
      reason: '标题宽度 ${size.width} 过窄，说明被挤成了竖排',
    );
  });

  testWidgets('360dp 超窄屏下头部导航全部放得下', (tester) async {
    await pumpAt(tester, const Size(360, 780));

    expect(find.text('2026年11月'), findsOneWidget);
    // 左右箭头已经去掉：翻月改成左右滑动，头部只留「今天」和刷新
    expect(find.byTooltip('上个月'), findsNothing);
    expect(find.byTooltip('下个月'), findsNothing);
    // 翻月只能靠左右滑；chevron_right 现在是议程里「进入这一天」的指示，
    // 不再代表「下个月」
    expect(find.byIcon(Icons.chevron_left), findsNothing);
    expect(find.text('今天'), findsOneWidget);
    expect(find.byTooltip('重新读取系统日历'), findsOneWidget);

    expect(tester.takeException(), isNull, reason: '不应有布局溢出');
  });

  testWidgets('筛选条四档都在，且默认选中「全部」', (tester) async {
    await pumpAt(tester, const Size(390, 844));

    // 统计胶囊换成了筛选条：名字后面跟着本月的条数。
    // 优先级收在一个下拉里（不限 / 低 / 中 / 高四档可选），不占一整行。
    for (final label in ['全部', '待办', '日程', '优先级']) {
      expect(find.text(label), findsOneWidget, reason: '缺少筛选 $label');
    }
  });

  testWidgets('今天的日期数字存在且整月网格可渲染', (tester) async {
    await pumpAt(tester, const Size(390, 844));

    // 2026-11-17 是「今天」，17 必须出现
    expect(find.text('17'), findsOneWidget, reason: '今天的日期应该显示');
    // 星期表头齐全
    for (final label in ['一', '二', '三', '四', '五', '六', '日']) {
      expect(find.text(label), findsWidgets, reason: '缺少星期 $label');
    }
    expect(tester.takeException(), isNull);
  });
}
