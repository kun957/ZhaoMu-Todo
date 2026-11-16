import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/day.dart';
import '../../core/theme.dart';
import '../focus/focus_page.dart';
import '../settings/settings_page.dart';
import 'task_list_page.dart';
import 'task_providers.dart';

/// 应用外壳：窄屏用底部导航，宽屏自动切成左侧导航栏，
/// 页面本身完全复用（靠宽度断点，而不是平台判断）。
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _index = 0;
  Timer? _midnightTimer;

  static const List<({String label, IconData icon, IconData selected})> _tabs =
      [
    (label: '今天', icon: Icons.today_outlined, selected: Icons.today),
    (label: '明天', icon: Icons.event_outlined, selected: Icons.event),
    (label: '全部', icon: Icons.inbox_outlined, selected: Icons.inbox),
    (label: '专注', icon: Icons.timer_outlined, selected: Icons.timer),
    (label: '设置', icon: Icons.settings_outlined, selected: Icons.settings),
  ];

  static const List<Widget> _pages = [
    TaskListPage(mode: TaskViewMode.today),
    TaskListPage(mode: TaskViewMode.tomorrow),
    TaskListPage(mode: TaskViewMode.all),
    FocusPage(),
    SettingsPage(),
  ];

  @override
  void initState() {
    super.initState();
    _scheduleMidnightRefresh();
  }

  /// 应用常驻过夜时，「今天」要跟着零点滚动，否则第二天打开还是昨天。
  void _scheduleMidnightRefresh() {
    _midnightTimer?.cancel();
    final now = DateTime.now();
    final nextMidnight = addDays(startOfDay(now), 1);
    _midnightTimer = Timer(
      nextMidnight.difference(now) + const Duration(seconds: 1),
      () {
        ref.read(todayProvider.notifier).state = startOfDay(DateTime.now());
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
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final body = IndexedStack(index: _index, children: _pages);

    if (!wide) {
      return Scaffold(
        body: body,
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (value) => setState(() => _index = value),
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
            selectedIndex: _index,
            onDestinationSelected: (value) => setState(() => _index = value),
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
                    '轻清单',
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
