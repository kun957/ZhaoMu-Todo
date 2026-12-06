import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';

/// 年月选择面板：点页头的月份标题弹出。
///
/// 以前想翻到明年 3 月，得在月历上向左滑四次——翻得越远越难瞄。
/// 日历类应用（Google / Notion）都会让标题可点，直接选年月跳过去。
/// 这里只放「年 + 12 个月」两个维度，不做完整的日期选择器：
/// 选完还要选哪一天的话，用户自然会回到格子里点。
Future<DateTime?> showMonthPicker(
  BuildContext context, {
  required DateTime current,
}) {
  final wide = MediaQuery.sizeOf(context).width >= 900;
  final panel = MonthPickerPanel(current: current);

  if (wide) {
    return showDialog<DateTime>(
      context: context,
      builder: (_) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: panel,
        ),
      ),
    );
  }

  // isScrollControlled + 可滚：矮屏（或大字号）上面板会长过高默认上限，
  // 不放开限制就只能看到 10 月。限制 0.8 屏高，剩下的让内容自己滚。
  return showModalBottomSheet<DateTime>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      child: SingleChildScrollView(child: panel),
    ),
  );
}

/// 面板内容：年份左右切换 + 12 个月网格。
class MonthPickerPanel extends StatefulWidget {
  const MonthPickerPanel({super.key, required this.current});

  final DateTime current;

  @override
  State<MonthPickerPanel> createState() => _MonthPickerPanelState();
}

class _MonthPickerPanelState extends State<MonthPickerPanel> {
  late int _year = widget.current.year;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final today = DateTime.now();

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '选择月份',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                // 回到本月：翻远了才找得到，和页头的「今天」是同一个意思
                if (_year != today.year)
                  TextButton(
                    onPressed: () => setState(() => _year = today.year),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: Text(
                      '今年',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: scheme.primary,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                _YearArrow(
                  icon: Icons.chevron_left,
                  tooltip: '上一年',
                  onPressed: () => setState(() => _year -= 1),
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      '$_year 年',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                      ),
                    ),
                  ),
                ),
                _YearArrow(
                  icon: Icons.chevron_right,
                  tooltip: '下一年',
                  onPressed: () => setState(() => _year += 1),
                ),
              ],
            ),
            const SizedBox(height: 8),
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 2.1,
              children: [
                for (var month = 1; month <= 12; month++)
                  _MonthCell(
                    label: '$month 月',
                    selected: _year == widget.current.year &&
                        month == widget.current.month,
                    isThisMonth: _year == today.year && month == today.month,
                    onTap: () =>
                        Navigator.of(context).pop(DateTime(_year, month, 1)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _YearArrow extends StatelessWidget {
  const _YearArrow({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 20),
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        foregroundColor: scheme.onSurfaceVariant,
        minimumSize: const Size(36, 36),
        padding: EdgeInsets.zero,
      ),
    );
  }
}

/// 一个月份格子：当前正在看的那一档填充主色，真实「本月」用描边标出。
///
/// 两个状态分开画是有意的：翻到去年时不能让人以为「今年」被选中了。
class _MonthCell extends StatelessWidget {
  const _MonthCell({
    required this.label,
    required this.selected,
    required this.isThisMonth,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool isThisMonth;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final borderRadius = BorderRadius.circular(kRadius);

    return Material(
      color: selected
          ? scheme.primaryContainer.withValues(alpha: 0.75)
          : scheme.surface,
      borderRadius: borderRadius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            border: Border.all(
              color: selected
                  ? scheme.primary.withValues(alpha: 0.5)
                  : isThisMonth
                      ? scheme.primary.withValues(alpha: 0.45)
                      : scheme.outlineVariant.withValues(alpha: 0.45),
              width: isThisMonth && !selected ? 1.2 : 1,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight:
                  selected || isThisMonth ? FontWeight.w600 : FontWeight.w400,
              color: selected
                  ? scheme.onPrimaryContainer
                  : isThisMonth
                      ? scheme.primary
                      : scheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}
