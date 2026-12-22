import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/notification_service.dart';
import '../../core/theme.dart';
import '../../data/focus_repository.dart';
import '../tasks/task_providers.dart';
import 'dnd_alarm_switch.dart';
import 'focus_duration_dialog.dart';
import 'focus_providers.dart';
import 'focus_task_picker.dart';
import 'pomodoro_controller.dart';
import 'pomodoro_engine.dart';

/// 专注页：关联事件 + 圆环 + 按钮 + 今日统计。
///
/// 时长不在页面上常驻：轻触圆环中间的时间才弹出设置对话框。
/// 常用操作是「开始 / 暂停」，改时长是低频操作，不该和它抢版面。
class FocusPage extends ConsumerStatefulWidget {
  const FocusPage({super.key});

  @override
  ConsumerState<FocusPage> createState() => _FocusPageState();
}

class _FocusPageState extends ConsumerState<FocusPage> {
  StreamSubscription<String>? _noticeSub;

  @override
  void initState() {
    super.initState();
    final controller = ref.read(pomodoroProvider.notifier);
    _noticeSub = controller.notices.listen(_showNotice);

    // 杀后台期间上一轮已经走完时，提示会在页面订阅前产生，这里补弹。
    final pending = controller.takePendingRestoreNotice();
    if (pending != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showNotice(pending));
    }
    // 恢复持久化的「本轮关联事件」，让界面重新显示任务标题。
    final taskId = controller.restoredLinkedTaskId;
    if (taskId != null) {
      ref.read(taskByIdProvider(taskId).future).then((task) {
        if (mounted) controller.applyRestoredLinkedTask(task);
      });
    }
  }

  void _showNotice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  void dispose() {
    _noticeSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(pomodoroProvider);
    final stats =
        ref.watch(todayFocusStatsProvider).valueOrNull ?? FocusStats.empty;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final height = constraints.maxHeight;
                // 圆环随可用高度缩，小屏/横屏也能把按钮露出来
                final dial = width < 360
                    ? 180.0
                    : math
                        .min(width * 0.68, math.min(height * 0.45, 320.0))
                        .clamp(180.0, 320.0);

                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: math.max(0, height - 36),
                    ),
                    // 三段用 spaceBetween 摊开：头部贴顶、统计贴底，
                    // 剩余空间都给中间的圆环和按钮，不再堆在页面底部。
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _Header(state: state),
                            const SizedBox(height: 10),
                            _EventPicker(state: state),
                          ],
                        ),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _Dial(
                              state: state,
                              size: dial,
                              onTapClock: state.isInProgress
                                  ? null
                                  : () =>
                                      showFocusDurationDialog(context, ref),
                            ),
                            const SizedBox(height: 26),
                            _Controls(state: state),
                            // 开关贴着开始按钮放，开始专注前顺手就能切。
                            if (!kIsWeb && Platform.isAndroid) ...[
                              const SizedBox(height: 14),
                              const SizedBox(
                                width: double.infinity,
                                child: DndAlarmSwitch(),
                              ),
                            ],
                          ],
                        ),
                        _StatsCard(stats: stats),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.state});

  final PomodoroViewState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('专注', style: theme.textTheme.headlineMedium),
        const SizedBox(height: 2),
        Text(
          '番茄工作法 · 专注 ${state.preset.focusMinutes} 分钟'
          ' / 休息 ${state.preset.breakMinutes} 分钟',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// 「轻触选择专注事件」：没关联时是一句提示，关联后显示任务标题。
class _EventPicker extends ConsumerWidget {
  const _EventPicker({required this.state});

  final PomodoroViewState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final task = state.linkedTask;

    return Material(
      color: scheme.surface,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showFocusTaskPicker(context, ref),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: task == null
                      ? scheme.surfaceContainerHighest.withValues(alpha: 0.8)
                      : scheme.primaryContainer.withValues(alpha: 0.7),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  task == null ? Icons.link_outlined : Icons.link_rounded,
                  size: 18,
                  color:
                      task == null ? scheme.onSurfaceVariant : scheme.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: task == null
                    ? Text(
                        '轻触选择专注事件',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            task.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            '本轮专注已关联这件事',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.primary,
                            ),
                          ),
                        ],
                      ),
              ),
              if (task != null)
                IconButton(
                  tooltip: '取消关联',
                  visualDensity: VisualDensity.compact,
                  onPressed: () =>
                      ref.read(pomodoroProvider.notifier).linkTask(null),
                  icon: Icon(
                    Icons.close,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child:
                      Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Dial extends StatelessWidget {
  const _Dial({
    required this.state,
    required this.size,
    required this.onTapClock,
  });

  final PomodoroViewState state;
  final double size;

  /// 轻触中间时间时回调；null 表示当前不允许改时长。
  final VoidCallback? onTapClock;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = state.isFocus ? kBrandGreen : const Color(0xFF3E7BB8);
    final label = switch (state.status) {
      PomodoroStatus.idle => state.isFocus ? '准备开始' : '准备休息',
      PomodoroStatus.running => state.isFocus ? '专注中' : '休息中',
      PomodoroStatus.paused => '已暂停',
      PomodoroStatus.finished => '已完成',
    };
    final clockSize = (size * 0.26).clamp(30.0, 46.0);

    return Center(
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _RingPainter(
                  progress: state.progress,
                  color: color,
                  trackColor: scheme.surfaceContainerHighest,
                  tickColor: scheme.outlineVariant.withValues(alpha: 0.55),
                  running: state.isRunning,
                  paused: state.isPaused,
                ),
              ),
            ),
            // 圆的直径就是硬约束：里面的内容必须自己缩，不能反过来把圆撑破。
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: size * 0.14,
                vertical: size * 0.12,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 轻触时间 = 改时长。这是唯一的入口，用 Material 的水波纹
                  // 给它一个可点的暗示，但视觉上仍是一段干净的大字。
                  //
                  // 注意不要给这里套 CircleBorder + clip：那会把按自然宽度排好
                  // 的计时数字重新裁掉两边的字形（实测会显示成「5:0(」）。
                  // 水波纹用圆角矩形即可，视觉差别可以忽略。
                  Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(18),
                    child: InkWell(
                      onTap: onTapClock,
                      borderRadius: BorderRadius.circular(18),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // 数字要单行放下：FittedBox 只包这一个 Text，
                            // 放不下就整体等比缩小，绝不换行、不裁切。
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                _formatClock(state.remaining),
                                maxLines: 1,
                                softWrap: false,
                                style: theme.textTheme.displaySmall?.copyWith(
                                  fontSize: clockSize,
                                  fontWeight: FontWeight.w300,
                                  letterSpacing: 0.5,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ],
                                ),
                              ),
                            ),
                            SizedBox(height: size * 0.015),
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 220),
                              child: Text(
                                label,
                                key: ValueKey(label),
                                maxLines: 1,
                                softWrap: false,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: state.isRunning
                                      ? color
                                      : scheme.onSurfaceVariant,
                                  letterSpacing: 1.2,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (onTapClock != null) ...[
                    SizedBox(height: size * 0.03),
                    _ClockHint(color: scheme.onSurfaceVariant),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「轻触修改时长」的提示：小、浅，不抢时间读数的注意力。
class _ClockHint extends StatelessWidget {
  const _ClockHint({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.touch_app_outlined, size: 12, color: color),
        const SizedBox(width: 4),
        Text(
          '轻触修改时长',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: color,
                fontSize: 10,
              ),
        ),
      ],
    );
  }
}

class _Controls extends ConsumerWidget {
  const _Controls({required this.state});

  final PomodoroViewState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(pomodoroProvider.notifier);
    final scheme = Theme.of(context).colorScheme;

    if (state.isRunning) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          OutlinedButton.icon(
            onPressed: controller.pause,
            icon: const Icon(Icons.pause_rounded),
            label: const Text('暂停'),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            ),
          ),
          const SizedBox(width: 12),
          TextButton(
            onPressed: controller.reset,
            style: TextButton.styleFrom(
              foregroundColor: scheme.onSurfaceVariant,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            ),
            child: const Text('放弃'),
          ),
        ],
      );
    }

    final label = state.isPaused
        ? '继续'
        : state.isFinished
            ? '再来一轮'
            : (state.isFocus ? '开始专注' : '开始休息');

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FilledButton.icon(
          onPressed: () {
            controller.start();
            // 不挡着开始计时：首次开始时若没开全屏通知，再补一次权限引导。
            unawaited(_ensureFullScreenIntent(context));
          },
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(label),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
          ),
        ),
        const SizedBox(height: 2),
        TextButton(
          onPressed: controller.skip,
          style: TextButton.styleFrom(
            foregroundColor: scheme.onSurfaceVariant,
          ),
          child: Text(
            state.isPaused ? '放弃这一轮' : (state.isFocus ? '跳过，直接休息' : '跳过，开始专注'),
          ),
        ),
      ],
    );
  }
}

/// 首次开始番茄专注时，若 Android 14+ 还没放行「全屏通知」，弹一次引导。
///
/// 番茄专注和待办「闹钟」共用系统闹钟通道，不开这个权限时息屏只会响铃、
/// 不会全屏弹出并亮屏显示「关闭闹钟」。只提示一次，点了「暂不」也不反复打扰。
Future<void> _ensureFullScreenIntent(BuildContext context) async {
  if (await NotificationService.instance.canUseFullScreenIntent()) return;
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(_fullScreenPromptedKey) ?? false) return;
  await prefs.setBool(_fullScreenPromptedKey, true);
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('开启「全屏通知」'),
      content: const Text(
        '番茄专注到点要用系统闹钟提醒，需要系统的「全屏通知」权限，'
        '息屏、切到别的 App 时也能全屏弹出并显示「关闭闹钟」。\n\n'
        '没开时到点只会响铃并在通知栏提示。\n'
        '如果手机里关掉了本应用的「锁屏显示」「自启动」或「后台弹出界面」'
        '（vivo 在 设置 → 应用与权限 → 权限管理 → 权限），也请一并打开。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('暂不'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.pop(dialogContext);
            unawaited(
              NotificationService.instance.openFullScreenIntentSettings(),
            );
          },
          child: const Text('去开启'),
        ),
      ],
    ),
  );
}

const String _fullScreenPromptedKey = 'focus_alarm_fullscreen_prompted';

class _StatsCard extends StatelessWidget {
  const _StatsCard({required this.stats});

  final FocusStats stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(
          children: [
            Expanded(
              child: _Metric(
                label: '今日番茄',
                value: '${stats.sessions}',
                unit: '个',
              ),
            ),
            Container(
              width: 1,
              height: 36,
              color: theme.colorScheme.outlineVariant,
            ),
            Expanded(
              child: _Metric(
                label: '专注时长',
                value: '${stats.focused.inMinutes}',
                unit: '分钟',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value, required this.unit});

  final String label;
  final String value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        RichText(
          text: TextSpan(
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
            children: [
              TextSpan(text: value),
              TextSpan(
                text: ' $unit',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// 圆环 + 一圈刻度点。
///
/// 刻度是固定的 60 格，和轮次长短无关 —— 它只负责「这是块表盘」的视觉锚点，
/// 真正的进度由彩色弧线表达，这样 5 分钟和 120 分钟看起来是同一台计时器。
class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.progress,
    required this.color,
    required this.trackColor,
    required this.tickColor,
    required this.running,
    required this.paused,
  });

  final double progress;
  final Color color;
  final Color trackColor;
  final Color tickColor;
  final bool running;
  final bool paused;

  static const int _ticks = 60;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final ringWidth = (size.width * 0.04).clamp(8.0, 11.0);
    final radius = size.width / 2 - ringWidth;

    final track = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = ringWidth;
    canvas.drawCircle(center, radius, track);

    // 刻度点压在轨道上，像表盘一样标出「一圈里有几格」
    final tickPaint = Paint()
      ..color = tickColor
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    final inner = radius - ringWidth / 2 - 5;
    final outer = radius - ringWidth / 2 - 1.5;
    for (var i = 0; i < _ticks; i++) {
      final angle = -math.pi / 2 + 2 * math.pi * i / _ticks;
      final dir = Offset(math.cos(angle), math.sin(angle));
      canvas.drawLine(center + dir * inner, center + dir * outer, tickPaint);
    }

    if (progress <= 0) return;
    final arc = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = ringWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress.clamp(0.0, 1.0),
      false,
      arc,
    );

    // 走着的进度末端加一个亮点，静止时不画，避免像装饰
    if (!running) return;
    final head = -math.pi / 2 + 2 * math.pi * progress.clamp(0.0, 1.0);
    final headOffset = center + Offset(math.cos(head), math.sin(head)) * radius;
    canvas.drawCircle(
      headOffset,
      ringWidth * 0.42,
      Paint()..color = Colors.white.withValues(alpha: paused ? 0.6 : 0.9),
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.tickColor != tickColor ||
      oldDelegate.running != running ||
      oldDelegate.paused != paused;
}

/// 倒计时读数。
///
/// 分钟数**不能**对 60 取余：专注时长最高 120 分钟，取余会把 90 分钟显示成 30:00。
String _formatClock(Duration d) {
  final minutes = d.inMinutes.toString().padLeft(2, '0');
  final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}
