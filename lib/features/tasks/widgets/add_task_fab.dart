import 'package:material_ui/material_ui.dart';

/// 右下角的「+」圆钮：点开快速添加面板。
///
/// 首页、收件箱原来在底部常驻一条输入栏，看列表时永远占着一行；
/// 换成跟参考应用一致的悬浮圆钮，把版面还给内容，要记东西再点开。
class AddTaskFab extends StatelessWidget {
  const AddTaskFab({super.key, required this.onTap});

  final VoidCallback onTap;

  /// 直径：比 48dp 的最小点击区大一圈，单手拇指更容易点到。
  static const double diameter = 60;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: '添加任务',
      child: Material(
        color: scheme.primary,
        // 和「回到今天」一个层级：能看出是浮在内容上，又不在浅色背景上糊一圈黑影。
        elevation: 3,
        shadowColor: scheme.shadow,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: diameter,
            height: diameter,
            child: Icon(Icons.add, size: 28, color: scheme.onPrimary),
          ),
        ),
      ),
    );
  }
}
