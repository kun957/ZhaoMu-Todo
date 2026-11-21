import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../core/scroll_behavior.dart';
import 'task_providers.dart';

/// 顶部日期条：一周 7 天，左右滑动翻周，点哪天就选哪天。
///
/// 只改 [selectedDateProvider]，页面自然跟着换，不需要额外的页面状态。
/// 左右箭头已经去掉——滑动手势比点小三角更顺手，也省出两格宽度给日期。
class DateStrip extends ConsumerStatefulWidget {
  const DateStrip({super.key});

  @override
  ConsumerState<DateStrip> createState() => _DateStripState();
}

class _DateStripState extends ConsumerState<DateStrip> {
  /// 以首次构建时所在的那一周为原点，从中间页起步、前后各留 520 周；
  /// 这样往哪个方向都能一直滑下去，实感就是「无限翻周」。
  static const int _originPage = 520;
  static const int _pageCount = _originPage * 2 + 1;

  late final DateTime _originWeek;
  late final PageController _controller;
  int _page = _originPage;

  /// 程序性翻周（点「回到今天」、外部改日期）时忽略 onPageChanged 的回写，
  /// 否则会把选中日期改到动画途经的那几周上。
  bool _jumping = false;

  @override
  void initState() {
    super.initState();
    _originWeek = startOfWeek(ref.read(todayProvider));
    // 以选中日期所在那一周为起点，页面被重建时也不会突然跳回今天那一周
    _page = _pageOf(ref.read(selectedDateProvider));
    _controller = PageController(initialPage: _page);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 第 [page] 页对应的周一。
  DateTime _weekAt(int page) => addDays(_originWeek, (page - _originPage) * 7);

  /// 某天落在第几页。整周对齐，所以跨夏令时也只是差一小时，四舍五入到周即可。
  int _pageOf(DateTime day) {
    final weeks =
        (startOfWeek(day).difference(_originWeek).inHours / (24 * 7)).round();
    return (_originPage + weeks).clamp(0, _pageCount - 1);
  }

  void _select(DateTime day) {
    ref.read(selectedDateProvider.notifier).state = startOfDay(day);
  }

  /// 把日期条滚到 [page] 那一周。
  Future<void> _goToPage(int page) async {
    if (!_controller.hasClients || page == _page) return;
    final distance = (page - _page).abs();
    _jumping = true;
    _page = page;
    if (distance > 2) {
      // 一次跳很远（比如回到几周前的今天）时不逐周扫过去，直接落点
      _controller.jumpToPage(page);
    } else {
      await _controller.animateToPage(
        page,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }
    if (!mounted) return;
    _jumping = false;
    // 动画要是被用户中途拖走，就以真正停下的那一周为准，
    // 免得日期条显示这一周、选中日期却还留在原来那一周。
    final actual = _controller.page?.round() ?? page;
    if (actual != page) _onPageChanged(actual);
  }

  /// 用户把某一周滑到眼前：选中同一个星期几，
  /// 「周三滑到下周还是周三」，和系统日历的手感一致。
  void _onPageChanged(int page) {
    if (_jumping) return;
    _page = page;
    final selected = ref.read(selectedDateProvider);
    final target = addDays(_weekAt(page), selected.weekday - 1);
    if (!isSameDay(target, selected)) _select(target);
  }

  @override
  Widget build(BuildContext context) {
    final today = ref.watch(todayProvider);
    final selected = ref.watch(selectedDateProvider);

    // 选中日期被别处改掉（点「回到今天」、从别处跳日期）时，日期条跟着滑过去。
    ref.listen<DateTime>(selectedDateProvider, (previous, next) {
      if (_pageOf(next) == _page) return;
      // 布局阶段不能直接驱动 ScrollController，等这一帧结束再滚
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _goToPage(_pageOf(ref.read(selectedDateProvider)));
      });
    });

    // PageView 必须有确定的高度：按文字缩放留足格子内容，避免大字号下溢出。
    //
    // 高度是「星期文字 + 日期圆 + 今天的小点」三段拼出来的：
    // 圆从 36 收到 30、行间空隙从 6/4 压到 3/2，整条日期带矮了约 30dp，
    // 待办列表因此能多露出大半条。字号放大时圆跟着长，不会顶出数字。
    final theme = Theme.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final labelStyle = theme.textTheme.labelSmall;
    final labelHeight = textScaler.scale(labelStyle?.fontSize ?? 11) *
        (labelStyle?.height ?? 1.5);
    final numberStyle = theme.textTheme.titleSmall;
    final numberHeight = textScaler.scale(numberStyle?.fontSize ?? 14) *
        (numberStyle?.height ?? 1.43);
    final circleSize = math.max(30.0, numberHeight + 8);
    // 上下各 2 的内边距 + 星期 + 3 + 圆 + 2 + 今天的小点 3，
    // 末尾留 2dp 余量：文字行高的取整方式会随字号变，卡得太死会溢出零点几像素。
    final stripHeight = 4 + labelHeight + 3 + circleSize + 2 + 3 + 2;

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 0),
      child: SizedBox(
        height: stripHeight,
        // 桌面端默认只认触摸拖拽；放开鼠标/触控板才能在电脑上滑动翻周。
        child: ScrollConfiguration(
          behavior: const DragAnywhereScrollBehavior(),
          child: PageView.builder(
            controller: _controller,
            onPageChanged: _onPageChanged,
            itemCount: _pageCount,
            itemBuilder: (context, index) {
              final days = weekOf(_weekAt(index));
              return Row(
                children: [
                  for (final day in days)
                    Expanded(
                      child: _DayCell(
                        day: day,
                        circleSize: circleSize,
                        isToday: isSameDay(day, today),
                        isSelected: isSameDay(day, selected),
                        onTap: () => _select(day),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.circleSize,
    required this.isToday,
    required this.isSelected,
    required this.onTap,
  });

  final DateTime day;

  /// 日期圆的直径：默认 30，系统字号放大时跟着长大。
  final double circleSize;
  final bool isToday;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final Color circleColor;
    final Color textColor;
    if (isSelected) {
      circleColor = scheme.primary;
      textColor = scheme.onPrimary;
    } else if (isToday) {
      circleColor = scheme.primaryContainer;
      textColor = scheme.onPrimaryContainer;
    } else {
      circleColor = Colors.transparent;
      textColor = scheme.onSurface;
    }

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              kWeekdayShort[day.weekday - 1],
              style: theme.textTheme.labelSmall?.copyWith(
                height: 1.45,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 3),
            Container(
              width: circleSize,
              height: circleSize,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: circleColor,
              ),
              child: Text(
                '${day.day}',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: textColor,
                  fontWeight:
                      isSelected || isToday ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Container(
              width: 3,
              height: 3,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isToday ? scheme.primary : Colors.transparent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
