import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/apk_updater.dart';
import '../../core/update_download_manager.dart';
import '../../core/version_check.dart';

// InstallPhase 的主人是 UpdateDownloadManager（下载不随弹窗生死），这里
// re-export 出去，测试和展示层继续从本文件拿，不用改 import。
export '../../core/update_download_manager.dart' show InstallPhase;

/// 弹出「下载 + 安装」的过程窗口。
///
/// 不可点外部关闭：下载跑到一半被误关，用户就只剩一个进度条残影，不知道
/// 到底装没装。要退出有明确的按钮 —— 「去后台下载」（下载继续，进度挪到
/// 通知栏）或「取消下载」（真的停）。
Future<void> showUpdateInstallDialog(
  BuildContext context,
  UpdateInfo info,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => UpdateInstallDialog(info: info),
  );
}

/// 「立即更新」的统一入口：各页面拿到 [UpdateAction.download] 后都走这里。
///
/// Android 走应用内下载 + 系统安装器；桌面和 Web 没有这条路，仍旧把安装包
/// 链接交给系统默认程序（Windows 的 -setup.exe 本来就是双击运行）。
///
/// 收成一个函数而不是在每处各写一遍：以前首页横幅和设置页各有一份几乎逐字
/// 相同的「打开失败就复制链接」逻辑，改一处忘另一处就会出现两种行为。
Future<void> startUpdateInstall(BuildContext context, UpdateInfo info) async {
  if (ApkUpdater.supported) {
    await showUpdateInstallDialog(context, info);
    return;
  }

  final target = info.url.isNotEmpty ? info.url : info.page;
  if (await openDownloadPage(target)) return;
  if (!context.mounted) return;

  await Clipboard.setData(ClipboardData(text: target));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      const SnackBar(content: Text('没能唤起浏览器，下载地址已复制，粘贴到浏览器打开即可')),
    );
}

/// 过程窗口本体：只做「听 [UpdateDownloadManager] 的状态 + 接按钮」。
///
/// 下载归 manager 跑，弹窗开开关关都影响不到它 —— 用户把弹窗关掉只是把
/// 进度挪到通知栏看，包照下不误；下完自动拉起系统安装界面，或通知点「安装」。
///
/// 拆分方式和设置页的 `CheckUpdateTile` / `CheckUpdateTileView` 一致：
/// 带状态的这层只做流程，纯展示的那层能单独出预览图、单独测各种状态在
/// 360 宽 + 1.4 倍字号下会不会挤爆。
class UpdateInstallDialog extends StatefulWidget {
  const UpdateInstallDialog({super.key, required this.info, this.manager});

  final UpdateInfo info;

  /// 测试时注入假的协调器；正常不传，用全局单例。
  final UpdateDownloadManager? manager;

  @override
  State<UpdateInstallDialog> createState() => _UpdateInstallDialogState();
}

class _UpdateInstallDialogState extends State<UpdateInstallDialog> {
  UpdateDownloadManager get _manager =>
      widget.manager ?? UpdateDownloadManager.instance;

  @override
  void initState() {
    super.initState();
    _manager.state.addListener(_onChange);
    // 别在 initState 里直接 await：第一帧还没画出来，弹窗会白屏一下。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _manager.start(widget.info);
    });
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _manager.state.removeListener(_onChange);
    // 关键：下载不随弹窗停。关掉弹窗只是把进度挪到通知栏（见 manager 注释）。
    super.dispose();
  }

  /// 「去后台下载」/「关闭」：窗口走了，下载不停。
  void _dismiss() => Navigator.of(context).pop();

  /// 「取消下载」：这才是真的停，通知也一起撤。
  void _cancelDownload() {
    _manager.cancel();
    Navigator.of(context).pop();
  }

  Future<void> _openPermissionSettings() async {
    final opened = await _manager.openPermissionSettings();
    if (!mounted) return;
    if (!opened) {
      _manager.failWith(
        '没能打开系统设置。请手动到「设置 → 应用 → 特殊权限 → 安装未知应用」里允许本应用。',
      );
    }
  }

  Future<void> _openBrowser() async {
    final opened = await openDownloadPage(widget.info.url);
    if (!mounted) return;
    if (!opened) {
      _manager.failWith('没能打开浏览器。可以手动访问 ${widget.info.url}');
    }
  }

  /// 平均速度，用来区分「慢」和「卡死了」。拿不到就开始时的 0。
  String _speedText() {
    final s = _manager.state.value;
    if (s.phase != InstallPhase.downloading || s.received <= 0) return '';
    final startedAt = s.startedAt;
    if (startedAt == null) return '';
    final seconds = DateTime.now().difference(startedAt).inMilliseconds / 1000;
    if (seconds < 1) return '';
    final bytesPerSecond = s.received / seconds;
    final text = formatUpdateSize(bytesPerSecond.round());
    return text.isEmpty ? '' : '$text/s';
  }

  @override
  Widget build(BuildContext context) {
    final s = _manager.state.value;
    return UpdateInstallView(
      phase: s.phase,
      version: s.version.isEmpty ? widget.info.version : s.version,
      received: s.received,
      total: s.total,
      speed: _speedText(),
      message: s.message,
      onDismiss: _dismiss,
      onCancelDownload: _cancelDownload,
      onInstall: _manager.installNow,
      onRetry: _manager.retry,
      onContinue: _manager.resumeAfterPermission,
      onOpenSettings: _openPermissionSettings,
      onOpenBrowser: _openBrowser,
    );
  }
}

/// 纯展示层：给定状态画出来，不碰网络也不碰通道。
class UpdateInstallView extends StatelessWidget {
  const UpdateInstallView({
    super.key,
    required this.phase,
    required this.version,
    required this.received,
    required this.total,
    required this.speed,
    required this.message,
    required this.onDismiss,
    required this.onCancelDownload,
    required this.onInstall,
    required this.onRetry,
    required this.onContinue,
    required this.onOpenSettings,
    required this.onOpenBrowser,
  });

  final InstallPhase phase;
  final String version;
  final int received;
  final int? total;
  final String speed;
  final String message;

  /// 关掉窗口，下载继续（「去后台下载」/「关闭」）。
  final VoidCallback onDismiss;

  /// 停掉下载并关掉窗口（「取消下载」）。
  final VoidCallback onCancelDownload;

  /// 把下好的包交给系统安装器。
  final VoidCallback onInstall;
  final VoidCallback onRetry;
  final VoidCallback onContinue;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenBrowser;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Dialog(
      backgroundColor: scheme.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Header(phase: phase, version: version),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
                child: _Body(
                  phase: phase,
                  version: version,
                  received: received,
                  total: total,
                  speed: speed,
                  message: message,
                ),
              ),
            ),
            Divider(
              height: 1,
              thickness: 1,
              color: scheme.outlineVariant.withValues(alpha: 0.5),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: _Actions(
                phase: phase,
                onDismiss: onDismiss,
                onCancelDownload: onCancelDownload,
                onInstall: onInstall,
                onRetry: onRetry,
                onContinue: onContinue,
                onOpenSettings: onOpenSettings,
                onOpenBrowser: onOpenBrowser,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 顶部图标 + 一句话。图标随进度换，用户瞥一眼就知道走到哪了。
class _Header extends StatelessWidget {
  const _Header({required this.phase, required this.version});

  final InstallPhase phase;
  final String version;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final onColor = scheme.onPrimaryContainer;

    final (icon, title) = switch (phase) {
      InstallPhase.idle || InstallPhase.checking =>
        (Icons.system_update_alt, '准备更新'),
      InstallPhase.needPermission => (Icons.verified_user_outlined, '还需要一步授权'),
      InstallPhase.downloading => (Icons.downloading, '正在下载新版本'),
      InstallPhase.ready => (Icons.download_done, '新版本已下载'),
      InstallPhase.installing => (Icons.install_mobile_outlined, '正在打开安装程序'),
      InstallPhase.failed => (Icons.error_outline, '更新没有完成'),
    };

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.primaryContainer,
            Color.alphaBlend(
              scheme.primary.withValues(alpha: 0.26),
              scheme.primaryContainer,
            ),
          ],
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, size: 26, color: scheme.onPrimary),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: onColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'v$version',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: onColor.withValues(alpha: 0.8),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({
    required this.phase,
    required this.version,
    required this.received,
    required this.total,
    required this.speed,
    required this.message,
  });

  final InstallPhase phase;
  final String version;
  final int received;
  final int? total;
  final String speed;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );

    switch (phase) {
      case InstallPhase.idle:
      case InstallPhase.checking:
        return _paragraph(context, '正在检查安装权限…', muted);

      case InstallPhase.needPermission:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            _paragraph(
              context,
              'Android 不允许应用自己装包，需要你允许「朝暮Todo」安装应用。'
              '这个开关只需打开一次，以后每次更新都会直接下载。',
              theme.textTheme.bodyMedium?.copyWith(height: 1.5),
            ),
            if (message.isNotEmpty) ...[
              const SizedBox(height: 10),
              _paragraph(
                context,
                message,
                muted?.copyWith(color: scheme.primary),
              ),
            ],
          ],
        );

      case InstallPhase.downloading:
        final ratio = total != null && total! > 0
            ? (received / total!).clamp(0.0, 1.0)
            : null;
        final percent = ratio == null ? '' : '${(ratio * 100).floor()}%';
        final sizeText = total != null && total! > 0
            ? '${formatUpdateSize(received)} / ${formatUpdateSize(total)}'
            : formatUpdateSize(received);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 8,
                backgroundColor: scheme.surfaceContainerHighest,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    [sizeText, if (speed.isNotEmpty) speed].join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (percent.isNotEmpty)
                  Text(
                    percent,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            _paragraph(
              context,
              '可以放心切到后台：下载会继续，进度显示在通知栏；'
              '下完会通知你点「安装」，回到应用也会自动弹出安装界面。',
              muted,
            ),
          ],
        );

      case InstallPhase.ready:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            _paragraph(
              context,
              '安装包已经下载好了，随时可以装。',
              theme.textTheme.bodyMedium?.copyWith(height: 1.5),
            ),
            const SizedBox(height: 10),
            _paragraph(
              context,
              '点「安装」打开系统安装界面；或者下拉通知栏，点那条「点此安装」。',
              muted,
            ),
          ],
        );

      case InstallPhase.installing:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            _paragraph(
              context,
              '正在打开系统安装界面。',
              theme.textTheme.bodyMedium?.copyWith(height: 1.5),
            ),
            const SizedBox(height: 10),
            _paragraph(
              context,
              '接下来请在弹出的系统窗口里点「安装」。任务、专注记录和设置都会保留。',
              muted,
            ),
          ],
        );

      case InstallPhase.failed:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            _paragraph(
              context,
              message.isEmpty ? '更新没有完成，可以重试。' : message,
              theme.textTheme.bodyMedium?.copyWith(height: 1.5),
            ),
            const SizedBox(height: 10),
            _paragraph(
              context,
              '也可以用浏览器下载安装包，效果一样，只是要多点几步。',
              muted,
            ),
          ],
        );
    }
  }

  Widget _paragraph(BuildContext context, String text, TextStyle? style) {
    return Text(text, style: style);
  }
}

/// 底部按钮。主按钮永远只有一个，避免用户在两个都能点的按钮前犹豫。
class _Actions extends StatelessWidget {
  const _Actions({
    required this.phase,
    required this.onDismiss,
    required this.onCancelDownload,
    required this.onInstall,
    required this.onRetry,
    required this.onContinue,
    required this.onOpenSettings,
    required this.onOpenBrowser,
  });

  final InstallPhase phase;
  final VoidCallback onDismiss;
  final VoidCallback onCancelDownload;
  final VoidCallback onInstall;
  final VoidCallback onRetry;
  final VoidCallback onContinue;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenBrowser;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // 主按钮：这一步最该做的事。
    // downloading 给「去后台下载」而不是「取消」：用户最常见的意图是去干别的，
    // 不是放弃更新 —— 下载在后台继续，关掉窗口不等于取消。
    final (primaryLabel, primaryAction) = switch (phase) {
      InstallPhase.idle || InstallPhase.checking => ('取消', onCancelDownload),
      InstallPhase.needPermission => ('去打开开关', onOpenSettings),
      InstallPhase.downloading => ('去后台下载', onDismiss),
      InstallPhase.ready => ('安装', onInstall),
      InstallPhase.installing => ('关闭', onDismiss),
      InstallPhase.failed => ('重试', onRetry),
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton(
          onPressed: primaryAction,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          ),
          child: Text(primaryLabel),
        ),
        // 次要入口。用 Wrap 而不是 Row —— 1.4 倍字号下两个按钮并排会挤出屏幕。
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 4,
          children: switch (phase) {
            InstallPhase.needPermission => [
              TextButton(
                onPressed: onContinue,
                child: const Text('已经打开了，继续下载'),
              ),
            ],
            InstallPhase.downloading || InstallPhase.ready => [
              TextButton(
                onPressed: onCancelDownload,
                style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.onSurfaceVariant,
                ),
                child: const Text('取消下载'),
              ),
            ],
            InstallPhase.installing => <Widget>[],
            InstallPhase.idle ||
            InstallPhase.checking ||
            InstallPhase.failed =>
              [
                TextButton(
                  onPressed: onOpenBrowser,
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.onSurfaceVariant,
                  ),
                  child: const Text('用浏览器下载'),
                ),
              ],
          },
        ),
      ],
    );
  }
}
