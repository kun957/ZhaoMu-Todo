import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/day.dart';
import '../date_strip.dart';
import '../task_providers.dart';
import 'week_workload_chart.dart';
import 'workload_heatmap.dart';

/// 首页顶部：工作量曲线 + 日期条，往下拉（或点那条小横杠）展开工作量热力图。
///
/// 仿的是「日历 App 顶部下拉看整月」的手感，但拉下来的不是月历网格，
/// 而是一张 GitHub 贡献图那样的热力图——一眼扫完半年的忙闲节奏。
class WorkloadHeader extends ConsumerStatefulWidget {
  const WorkloadHeader({super.key});

  @override
  ConsumerState<WorkloadHeader> createState() => _WorkloadHeaderState();
}

class _WorkloadHeaderState extends ConsumerState<WorkloadHeader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pull = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    reverseDuration: const Duration(milliseconds: 200),
  );

  bool _dragging = false;

  @override
  void dispose() {
    _pull.dispose();
    super.dispose();
  }

  /// 横屏 / 小窗口：热力图用更小的格子，能展开又不至于把待办列表挤没。
  bool get _compact => MediaQuery.sizeOf(context).height < 620;

  void _open() => _pull.animateTo(1, curve: Curves.easeOutCubic);

  void _close() => _pull.animateBack(0, curve: Curves.easeOutCubic);

  void _toggle() => _pull.value >= 0.5 ? _close() : _open();

  void _onDragStart(DragStartDetails details) {
    _dragging = true;
  }

  void _onDragUpdate(DragUpdateDetails details, double panelHeight) {
    if (!_dragging || panelHeight <= 0) return;
    final delta = (details.primaryDelta ?? 0) / panelHeight;
    _pull.value = (_pull.value + delta).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails details) {
    _dragging = false;
    // 快速一甩就按方向收/展，慢慢拖了半程以上才算数
    final velocity = details.primaryVelocity ?? 0;
    if (velocity > 240) {
      _open();
    } else if (velocity < -240) {
      _close();
    } else {
      _pull.value >= 0.4 ? _open() : _close();
    }
  }

  void _onDragCancel() {
    _dragging = false;
    _pull.value >= 0.4 ? _open() : _close();
  }

  /// 点热力图里的某天：切到那天，顺手把面板收起来看任务。
  void _selectDay(DateTime day) {
    ref.read(selectedDateProvider.notifier).state = startOfDay(day);
    _close();
  }

  @override
  Widget build(BuildContext context) {
    final compact = _compact;
    final panelHeight = WorkloadHeatmapPanel.heightFor(compact: compact);

    return GestureDetector(
      onVerticalDragStart: _onDragStart,
      onVerticalDragUpdate: (details) => _onDragUpdate(details, panelHeight),
      onVerticalDragEnd: _onDragEnd,
      onVerticalDragCancel: _onDragCancel,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const WeekWorkloadChart(),
          const DateStrip(),
          AnimatedBuilder(
            animation: _pull,
            builder: (context, child) {
              final progress = _pull.value;
              if (progress == 0) {
                // 收起时不建面板，省掉一把无谓的格子重建
                return const SizedBox(width: double.infinity);
              }
              return ClipRect(
                child: SizedBox(
                  width: double.infinity,
                  height: panelHeight * progress,
                  child: OverflowBox(
                    alignment: Alignment.topCenter,
                    minHeight: panelHeight,
                    maxHeight: panelHeight,
                    child: child,
                  ),
                ),
              );
            },
            child: WorkloadHeatmapPanel(
              compact: compact,
              onSelectDay: _selectDay,
            ),
          ),
          // 小横杠始终挂在面板底部：展开时被热力图一起推下来，
          // 收起时又正好回到日期条下面，位置始终跟着热力图走。
          // 它的提示文案和深浅跟着进度变，所以也听动画。
          AnimatedBuilder(
            animation: _pull,
            builder: (context, child) => _PullHandle(
              open: _pull.value >= 0.5,
              onTap: _toggle,
            ),
          ),
        ],
      ),
    );
  }
}

/// 热力图底部那条小横杠：既是「还能往下拉 / 收回去」的暗示，也能直接点开。
class _PullHandle extends StatelessWidget {
  const _PullHandle({required this.open, required this.onTap});

  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Tooltip(
        message: open ? '收起工作量热力图' : '展开工作量热力图',
        waitDuration: const Duration(milliseconds: 500),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 60,
            height: 14,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 30,
                height: 3,
                decoration: BoxDecoration(
                  color: scheme.onSurfaceVariant
                      .withValues(alpha: open ? 0.45 : 0.26),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
