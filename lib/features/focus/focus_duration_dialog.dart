import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'focus_providers.dart';
import 'focus_settings_controller.dart';
import 'pomodoro_engine.dart';

/// 时长设置对话框：轻触圆环上的时间就弹它。
///
/// 交互照参考软件来 —— 只有中间一个是可点的入口，
/// 平时把版面全留给计时本身，不常驻一整块滑块。
Future<void> showFocusDurationDialog(
    BuildContext context, WidgetRef ref) async {
  final state = ref.read(pomodoroProvider);

  // 计时进行中不给改：改了要么跳表、要么白跑
  if (state.isInProgress) {
    final action = state.isRunning ? '暂停或放弃' : '继续跑完';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('计时期间不能修改时长，先$action这一轮'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    return;
  }

  await showDialog<void>(
    context: context,
    builder: (_) => _FocusDurationDialog(initial: state.preset.focusMinutes),
  );
}

class _FocusDurationDialog extends ConsumerStatefulWidget {
  const _FocusDurationDialog({required this.initial});

  final int initial;

  @override
  ConsumerState<_FocusDurationDialog> createState() =>
      _FocusDurationDialogState();
}

class _FocusDurationDialogState extends ConsumerState<_FocusDurationDialog> {
  late int _minutes = widget.initial;

  /// 拖完松手才写盘，拖动途中只动本地状态，避免每帧都碰 SharedPreferences。
  void _onChanged(double value) => setState(() => _minutes = value.round());

  Future<void> _restoreDefault() async {
    setState(() => _minutes = PomodoroPreset.fallback.focusMinutes);
  }

  Future<void> _confirm() async {
    final navigator = Navigator.of(context);
    final controller = ref.read(focusPresetProvider.notifier);
    controller.preview(_minutes);
    await controller.persist();
    if (!mounted) return;
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final preset = PomodoroPreset().copyWithFocusMinutes(_minutes);
    final isDefault = _minutes == PomodoroPreset.fallback.focusMinutes;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.timer_outlined, size: 22, color: scheme.primary),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '番茄专注时长：$_minutes 分钟',
                      style: theme.textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 6,
                  activeTrackColor: scheme.primary,
                  inactiveTrackColor:
                      scheme.surfaceContainerHighest.withValues(alpha: 0.9),
                  thumbColor: scheme.primary,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 10,
                    elevation: 2,
                  ),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 20),
                  overlayColor: scheme.primary.withValues(alpha: 0.14),
                  showValueIndicator: ShowValueIndicator.never,
                ),
                child: Slider(
                  value: _minutes.toDouble(),
                  min: kMinFocusMinutes.toDouble(),
                  max: kMaxFocusMinutes.toDouble(),
                  divisions: kMaxFocusMinutes - kMinFocusMinutes,
                  semanticFormatterCallback: (v) => '专注 ${v.round()} 分钟',
                  onChanged: _onChanged,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    Text(
                      '$kMinFocusMinutes 分钟',
                      style: theme.textTheme.labelSmall,
                    ),
                    const Spacer(),
                    Text(
                      '$kMaxFocusMinutes 分钟',
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.lightbulb_outline,
                      size: 16,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '科学建议：专注时长 $_minutes 分钟，'
                        '休息时长 ${preset.breakMinutes} 分钟',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: isDefault ? null : _restoreDefault,
                    style: TextButton.styleFrom(
                      foregroundColor: scheme.onSurfaceVariant,
                    ),
                    child: const Text('恢复默认'),
                  ),
                  FilledButton(
                    onPressed: _confirm,
                    child: const Text('确定修改'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
