import 'package:material_ui/material_ui.dart';

import '../../core/notification_service.dart';

/// 番茄专注页上的「勿扰时响铃」开关（仅 Android 有意义）。
///
/// 卡片样式和专注页的「专注事件」卡对齐：圆形图标底衬 + 双行文字 + 右侧开关。
/// 只管番茄专注的到点闹钟，不影响待办提醒。单独拆出是为了方便单独预览和
/// 测试两种状态（开 / 关）的排版。
class DndAlarmSwitch extends StatefulWidget {
  const DndAlarmSwitch({super.key});

  @override
  State<DndAlarmSwitch> createState() => _DndAlarmSwitchState();
}

class _DndAlarmSwitchState extends State<DndAlarmSwitch> {
  bool _enabled = true;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final value = await NotificationService.instance.getFocusRingInDnd();
    if (!mounted) return;
    setState(() {
      _enabled = value;
      _loading = false;
    });
  }

  Future<void> _toggle(bool value) async {
    setState(() => _enabled = value);
    await NotificationService.instance.setFocusRingInDnd(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surface,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: _enabled
                    ? scheme.primaryContainer.withValues(alpha: 0.7)
                    : scheme.surfaceContainerHighest.withValues(alpha: 0.8),
                shape: BoxShape.circle,
              ),
              child: Icon(
                _enabled ? Icons.alarm : Icons.do_not_disturb_on_outlined,
                size: 18,
                color: _enabled ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '勿扰时响铃',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    _enabled
                        ? '专注到点按系统闹钟规则响铃'
                        : '仅勿扰时静默，平时照常响铃',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            Transform.scale(
              scale: 0.9,
              child: Switch(
                value: _enabled,
                onChanged: _loading ? null : _toggle,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
