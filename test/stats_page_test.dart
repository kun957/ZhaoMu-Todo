import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/features/stats/stats_page.dart';
import 'package:todo/features/stats/stats_providers.dart';
import 'package:todo/features/tasks/task_providers.dart';

/// 统计页固定看 2026-11-19（周四），本周是 11/16～11/22。
Widget _wrap(ProviderContainer container) => UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: StatsPage()),
    );

ProviderContainer _container() {
  final container = ProviderContainer(
    overrides: [
      todayProvider.overrideWith((ref) => DateTime(2026, 11, 19)),
      // 数据本身由 aggregate 单测覆盖，这里只看页面与翻周逻辑
      weekStatsProvider.overrideWith(
        (ref) => Stream.value(
          aggregateWeekStats(DateTime(2026, 11, 16), const []),
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  testWidgets('默认停在本周，标题是周一到周日', (tester) async {
    await tester.pumpWidget(_wrap(_container()));
    await tester.pumpAndSettle();

    expect(find.text('本周'), findsOneWidget);
    expect(find.text('2026年11月16日 – 2026年11月22日'), findsNothing);
    expect(find.text('11月16日 – 11月22日'), findsOneWidget);
    expect(find.text('回到本周'), findsNothing);
    // 未来没有「完成」可言，下一周按钮在本周是禁用的
    final next = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.chevron_right),
    );
    expect(next.onPressed, isNull);
  });

  testWidgets('往前翻一周，能看到上周并回到本周', (tester) async {
    final container = _container();
    await tester.pumpWidget(_wrap(container));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithIcon(IconButton, Icons.chevron_left));
    await tester.pumpAndSettle();

    expect(container.read(statsWeekOffsetProvider), -1);
    expect(find.text('上一周'), findsOneWidget);
    expect(find.text('11月9日 – 11月15日'), findsOneWidget);
    expect(find.text('回到本周'), findsOneWidget);

    // 翻到历史周后，「下一周」可以点了
    final next = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.chevron_right),
    );
    expect(next.onPressed, isNotNull);

    await tester.tap(find.text('回到本周'));
    await tester.pumpAndSettle();

    expect(container.read(statsWeekOffsetProvider), 0);
    expect(find.text('本周'), findsOneWidget);
    expect(find.text('11月16日 – 11月22日'), findsOneWidget);
  });

  testWidgets('不会翻到未来周', (tester) async {
    final container = _container();
    await tester.pumpWidget(_wrap(container));
    await tester.pumpAndSettle();

    // 本周点「下一周」不该有任何变化
    await tester.tap(
      find.widgetWithIcon(IconButton, Icons.chevron_right),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();

    expect(container.read(statsWeekOffsetProvider), 0);
  });

  testWidgets('有没有「回到本周」时，下方卡片位置都不跳', (tester) async {
    final container = _container();
    await tester.pumpWidget(_wrap(container));
    await tester.pumpAndSettle();

    final before = tester.getTopLeft(find.text('完成任务')).dy;

    await tester.tap(find.widgetWithIcon(IconButton, Icons.chevron_left));
    await tester.pumpAndSettle();
    final after = tester.getTopLeft(find.text('完成任务')).dy;

    expect(after, before);
  });

  test('周区间跨年时两头都带年份', () {
    expect(weekRangeLabel(DateTime(2026, 11, 16)), '11月16日 – 11月22日');
    expect(
      weekRangeLabel(DateTime(2026, 12, 28)),
      '2026年12月28日 – 2027年1月3日',
    );
    expect(relativeWeekLabel(0), '本周');
    expect(relativeWeekLabel(-1), '上一周');
    expect(relativeWeekLabel(-3), '3 周前');
  });
}
