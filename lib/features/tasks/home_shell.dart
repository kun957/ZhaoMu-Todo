import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/day.dart';
import '../../core/theme.dart';
import '../calendar/calendar_page.dart';
import '../focus/focus_page.dart';
import '../settings/settings_page.dart';
import '../stats/stats_page.dart';
import 'day_page.dart';
import 'task_providers.dart';

/// 应用外壳：窄屏用底部导航，宽屏自动切成左侧导航栏。
///
/// 四个入口对应四个使用场景：看今天的任务、看整月安排、专注、设置。
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  Timer? _midnightTimer;

  static const List<({String label, IconData icon, IconData selected})> _tabs =
      [
    (label: '首页', icon: Icons.home_outlined, selected: Icons.home),
    (
      label: '日历',
      icon: Icons.calendar_month_outlined,
      selected: Icons.calendar_month
    ),
    (label: '专注', icon: Icons.timer_outlined, selected: Icons.timer),
    (
      label: '统计',
      icon: Icons.bar_chart_outlined,
      selected: Icons.bar_chart,
    ),
    (label: '设置', icon: Icons.settings_outlined, selected: Icons.settings),
  ];

  static const List<Widget> _pages = [
    DayPage(),
    CalendarPage(),
    FocusPage(),
    StatsPage(),
    SettingsPage(),
  ];

  @override
  void initState() {
    super.initState();
    _scheduleMidnightRefresh();
  }

  /// 应用常驻过夜时，「今天」要跟着零点滚动。
  /// 如果用户当时正停在「今天」，选中日期也一起跳到新的一天。
  void _scheduleMidnightRefresh() {
    _midnightTimer?.cancel();
    final now = DateTime.now();
    final nextMidnight = addDays(startOfDay(now), 1);
    _midnightTimer = Timer(
      nextMidnight.difference(now) + const Duration(seconds: 1),
      () {
        final oldToday = ref.read(todayProvider);
        final selected = ref.read(selectedDateProvider);
        final newToday = startOfDay(DateTime.now());
        ref.read(todayProvider.notifier).state = newToday;
        if (isSameDay(selected, oldToday)) {
          ref.read(selectedDateProvider.notifier).state = newToday;
        }
        _scheduleMidnightRefresh();
      },
    );
  }

  @override
  void dispose() {
    _midnightTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final index = ref.watch(homeTabProvider);
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final body = IndexedStack(index: index, children: _pages);

    if (!wide) {
      return Scaffold(
        body: body,
        bottomNavigationBar: NavigationBar(
          selectedIndex: index,
          onDestinationSelected: (value) =>
              ref.read(homeTabProvider.notifier).state = value,
          destinations: [
            for (final tab in _tabs)
              NavigationDestination(
                icon: Icon(tab.icon),
                selectedIcon: Icon(tab.selected),
                label: tab.label,
              ),
          ],
        ),
      );
    }

    final theme = Theme.of(context);
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            extended: true,
            minExtendedWidth: 220,
            backgroundColor: theme.colorScheme.surface,
            selectedIndex: index,
            onDestinationSelected: (value) =>
                ref.read(homeTabProvider.notifier).state = value,
            leading: Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 20),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: kBrandGreen,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: const Icon(
                      Icons.check_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '朝暮Todo',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            destinations: [
              for (final tab in _tabs)
                NavigationRailDestination(
                  icon: Icon(tab.icon),
                  selectedIcon: Icon(tab.selected),
                  label: Text(tab.label),
                ),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ],
      ),
    );
  }
}
