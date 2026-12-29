import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/catch_up.dart';
import '../../../core/day.dart';
import '../../../core/theme.dart';
import '../../../data/database.dart';
import '../task_providers.dart';

/// 新的一天浮在首页列表顶端的提醒：昨天的活还没做完，要不要挪到今天。
///
/// 跟参考的第三方待办 App 对齐，一张卡片给三个出口：
/// 「全部移到今天」直接动手、「查看详情」逐条勾选、「今日不再提醒」当天闭嘴。
///
/// 只在**选中的是今天**、并且今天还没提醒过时出现；第一帧画完就把
/// 「今天已提醒」写进偏好，所以切去日历再回来不会又弹一遍。
///
/// 但「画完」得是**用户真看得见**的那一帧：首页在 IndexedStack 里一直会被
/// build，停在别的 tab、或被别的页面盖住时也照样重建。那种时候不记账，
/// 否则当天这次提醒就被悄悄消耗掉了（第二天早上冷启动什么都不弹）。
///
/// 设置里切成「自动移到今天」后卡片不再出现：[_autoMoveToday] 在当天
/// 第一帧直接把遗留挪走，只留一条轻提示。
class CatchUpPrompt extends ConsumerStatefulWidget {
  const CatchUpPrompt({super.key});

  @override
  ConsumerState<CatchUpPrompt> createState() => _CatchUpPromptState();
}

class _CatchUpPromptState extends ConsumerState<CatchUpPrompt> {
  /// 本次会话已经决定展示的是哪一天。跨过零点后日期对不上，就会重新评估。
  DateTime? _shownFor;

  /// 用户已经点过某个按钮的是哪一天。
  ///
  /// 记日期而不是 bool：应用常驻过夜时，第二天要重新问一次，
  /// 不能因为昨天点过「今日不再提醒」就一直闭嘴。
  DateTime? _handledFor;

  /// 自动模式下已经安排过移动的是哪一天。防止同一天的多帧重复触发。
  DateTime? _autoMovedFor;

  bool _handledOn(DateTime day) =>
      _handledFor != null && isSameDay(_handledFor!, day);

  /// 日志里用的 `yyyy-MM-dd`，方便对着偏好文件排查「今天到底有没有提醒过」。
  static String _dayLabel(DateTime day) =>
      '${day.year}-${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final today = ref.watch(todayProvider);
    final selected = ref.watch(selectedDateProvider);
    final settings = ref.watch(catchUpSettingsProvider);
    final overdueAsync = ref.watch(overdueTasksProvider);
    final overdue = overdueAsync.valueOrNull ?? const <Task>[];

    // 自动模式：不画卡片，当天第一次拿到遗留名单就直接挪。
    //
    // 这里**不看**「卡片可不可见」「选中的是哪一天」——挪数据是数据层的事，
    // 用户半夜停在别的 tab、甚至 App 挂在后台时也该照挪，不能像提醒卡片
    // 那样等「用户真看得见」。只等流吐出第一帧：第一帧还没数据时记账，
    // 等于把当天唯一一次额度浪费在空名单上。
    //
    // 额度看自动模式自己的账本（autoMovedOn），不占提醒卡片的：当天先弹过
    // 卡片再切到自动，自动这次照样要做，否则用户会觉得「切了自动却没反应」。
    if (settings.enabled &&
        settings.mode == CatchUpMode.auto &&
        !settings.autoMovedOnDay(today) &&
        overdueAsync.hasValue &&
        (_autoMovedFor == null || !isSameDay(_autoMovedFor!, today))) {
      _autoMovedFor = today;
      final tasks = List<Task>.of(overdue);
      debugPrint(
        '[catchup] 自动模式：${_dayLabel(today)} 处理遗留 ${tasks.length} 条',
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_autoMoveToday(tasks, today));
      });
    }

    // 卡片只属于「每天问我」模式；自动模式下整段跳过。
    final canOffer = settings.mode == CatchUpMode.prompt &&
        observableFor(context) &&
        !_handledOn(today) &&
        isSameDay(selected, today) &&
        shouldOfferCatchUp(
          enabled: settings.enabled,
          promptedOn: settings.promptedOn,
          today: today,
          overdueCount: overdue.length,
        );

    if (canOffer && (_shownFor == null || !isSameDay(_shownFor!, today))) {
      _shownFor = today;
      // 显示即算提醒过：一天只弹一次。放到帧后写，避免 build 里改 provider。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        debugPrint(
          '[catchup] 记下 ${_dayLabel(today)} 已提醒（遗留 ${overdue.length} 条）',
        );
        ref.read(catchUpSettingsProvider.notifier).markPrompted(today);
      });
    }

    final visible = !_handledOn(today) &&
        settings.enabled &&
        settings.mode == CatchUpMode.prompt &&
        isSameDay(selected, today) &&
        _shownFor != null &&
        isSameDay(_shownFor!, today) &&
        overdue.isNotEmpty;
    if (!visible) return const SizedBox.shrink();

    // 流里按日期升序，第一条就是拖得最久的那条。
    final earliest = overdue.first.dueAt ?? today;
    return _PromptCard(
      key: ValueKey('catch_up_${today.year}_${today.month}_${today.day}'),
      headline: catchUpHeadline(
        count: overdue.length,
        earliest: earliest,
        today: today,
      ),
      note: catchUpNote(earliest: earliest, today: today),
      onMoveAll: () => _moveAll(overdue),
      onOpenPicker: () => _openPicker(overdue),
      onSnooze: () => setState(() => _handledFor = today),
    );
  }

  /// 卡片是不是真的画在用户眼前。两个来源都会订阅：
  /// 切回首页（IndexedStack 换 index）或关掉盖在上面的页面时，
  /// 这里会跟着重建，提醒就不会被「看不见的那几帧」白白用掉。
  bool observableFor(BuildContext context) => catchUpIsObservable(
        tabVisible: Visibility.of(context),
        routeCurrent: ModalRoute.of(context)?.isCurrent ?? true,
      );

  /// 自动模式：把遗留待办一次性挪到今天，并记到自动模式自己的账本上。
  ///
  /// 先记账再挪：就算挪动中途出错，同一天也不再反复触发——重复弹错
  /// 比「今天没挪成」更烦人，出错只打日志。
  Future<void> _autoMoveToday(List<Task> tasks, DateTime day) async {
    await ref.read(catchUpSettingsProvider.notifier).markAutoMoved(day);
    if (tasks.isEmpty) return;
    try {
      final moved = await ref
          .read(taskRepositoryProvider)
          .moveToDay(tasks.map((t) => t.id), day);
      if (!mounted) return;
      if (moved > 0) _toast('已把 $moved 条遗留待办移到今天');
    } catch (error) {
      debugPrint('[catchup] 自动移到今天失败：$error');
    }
  }

  /// 一键把全部遗留待办挪到今天。
  Future<void> _moveAll(List<Task> tasks) async {
    // 先收卡片再等数据库：列表会跟着刷新，卡片别在中间闪一下。
    setState(() => _handledFor = ref.read(todayProvider));
    final moved = await ref.read(taskRepositoryProvider).moveToDay(
          tasks.map((t) => t.id),
          ref.read(todayProvider),
        );
    if (!mounted) return;
    _toast(moved > 0 ? '已把 $moved 条待办移到今天' : '这些待办已经不在了');
  }

  /// 逐条勾选要挪哪些。
  Future<void> _openPicker(List<Task> tasks) async {
    final ids = await showDialog<List<String>>(
      context: context,
      builder: (_) => CatchUpPickerDialog(
        tasks: tasks,
        today: ref.read(todayProvider),
      ),
    );
    // 取消（null）就保持原样，让用户还能在卡片上做别的选择。
    if (!mounted || ids == null || ids.isEmpty) return;

    setState(() => _handledFor = ref.read(todayProvider));
    final moved = await ref
        .read(taskRepositoryProvider)
        .moveToDay(ids, ref.read(todayProvider));
    if (!mounted) return;
    _toast('已把 $moved 条待办移到今天');
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

/// 卡片本体：一句提醒 + 三个出口。
///
/// 三个按钮**始终排成一行**：先按文字的自然宽度排，整行放不下时交给
/// [FittedBox] 等比缩小。窄屏或系统字号调大都不会折行，也不会挤出卡片。
class _PromptCard extends StatelessWidget {
  const _PromptCard({
    super.key,
    required this.headline,
    required this.note,
    required this.onMoveAll,
    required this.onOpenPicker,
    required this.onSnooze,
  });

  final String headline;
  final String note;
  final VoidCallback onMoveAll;
  final VoidCallback onOpenPicker;
  final VoidCallback onSnooze;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    // 13sp + 12 的左右内边距，360dp 的窄屏也能把三个按钮排在一行。
    const buttonPadding = EdgeInsets.symmetric(horizontal: 12, vertical: 9);
    final buttonText = theme.textTheme.labelLarge?.copyWith(
      fontSize: 13,
      fontWeight: FontWeight.w600,
    );

    // 入场：从上方 8px 处淡入，轻一点，别像弹窗那样抢视线。
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, (1 - value) * -8),
          child: child,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
        child: Material(
          // 用「已完成」那种浅一档的容器色 + 细描边，和白色任务卡区分开，
          // 又跟全站「靠色差分层、不堆投影」的规则一致。
          color: scheme.surfaceContainerHighest,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kRadius + 4),
            side: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.55),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.wb_twilight,
                        size: 19,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(headline, style: theme.textTheme.titleMedium),
                          const SizedBox(height: 2),
                          Text(note, style: theme.textTheme.bodySmall),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // 主操作、次操作、「今天别再问」三颗按钮共享一行：
                // 自然宽度排好后再整体缩放，所以任何屏宽、任何系统字号都是
                // 一行，不会出现「今日不再提醒」被挤到第二行的情况。
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FilledButton(
                        onPressed: onMoveAll,
                        style: FilledButton.styleFrom(
                          padding: buttonPadding,
                          textStyle: buttonText,
                          shape: buttonShape,
                        ),
                        child: _label('全部移到今天'),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: onOpenPicker,
                        style: OutlinedButton.styleFrom(
                          padding: buttonPadding,
                          textStyle: buttonText,
                          shape: buttonShape,
                        ),
                        child: _label('查看详情'),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: onSnooze,
                        style: OutlinedButton.styleFrom(
                          padding: buttonPadding,
                          textStyle: buttonText,
                          shape: buttonShape,
                        ),
                        child: _label('今日不再提醒'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 按钮文字：锁死单行，交给外层 [FittedBox] 决定字号。
  Widget _label(String text) => Text(
        text,
        maxLines: 1,
        softWrap: false,
      );
}

/// 「查看详情」弹出的勾选面板：默认全选，可以只挪几条。
///
/// 返回值是要移到今天的那批任务 id（按列表顺序）；取消返回 null。
class CatchUpPickerDialog extends StatefulWidget {
  const CatchUpPickerDialog({
    super.key,
    required this.tasks,
    required this.today,
  });

  final List<Task> tasks;
  final DateTime today;

  @override
  State<CatchUpPickerDialog> createState() => _CatchUpPickerDialogState();
}

class _CatchUpPickerDialogState extends State<CatchUpPickerDialog> {
  late final Set<String> _selected = {
    for (final task in widget.tasks) task.id,
  };

  void _setAll(bool selected) {
    setState(() {
      _selected.clear();
      if (selected) {
        _selected.addAll(widget.tasks.map((t) => t.id));
      }
    });
  }

  List<String> get _orderedSelection => [
        for (final task in widget.tasks)
          if (_selected.contains(task.id)) task.id,
      ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenHeight = MediaQuery.sizeOf(context).height;
    final allSelected = _selected.length == widget.tasks.length;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 520,
          maxHeight: screenHeight * 0.78,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 8, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '选择要移到今天的待办',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                    tooltip: '关闭',
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: widget.tasks.length,
                itemBuilder: (context, index) {
                  final task = widget.tasks[index];
                  final due = task.dueAt;
                  return CheckboxListTile(
                    value: _selected.contains(task.id),
                    onChanged: (value) => setState(() {
                      if (value ?? false) {
                        _selected.add(task.id);
                      } else {
                        _selected.remove(task.id);
                      }
                    }),
                    controlAffinity: ListTileControlAffinity.trailing,
                    title: Text(
                      task.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle:
                        due == null ? null : Text(dueLabel(due, widget.today)),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed:
                            _selected.isEmpty ? null : () => _setAll(false),
                        child: const Text('全不选'),
                      ),
                      TextButton(
                        onPressed: allSelected ? null : () => _setAll(true),
                        child: const Text('全选'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  FilledButton(
                    onPressed: _selected.isEmpty
                        ? null
                        : () => Navigator.of(context).pop(_orderedSelection),
                    child: Text(
                      _selected.isEmpty ? '移到今天' : '移到今天（${_selected.length}）',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
