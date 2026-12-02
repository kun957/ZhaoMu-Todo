import 'package:material_ui/material_ui.dart';

import 'task_editor_sheet.dart';

/// 打开「新建任务」面板：首页、收件箱右下角的 FAB 都走这里。
///
/// 窄屏从底部弹出，宽屏用居中对话框；内容和编辑面板（[openTaskEditor]）是
/// 同一套表单——标题、备注、日期、重复、优先级在新建时就能一次填完。
/// 表单是「边填边存」的：第一笔内容落下之后就自动建出任务，之后改什么都
/// 自动写库，所以这个面板不需要返回值告诉调用方「建没建」。
/// 打开时**不**自动聚焦标题：用户点了输入框才会弹输入法。
Future<void> showQuickAddSheet(
  BuildContext context, {
  required DateTime? dueAt,
  required String hint,
}) async {
  final wide = MediaQuery.sizeOf(context).width >= 900;

  if (wide) {
    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          // 宽屏高度够放整张表单，让对话框高度跟着内容走。
          constraints: const BoxConstraints(maxWidth: 460),
          child: QuickAddSheet(initialDueAt: dueAt, hint: hint),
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
      // 键盘弹出时把面板顶到键盘上方；用弹层自己的 context 读 viewInsets，
      // 键盘高度变化时才会跟着重建。
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
      ),
      child: SingleChildScrollView(
        child: QuickAddSheet(initialDueAt: dueAt, hint: hint),
      ),
    ),
  );
}

/// 新建任务面板的内容。
///
/// 直接复用编辑面板的「新建」形态，避免两套表单的字段顺序、文案越改越不一样。
class QuickAddSheet extends StatelessWidget {
  const QuickAddSheet({
    super.key,
    required this.initialDueAt,
    required this.hint,
  });

  /// 新任务默认落在哪一天；null 表示收件箱。
  final DateTime? initialDueAt;

  /// 输入框的占位文案，由调用方按当前页面决定。
  final String hint;

  @override
  Widget build(BuildContext context) {
    return TaskEditorPanel(initialDueAt: initialDueAt, titleHint: hint);
  }
}
