import 'package:material_ui/material_ui.dart';

/// 右下角的「回到今天」圆钮：滑到别的周之后浮出来，点一下直接跳回今天。
///
/// 只在需要时出现，所以做成实心圆形主色按钮——一眼能看见、单手能点到，
/// 又不长期占着列表的版面。
class BackToTodayButton extends StatelessWidget {
  const BackToTodayButton({super.key, required this.onTap});

  final VoidCallback onTap;

  /// 直径：比 48dp 的最小点击区稍大一点，拇指点着更稳。
  static const double diameter = 52;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: '回到今天',
      child: Material(
        color: scheme.primary,
        elevation: 3,
        shadowColor: scheme.shadow,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: const SizedBox(
            width: diameter,
            height: diameter,
            child: Center(child: _Label()),
          ),
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Text(
      '今天',
      textAlign: TextAlign.center,
      style: TextStyle(
        color: scheme.onPrimary,
        fontSize: 14,
        fontWeight: FontWeight.w600,
        height: 1,
      ),
    );
  }
}
