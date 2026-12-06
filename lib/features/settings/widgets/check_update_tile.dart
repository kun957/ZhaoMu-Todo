import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/changelog.dart';
import '../../../core/version_check.dart';
import '../../update/update_dialog.dart';

/// 设置页「关于」里的版本与更新入口。
///
/// 侧载安装的 APK 没有应用商店帮忙推新版，这里是用户唯一能主动查的入口，
/// 也是首页横幅点进来之后的落地页。
///
/// 手动检查只有一条规则：**点了就真的去查**。哪怕几分钟前刚自动查过、
/// 哪怕这一行已经显示着「有新版本」，点下去也要重新问一次服务器 ——
/// 用户点这个按钮就是想确认「现在到底有没有新的」，拿本地缓存糊弄他，
/// 等于让按钮失效。所以这里不走节流，永远发真请求（6 秒超时兜底）。
class CheckUpdateTile extends ConsumerWidget {
  const CheckUpdateTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(updateCheckProvider);
    return CheckUpdateTileView(
      state: state,
      onTap: state.checking ? null : () => _runManualCheck(context, ref),
    );
  }

  Future<void> _runManualCheck(BuildContext context, WidgetRef ref) async {
    if (!context.mounted) return;
    await ref.read(updateCheckProvider.notifier).checkNow();
    if (!context.mounted) return;

    final state = ref.read(updateCheckProvider);
    final info = state.latest;

    // 有新版就先给详情：这次没连上也照样给，之前查到的版本仍然值得装，
    // 只是要在弹窗里说清楚「这是上次的结果」。
    if (state.hasUpdate && info != null) {
      // 手动检查不给「今天不再提醒」：这条路本来就是用户主动要走，
      // 再给一个「今天别提醒我」只会让他把刚点过的按钮按废。
      final action = await showUpdateDialog(
        context,
        info,
        allowMuteToday: false,
        stale: state.failed,
      );
      if (action == UpdateAction.download && context.mounted) {
        await _download(context, info);
      }
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();

    if (state.failed) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(_failureText(state.error)),
          action: SnackBarAction(
            label: '重试',
            onPressed: () => _runManualCheck(context, ref),
          ),
        ),
      );
      return;
    }

    messenger.showSnackBar(
      SnackBar(content: Text('已是最新版本 · 当前 $kAppVersion')),
    );
  }

  /// 失败时说清楚下一步该干什么，而不是笼统一句「查不到」。
  String _failureText(UpdateCheckError? error) {
    switch (error) {
      case UpdateCheckError.network:
        return '没连上网络，连上后再试';
      case UpdateCheckError.server:
        return '服务器暂时没响应，过一会儿再试';
      case UpdateCheckError.unsupported:
        return '这个平台请到应用商店更新';
      case null:
        return '没查到版本信息，稍后再试';
    }
  }

  /// 打开下载页；打不开就把链接复制到剪贴板。
  ///
  /// 这条路是从设置页走的，「点了没反应」比「告诉用户怎么做」更糟，
  /// 所以唤起浏览器失败时不静默：兜住异常，把地址直接交到剪贴板。
  Future<void> _download(BuildContext context, UpdateInfo info) async {
    final target = info.url.isNotEmpty ? info.url : info.page;
    final opened = await openDownloadPage(target);
    if (opened || !context.mounted) return;

    await Clipboard.setData(ClipboardData(text: target));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('没能唤起浏览器，下载地址已复制，粘贴到浏览器打开即可')),
      );
  }
}

/// 纯展示的那一层。
///
/// 单独拆出来是为了能对每种状态做布局测试和出预览图：真发一次请求才能
/// 进入「检查中 / 失败」，在测试里没法稳定复现。
class CheckUpdateTileView extends StatelessWidget {
  const CheckUpdateTileView({
    super.key,
    required this.state,
    this.onTap,
  });

  final UpdateCheckState state;

  /// 为 null 表示这一行现在不可点（主要用在「正在检查」时防止重复触发）。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasUpdate = state.hasUpdate;
    final thirdLine = _thirdLine(state);

    return ListTile(
      // 只有真的有两行副标题时才占三行高度，否则下面会空出一截
      isThreeLine: thirdLine != null,
      leading: Icon(
        Icons.system_update_outlined,
        color: hasUpdate ? scheme.primary : null,
      ),
      title: const Text('检查更新'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _mainText(state),
            style: hasUpdate ? TextStyle(color: scheme.primary) : null,
          ),
          if (thirdLine != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                thirdLine,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
      trailing: state.checking
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasUpdate)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '新',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                const Icon(Icons.chevron_right),
              ],
            ),
      onTap: onTap,
    );
  }

  /// 副标题第一行：这一行到底处于什么状态。
  ///
  /// 顺序是有讲究的：**有新版本优先说新版本**，哪怕上一次检查失败了 ——
  /// 用户最该知道的是「有个新版可以装」，失败原因放第二行。
  String _mainText(UpdateCheckState state) {
    if (state.checking) return '正在检查…';

    final info = state.latest;
    if (state.hasUpdate && info != null) {
      final size = formatUpdateSize(info.size);
      return size.isEmpty
          ? '新版本 ${info.version}，点这里更新'
          : '新版本 ${info.version} · $size';
    }

    switch (state.error) {
      case UpdateCheckError.network:
        return '没连上网络，点这里重试';
      case UpdateCheckError.server:
        return '服务器暂时没响应，点这里重试';
      case UpdateCheckError.unsupported:
        return '这个平台请到应用商店更新';
      case null:
        break;
    }

    if (state.checkedAt != null) return '已是最新版本 · 当前 $kAppVersion';
    return '当前版本 $kAppVersion';
  }

  /// 副标题第二行：上次到底什么时候查的。
  ///
  /// 这一行的真正作用是让用户相信「自动检查还在跑」。检查失败时不能
  /// 冒充「刚刚查过」—— [UpdateCheckState.checkedAt] 只在成功时更新，
  /// 所以措辞从「上次检查」换成「上次查到」。
  String? _thirdLine(UpdateCheckState state) {
    if (state.checking) return null;
    final at = state.checkedAt;
    if (state.failed) {
      if (at == null) return null;
      if (state.hasUpdate) return '最近一次没查成，上次成功是${formatCheckedAgo(at)}';
      return '上次查到：${formatCheckedAgo(at)}';
    }
    if (at == null) return null;
    return '上次检查：${formatCheckedAgo(at)}';
  }
}
