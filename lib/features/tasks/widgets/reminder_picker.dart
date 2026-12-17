import 'package:material_ui/material_ui.dart';

import '../../../core/notification_service.dart';

/// 提醒设置结果：时刻 + 方式。
typedef ReminderChoice = ({DateTime at, int mode});

/// 一步到位设置提醒：点选日期、滚动选时分、选通知栏 / 闹钟方式。
///
/// 时间是 iOS 风格的时 / 分两列滚轮，手指一滑就选好，不用再手动敲 HH:mm。
/// 日期点一下、方式选一下，三个动作定完。返回 null 表示用户取消，
/// 中途关掉不改动原值。
Future<ReminderChoice?> showReminderPicker({
  required BuildContext context,
  required DateTime now,
  DateTime? initial,
  int initialMode = ReminderMode.notification,
}) {
  return showModalBottomSheet<ReminderChoice>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: _ReminderPicker(
        now: now,
        initial: initial,
        initialMode: initialMode,
      ),
    ),
  );
}

String _two(int n) => n.toString().padLeft(2, '0');

class _ReminderPicker extends StatefulWidget {
  const _ReminderPicker({
    required this.now,
    required this.initial,
    required this.initialMode,
  });

  final DateTime now;
  final DateTime? initial;
  final int initialMode;

  @override
  State<_ReminderPicker> createState() => _ReminderPickerState();
}

class _ReminderPickerState extends State<_ReminderPicker> {
  late int _mode = widget.initialMode;
  late DateTime _date;
  late int _hour;
  late int _minute;
  late FixedExtentScrollController _hourCtrl;
  late FixedExtentScrollController _minuteCtrl;
  String? _error;

  DateTime get _today =>
      DateTime(widget.now.year, widget.now.month, widget.now.day);

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      _hour = initial.hour;
      _minute = initial.minute;
    } else {
      // 没设过提醒：默认下一个整点（例如 00:42 → 01:00）。
      final next = DateTime(
        widget.now.year,
        widget.now.month,
        widget.now.day,
        widget.now.hour,
      ).add(const Duration(hours: 1));
      _hour = next.hour;
      _minute = 0;
    }
    _date = initial != null
        ? DateTime(initial.year, initial.month, initial.day)
        : _nextDate();
    _hourCtrl = FixedExtentScrollController(initialItem: _hour);
    _minuteCtrl = FixedExtentScrollController(initialItem: _minute);
  }

  DateTime _nextDate() {
    final next = DateTime(
      widget.now.year,
      widget.now.month,
      widget.now.day,
      widget.now.hour,
    ).add(const Duration(hours: 1));
    return DateTime(next.year, next.month, next.day);
  }

  @override
  void dispose() {
    _hourCtrl.dispose();
    _minuteCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final today = _today;
    final picked = await showDatePicker(
      context: context,
      initialDate: _date.isBefore(today) ? today : _date,
      firstDate: today,
      lastDate: DateTime(today.year + 10, 12, 31),
      helpText: '提醒日期',
    );
    if (picked == null) return;
    setState(() {
      _date = DateTime(picked.year, picked.month, picked.day);
      _error = null;
    });
  }

  void _submit() {
    final at = DateTime(
      _date.year,
      _date.month,
      _date.day,
      _hourCtrl.selectedItem,
      _minuteCtrl.selectedItem,
    );
    if (!at.isAfter(widget.now)) {
      setState(() => _error = '提醒时间需要晚于现在');
      return;
    }
    Navigator.pop(context, (at: at, mode: _mode));
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// 一列滚轮。[count] 是可选数量（时 24 / 分 60），[controller] 定位初始项。
  /// 选中项放大、用主色、加粗——这是判断「现在选的是哪个」的主要视觉线索。
  Widget _wheel(
    FixedExtentScrollController controller,
    int count,
    bool Function(int) isSelected,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListWheelScrollView.useDelegate(
      controller: controller,
      itemExtent: 52,
      diameterRatio: 1.6,
      perspective: 0.008,
      squeeze: 1.05,
      useMagnifier: true,
      magnification: 1.18,
      physics: const FixedExtentScrollPhysics(),
      onSelectedItemChanged: (_) => setState(() => _error = null),
      childDelegate: ListWheelChildBuilderDelegate(
        builder: (context, index) {
          final selected = isSelected(index);
          return Center(
            child: Text(
              _two(index),
              style: (selected
                      ? theme.textTheme.titleLarge
                      : theme.textTheme.titleMedium)
                  ?.copyWith(
                    color: selected ? scheme.primary : scheme.onSurfaceVariant,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
            ),
          );
        },
        childCount: count,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final today = _today;
    final tomorrow = today.add(const Duration(days: 1));
    final isQuickDate = _isSameDay(_date, today) || _isSameDay(_date, tomorrow);

    // 滚轮上下两条渐隐遮罩，让两端数字淡出，像真实圆柱滚轮滚进滚出。
    final fade = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        scheme.surface,
        scheme.surface.withValues(alpha: 0),
        scheme.surface.withValues(alpha: 0),
        scheme.surface,
      ],
      stops: const [0.0, 0.28, 0.72, 1.0],
    );

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.alarm, size: 20, color: scheme.primary),
                const SizedBox(width: 8),
                Text('设置提醒', style: theme.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 16),
            Text('日期', style: theme.textTheme.labelMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ChoiceChip(
                  label: const Text('今天'),
                  selected: _isSameDay(_date, today),
                  onSelected: (_) => setState(() {
                        _date = today;
                        _error = null;
                      }),
                ),
                ChoiceChip(
                  label: const Text('明天'),
                  selected: _isSameDay(_date, tomorrow),
                  onSelected: (_) => setState(() {
                        _date = tomorrow;
                        _error = null;
                      }),
                ),
                ActionChip(
                  avatar: const Icon(Icons.calendar_month, size: 16),
                  label: Text(
                    isQuickDate ? '选择日期' : '${_date.month}月${_date.day}日',
                  ),
                  onPressed: _pickDate,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text('时间', style: theme.textTheme.labelMedium),
            const SizedBox(height: 4),
            // 时 / 分两列滚轮：中间选中行一条胶囊底衬，上下渐隐淡出。
            Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  height: 48,
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                SizedBox(
                  height: 208,
                  child: Row(
                    children: [
                      Expanded(
                        child: _wheel(
                          _hourCtrl,
                          24,
                          (i) => _hourCtrl.selectedItem == i,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          ':',
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Expanded(
                        child: _wheel(
                          _minuteCtrl,
                          60,
                          (i) => _minuteCtrl.selectedItem == i,
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(gradient: fade),
                    ),
                  ),
                ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 6),
              Text(
                _error!,
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: scheme.error),
              ),
            ],
            const SizedBox(height: 16),
            Text('提醒方式', style: theme.textTheme.labelMedium),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _ModeOption(
                    icon: _mode == ReminderMode.notification
                        ? Icons.notifications_active
                        : Icons.notifications_none,
                    label: '通知栏',
                    selected: _mode == ReminderMode.notification,
                    onTap: () =>
                        setState(() => _mode = ReminderMode.notification),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _ModeOption(
                    icon: Icons.alarm,
                    label: '闹钟',
                    selected: _mode == ReminderMode.alarm,
                    onTap: () => setState(() => _mode = ReminderMode.alarm),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _mode == ReminderMode.alarm
                  ? '闹钟：锁屏也会弹出并响铃（需系统允许本应用「全屏通知」）'
                  : '通知栏：状态栏弹出通知提醒，不会打断锁屏',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _submit,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 提醒方式选项：两个等宽块各自占位，互不重叠。
class _ModeOption extends StatelessWidget {
  const _ModeOption({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;

    return Material(
      color: selected ? scheme.primaryContainer : scheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected ? scheme.primary : Colors.transparent,
          width: 1.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 46,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: fg,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
