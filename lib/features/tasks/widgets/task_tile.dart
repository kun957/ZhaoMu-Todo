import 'package:material_ui/material_ui.dart';

import '../../../core/note_text.dart';
import '../../../core/task_tag.dart';
import '../../../core/theme.dart';
import '../../../data/database.dart';
import 'task_editor_sheet.dart';

/// 单条任务。点击勾选框完成，点击整行编辑，长按拖拽排序。
///
/// 标题下方显示**备注**的单行预览；没有备注时不占第二行。
/// 日期不再重复显示：首页整页就是那一天，全部待办页按日期分组时分组标题
/// 已经写清楚了。只有列表脱离日期分组时（全部待办按紧急程度排），
/// 才通过 [metaText] 把截止日期补回卡片上。
///
/// 传了 [onDelete] 时支持**左滑删除**：向左滑出红色删除区，点一下即删除。
class TaskTile extends StatelessWidget {
  const TaskTile({
    super.key,
    required this.task,
    required this.onToggle,
    required this.onTap,
    this.onDelete,
    this.showDragHandle = false,
    this.dragIndex,
    this.metaText,
    this.showTag = true,
  });

  final Task task;
  final VoidCallback onToggle;
  final VoidCallback onTap;

  /// 删除回调。为 null 时不启用左滑（例如只读场景）。
  final VoidCallback? onDelete;
  final bool showDragHandle;
  final int? dragIndex;

  /// 第二行末尾的补充信息（目前只有全部待办按紧急程度/标签分组排列时用，
  /// 显示这条任务的截止日期）。为 null 时不占位置。
  final String? metaText;

  /// 是否在卡片上显示标签胶囊。按标签分组时组头已经写了标签，卡片不用再重复。
  final bool showTag;

  /// 备注里的换行和连续空白，列表预览时统一折成一个空格。
  static final RegExp _whitespace = RegExp(r'\s+');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final done = task.done;
    // 备注预览：把换行和连续空白折成空格，列表里只占一行。
    final remark = task.notes.replaceAll(_whitespace, ' ').trim();
    // 有 Markdown 笔记时：备注优先占第二行；备注是空的就拿笔记开头顶着，
    // 否则写过几百字笔记的任务在列表上和空任务长得一模一样。
    final hasNoteDoc = (task.noteMarkdown ?? '').trim().isNotEmpty;
    final note = remark.isNotEmpty
        ? remark
        : (hasNoteDoc ? plainNotePreview(task.noteMarkdown!) : '');
    // 标题下面是否还有第二行（备注、标签、重复标记或截止日期）。只有一行时
    // 标题要单独上下居中，两行时按整块内容居中。
    final tag = showTag ? normalizeTag(task.tag) : null;
    final hasDetail = tag != null ||
        note.isNotEmpty ||
        task.recurrence.isNotEmpty ||
        metaText != null;
    // 已完成整条降一格：备注、重复这些细节也跟着一起变灰
    final detailColor = done
        ? theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.55)
        : theme.colorScheme.onSurfaceVariant;

    // 重要程度：0 低 / 1 中 / 2 高。非 0 时在卡片最左侧立一条竖线，
    // 形状对着第三方待办 App 的条目左边框做的（整行一条色带，而不是标题前一个点）。
    //
    // 颜色只按优先级取（低=不画线、中=橙、高=红），和月历色条是同一套：
    // 不做自选标记色，「工作一色、生活一色」那种分类没有明确需求，
    // 多一排色块反而把新建面板撑得老长。
    final priorityAccent =
        task.priority > 0 ? priorityColor(task.priority) : null;
    // 已完成的条目竖线同样压暗：事情做完了，别再让优先级抢视线。
    final accentColor = priorityAccent == null
        ? null
        : (done ? priorityAccent.withValues(alpha: 0.4) : priorityAccent);

    // 标题样式集中在这里：改字号时，优先级竖线宽度和左侧留白要一起看。
    //
    // 15sp 是对着第三方待办 App 的标题量出来的：那边一行字高比我们 17sp 时
    // 矮约 17%，换算过来 14sp 出头；压到 15sp 既跟上了观感，又比 14sp 好读。
    // 字重取 w500 而不是 w600——字号小下来之后再叠 SemiBold 会显得发黑，
    // Medium 才有「标题比备注更实、但不抢眼」的分寸。
    //
    // 顺带一个好处：卡片内容区约 290dp（393dp 屏），17 个字 × 17sp ≈ 289dp，
    // 「把每台设备都改成滑窗偏移特征点算法」这种长标题刚好多出一个字、被挤到
    // 第二行；15sp 后同一条能单行放下，列表不再一条高一条矮。
    final titleStyle = theme.textTheme.bodyLarge?.copyWith(
      fontSize: 15,
      fontWeight: FontWeight.w500,
      decoration: done ? TextDecoration.lineThrough : null,
      // 划掉的同时整行压成灰色：完成的事留在列表里，但不抢视线
      color: done
          ? theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6)
          : theme.colorScheme.onSurface,
    );

    // 已完成的任务整块降低存在感，视线自然落到没做完的上面。
    //
    // 这里刻意用**不透明**色：把 45% 的灰预先合成到页面底色上，观感和半透明
    // 完全一样，但卡片底下的东西不会再透上来。左滑删除时红色底衬会压到卡片
    // 下面 1dp 挡接缝，半透明卡片会把那一块渲染成粉色（已完成条目左滑看到
    // 的「整块发粉、删除按钮旁边多出一个色块」就是这么来的）。
    final doneSurface = Color.alphaBlend(
      theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
      theme.scaffoldBackgroundColor,
    );

    final card = Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: done ? doneSurface : theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(kRadius),
          border: Border.all(
            color: done
                ? theme.colorScheme.outlineVariant.withValues(alpha: 0.25)
                : theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 10, 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // 勾选框压到 40dp（默认会撑到 48dp 的触摸区），
                      // 卡片跟着矮下来；整行仍然可以点开编辑，不影响操作。
                      IconButton(
                        onPressed: onToggle,
                        tooltip: done ? '标记为未完成' : '标记为已完成',
                        iconSize: 22,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 40,
                          height: 40,
                        ),
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        // 勾选状态用 AnimatedSwitcher 过渡：空心圆换成实心勾时
                        // 轻轻「弹」一下（放大淡入 + 缩小淡出），点完立刻有反馈。
                        // 首页勾掉一条时，条目本身还会播一段下沉动画（见
                        // TaskListView），先有这一下，才知道自己点中了。
                        icon: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          switchInCurve: Curves.easeOutBack,
                          switchOutCurve: Curves.easeIn,
                          transitionBuilder: (child, animation) =>
                              ScaleTransition(
                            scale: animation,
                            child: FadeTransition(
                              opacity: animation,
                              child: child,
                            ),
                          ),
                          child: Icon(
                            done
                                ? Icons.check_circle
                                : Icons.radio_button_unchecked,
                            key: ValueKey<bool>(done),
                            color: done
                                ? theme.colorScheme.onSurfaceVariant
                                    .withValues(alpha: 0.55)
                                : theme.colorScheme.outline,
                          ),
                        ),
                      ),
                      Expanded(
                        // 标题的垂直位置分两种情况。
                        //
                        // 有第二行（备注/重复标记）时保留顶部 3dp：标题和备注是
                        // 一个整体，这点留白是早先对着第三方待办 App 调出来的
                        // 观感补偿（整块略往下压），这次不动它。
                        //
                        // 只有一行时，标题要在卡片里真正上下居中。实测行框居中
                        // 后墨迹仍偏低约 2dp（行框带着 1.5dp 顶部补偿，字形本身
                        // 又压着行框下半截），所以单行不垫顶部、改在底部垫 1dp——
                        // Column 被 Row 整体抬高半格，墨迹正好落在卡片中线上。
                        // 勾选框是正圆，始终按几何居中，不跟着挪。
                        child: Padding(
                          padding: hasDetail
                              ? const EdgeInsets.only(top: 3)
                              : const EdgeInsets.only(bottom: 1),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // 横向撑满整行：标题右侧的空白也属于这条任务。
                              // 左滑展开时点它能命中最上层的「先收起」遮罩，
                              // 而不是只有文字本身那一小块可点。
                              SizedBox(
                                width: double.infinity,
                                child: Text(
                                  task.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: titleStyle,
                                ),
                              ),
                              // 只有真有备注、截止日期或重复标记时才出现第二行；
                              // 备注占满剩余宽度（太长就省略），日期和重复图标
                              // 贴在右侧，不会被长备注挤掉。
                              if (hasDetail) ...[
                                const SizedBox(height: 3),
                                Row(
                                  children: [
                                    if (tag != null) ...[
                                      _TagBadge(tag: tag, done: done),
                                      if (note.isNotEmpty ||
                                          metaText != null ||
                                          task.recurrence.isNotEmpty ||
                                          hasNoteDoc)
                                        const SizedBox(width: 6),
                                    ],
                                    if (note.isNotEmpty)
                                      Expanded(
                                        child: Text(
                                          note,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(color: detailColor),
                                        ),
                                      )
                                    else if (metaText != null)
                                      // 没有备注时把日期推到最右边：
                                      // 同一种排序下每张卡片的日期落在同一列上，
                                      // 扫一眼就能比较哪天更早。
                                      const Spacer(),
                                    if (metaText != null) ...[
                                      if (note.isNotEmpty)
                                        const SizedBox(width: 8),
                                      Text(
                                        metaText!,
                                        maxLines: 1,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(color: detailColor),
                                      ),
                                    ],
                                    if (task.recurrence.isNotEmpty) ...[
                                      if (note.isNotEmpty || metaText != null)
                                        const SizedBox(width: 6),
                                      Icon(
                                        Icons.repeat,
                                        size: 12,
                                        color: detailColor,
                                      ),
                                    ],
                                    // 有笔记的小标记。备注已经在第二行占着，
                                    // 再压一行文字就太满，用一个图标表示「这条
                                    // 还写过笔记」就够了。
                                    if (hasNoteDoc) ...[
                                      if (note.isNotEmpty ||
                                          metaText != null ||
                                          task.recurrence.isNotEmpty)
                                        const SizedBox(width: 6),
                                      Icon(
                                        Icons.description_outlined,
                                        size: 12,
                                        color: detailColor,
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (showDragHandle && dragIndex != null)
                        ReorderableDragStartListener(
                          index: dragIndex!,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Icon(
                              Icons.drag_indicator,
                              size: 18,
                              color: theme.colorScheme.outlineVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                // 重要程度竖线：贴卡片左边缘、贯穿整行。
                // 用 Stack 叠在内容旁而不是塞进 Row，是为了不改变标题的左起点，
                // 也避开 IntrinsicHeight 在长列表里反复测高。
                if (accentColor != null)
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    child: AnimatedContainer(
                      key: const ValueKey('task-priority-strip'),
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      width: 3,
                      color: accentColor,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    if (onDelete == null) return card;
    return _SwipeToDelete(
      onDelete: onDelete!,
      child: card,
    );
  }
}

/// 卡片上的标签胶囊：中性浅底 + 主题色字，不抢优先级竖线的视线。
class _TagBadge extends StatelessWidget {
  const _TagBadge({required this.tag, required this.done});

  final String tag;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final foreground = done
        ? scheme.onSurfaceVariant.withValues(alpha: 0.55)
        : scheme.primary;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 96),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: done
              ? scheme.outlineVariant.withValues(alpha: 0.22)
              : scheme.primary.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(
          tag,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 10.5,
            height: 1.2,
            fontWeight: FontWeight.w500,
            color: foreground,
          ),
        ),
      ),
    );
  }
}

/// 左滑露出删除按钮。
///
/// 交互：手指往左拖，卡片跟着走并露出右侧红色删除区；
/// 松手时超过阈值自动停在展开态，否则弹回。
/// 点红色区域执行删除，点卡片其他位置收起。
class _SwipeToDelete extends StatefulWidget {
  const _SwipeToDelete({required this.child, required this.onDelete});

  final Widget child;
  final VoidCallback onDelete;

  @override
  State<_SwipeToDelete> createState() => _SwipeToDeleteState();
}

class _SwipeToDeleteState extends State<_SwipeToDelete>
    with SingleTickerProviderStateMixin {
  /// 删除区宽度
  static const double _actionWidth = 88;

  /// 0 = 收起，1 = 完全展开
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final delta = -details.primaryDelta! / _actionWidth;
    setState(() {
      _controller.value = (_controller.value + delta).clamp(0.0, 1.0);
    });
  }

  void _onDragEnd(DragEndDetails details) {
    // 快速滑动（fling）按方向直接定夺，否则拖过一半才停在展开态
    final velocity = details.primaryVelocity ?? 0;
    if (velocity < -300) {
      _controller.forward();
    } else if (velocity > 300) {
      _controller.reverse();
    } else {
      if (_controller.value > 0.5) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  void _close() {
    if (_controller.value != 0) _controller.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        final open = t > 0.001;
        // 卡片向左平移的距离（松手后露出右侧删除区）
        final revealed = _actionWidth * t;
        return ClipRect(
          child: Stack(
            children: [
              // 删除底衬：只负责「卡片让出来的那一块」，右侧贴屏幕、左侧贴卡片右边缘。
              //
              // 宽度 = 露出来的距离（[revealed]）+ 1dp 挡接缝 + 一个卡片圆角（[kRadius]）。
              // 多出来那个圆角是必须的：卡片右边缘是 14dp 的圆弧，红色如果只画到
              // 卡片右边缘（width: revealed + 1），圆弧外面就空出两个页面底色的三角
              // 缺口，红色左边缘变成一条生硬的直线，接缝处很难看。红色多铺一个圆角
              // 压到卡片底下，交界处的形状就完全由卡片自己的圆弧来定。
              //
              // 但**不能**写成 left: revealed - 1 —— 那会把红色从 revealed 一路铺到
              // 最右边，大半个色块藏在卡片底下：已完成条目是半透明灰卡片的话，红色
              // 透上来会把整条染成粉色（所以卡片底色已经改成不透明的合成色了）。
              if (open)
                Positioned(
                  top: 0,
                  right: 0,
                  bottom: 8,
                  width: revealed + 1 + kRadius,
                  child: GestureDetector(
                    onTap: () {
                      _close();
                      widget.onDelete();
                    },
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      key: const ValueKey('task-delete-backing'),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.error,
                        // 右侧圆角与卡片一致；左侧直角（被卡片盖住，看不见）
                        borderRadius: const BorderRadius.horizontal(
                          right: Radius.circular(kRadius),
                        ),
                      ),
                      alignment: Alignment.centerRight,
                      clipBehavior: Clip.hardEdge,
                      // 内容随滑动淡入 + 轻微右移，划到底才完全站定，
                      // 避免一滑就露出半截图标显得生硬。
                      child: Opacity(
                        opacity: t.clamp(0.0, 1.0),
                        child: Padding(
                          padding: EdgeInsets.only(
                            right: 18 - 8 * (1 - t.clamp(0.0, 1.0)),
                          ),
                          // 刚起手时红色底衬只有几 dp 宽，固定尺寸的图标和文字
                          // 塞不进去会触发 debug 下的 overflow 断言。这里放开宽度
                          // 上限让内容按自身尺寸排，超出部分交给外层的
                          // Clip.hardEdge 裁掉——视觉与原先一致。
                          child: OverflowBox(
                            alignment: Alignment.centerRight,
                            maxWidth: double.infinity,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.delete_outline,
                                  color: theme.colorScheme.onError,
                                  size: 22,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '删除',
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: theme.colorScheme.onError,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Transform.translate(
                offset: Offset(-revealed, 0),
                child: GestureDetector(
                  // 只接管水平拖动，纵向滚动仍然交给外层列表
                  onHorizontalDragUpdate: _onDragUpdate,
                  onHorizontalDragEnd: _onDragEnd,
                  child: Stack(
                    children: [
                      widget.child,
                      // 展开时点卡片任意位置先收起，避免误触编辑
                      if (open)
                        Positioned.fill(
                          child: GestureDetector(
                            onTap: _close,
                            behavior: HitTestBehavior.opaque,
                            child: const SizedBox.expand(),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 空白状态：区分「今天还没安排」与「全部清空」两种语气。
class EmptyTasks extends StatelessWidget {
  const EmptyTasks({super.key, required this.title, required this.hint});

  final String title;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.check_circle_outline,
            size: 56,
            color: theme.colorScheme.outlineVariant,
          ),
          const SizedBox(height: 12),
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            hint,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 打开任务编辑面板：窄屏用底部弹层，宽屏用对话框。
///
/// 和新建面板（[showQuickAddSheet]）一样，打开时不自动聚焦标题：
/// 输入法不会自己顶上来，点一下标题才开始打字。
Future<void> openTaskEditor(BuildContext context, Task task) async {
  final wide = MediaQuery.sizeOf(context).width >= 900;
  final panel = TaskEditorPanel(task: task);
  if (wide) {
    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: panel,
        ),
      ),
    );
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
      ),
      child: SingleChildScrollView(child: panel),
    ),
  );
}
