import 'package:material_ui/material_ui.dart';

import '../../../core/version_check.dart';

/// 首页顶部的「有新版本」提示条。
///
/// 用横幅而不是启动弹窗：更新不是紧急事项，弹窗会挡住用户本来要干的事，
/// 还容易被养成「无脑点掉」的习惯。关掉只对当前这一版生效，下次发版还会出来。
///
/// 抽成独立 widget 是为了能单独出预览图、单独测布局：360 宽 + 大字号是最
/// 容易挤爆的组合，埋在 HomeShell 里就得连数据库、同步控制器一起搭环境才验得了。
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({
    super.key,
    required this.info,
    required this.isFirst,
    required this.onOpen,
    required this.onDismiss,
  });

  final UpdateInfo info;

  /// 是不是页面最顶上那条：只有最上面那条要自己让出状态栏高度。
  final bool isFirst;

  final VoidCallback onOpen;

  /// 关掉横幅（只对当前版本生效）。
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final topInset = isFirst ? MediaQuery.paddingOf(context).top : 0.0;
    final onColor = theme.colorScheme.onPrimaryContainer;
    // 服务端可能一条说明都没给（走兜底分支时），此时只显示版本号
    final note = info.notes.isNotEmpty ? info.notes.first : '';

    return Material(
      color: theme.colorScheme.primaryContainer,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, topInset + 10, 4, 10),
          child: Row(
            children: [
              Icon(Icons.system_update_alt, size: 18, color: onColor),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  note.isEmpty
                      ? '有新版本 ${info.version}'
                      : '新版本 ${info.version} · $note',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: onColor),
                ),
              ),
              TextButton(
                onPressed: onOpen,
                style: TextButton.styleFrom(
                  foregroundColor: onColor,
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: const Text('去更新'),
              ),
              IconButton(
                onPressed: onDismiss,
                icon: Icon(Icons.close, size: 18, color: onColor),
                visualDensity: VisualDensity.compact,
                tooltip: '这一版不再提示',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
