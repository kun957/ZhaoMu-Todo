import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/apk_updater.dart';
import '../../core/version_check.dart';

/// 更新流程走到哪一步了。
enum InstallPhase {
  /// 正在查「能不能装」（要不要用户先去开权限）。
  checking,

  /// 用户还没允许「安装未知应用」，等他去设置里打开。
  needPermission,

  /// 正在下载安装包。
  downloading,

  /// 下载完了，已交给系统安装器，等用户在系统弹框里点「安装」。
  installing,

  /// 没成：网络、空间、安装器任何一个环节挂了。
  failed,
}

/// 弹出「下载 + 安装」的过程窗口。
///
/// 不可点外部关闭：下载跑到一半被误关，用户就只剩一个进度条残影，不知道
/// 到底装没装。要退出有明确的「取消」按钮。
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

/// 过程窗口本体：跑下载、管状态、把状态交给 [UpdateInstallView] 画。
///
/// 拆分方式和设置页的 `CheckUpdateTile` / `CheckUpdateTileView` 一致：
/// 带状态的这层只做流程，纯展示的那层能单独出预览图、单独测五种状态在
/// 360 宽 + 1.4 倍字号下会不会挤爆。
class UpdateInstallDialog extends StatefulWidget {
  const UpdateInstallDialog({super.key, required this.info, this.updater});

  final UpdateInfo info;

  /// 测试时注入假的下载器；正常不传，内部自己建一个。
  final ApkUpdater? updater;

  @override
  State<UpdateInstallDialog> createState() => _UpdateInstallDialogState();
}

class _UpdateInstallDialogState extends State<UpdateInstallDialog> {
  late final ApkUpdater _updater = widget.updater ?? ApkUpdater();

  InstallPhase _phase = InstallPhase.checking;
  int _received = 0;
  int? _total;
  String _message = '';
  DateTime _startedAt = DateTime.now();

  /// 用户点了「取消」。下载循环每收一块就查一次，用来断开连接。
  bool _stopped = false;

  @override
  void initState() {
    super.initState();
    // 别在 initState 里直接 await：第一帧还没画出来，弹窗会白屏一下。
    WidgetsBinding.instance.addPostFrameCallback((_) => _begin());
  }

  @override
  void dispose() {
    // 只有自己建的才关：注进来的那个归测试管，关掉会让后面的断言没法跑
    if (widget.updater == null) _updater.dispose();
    super.dispose();
  }

  Future<void> _begin() async {
    // 先问权限再下载：下完 45 MB 才发现装不了，白等一场，
    // 而且用户还得重新回来点一次。
    final allowed = await _updater.canInstallPackages();
    if (!mounted) return;
    if (!allowed) {
      setState(() => _phase = InstallPhase.needPermission);
      return;
    }
    await _download();
  }

  Future<void> _download() async {
    setState(() {
      _phase = InstallPhase.downloading;
      _message = '';
      _stopped = false;
      _startedAt = DateTime.now();
      _total = widget.info.size;
      _received = 0;
    });

    try {
      final file = await _updater.download(
        widget.info,
        shouldStop: () => _stopped,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total ?? _total;
          });
        },
      );
      if (!mounted || _stopped) return;

      setState(() => _phase = InstallPhase.installing);
      final result = await _updater.install(file);
      if (!mounted) return;

      switch (result) {
        case InstallResult.installed:
          // 系统安装器已经盖在上面了，这里留着只会成为背景里的一层空壳
          Navigator.of(context).pop();
          break;
        case InstallResult.needPermission:
          setState(() => _phase = InstallPhase.needPermission);
          break;
        case InstallResult.failed:
          setState(() {
            _phase = InstallPhase.failed;
            _message = '没能打开系统安装器。可以改用浏览器下载，或到「设置 → 应用」里手动安装。';
          });
          break;
        case InstallResult.unsupported:
          setState(() {
            _phase = InstallPhase.failed;
            _message = '这个平台不支持应用内更新，请到官网下载。';
          });
          break;
      }
    } on ApkUpdateFailure catch (err) {
      if (!mounted) return;
      setState(() {
        _phase = InstallPhase.failed;
        _message = err.message;
      });
    }
  }

  Future<void> _openPermissionSettings() async {
    final opened = await _updater.openInstallPermissionSettings();
    if (!mounted) return;
    if (!opened) {
      setState(() {
        _phase = InstallPhase.failed;
        _message = '没能打开系统设置。请手动到「设置 → 应用 → 特殊权限 → 安装未知应用」里允许本应用。';
      });
      return;
    }
    // 用户可能开了，也可能没开就返回。不在这里瞎猜，让他回来点一下
    // 「继续」—— 点的时候再查一次真实状态，比等 onResume 更可靠。
    setState(() => _message = '打开开关后回到这里，点「继续下载」就会接着装。');
  }

  Future<void> _resumeAfterPermission() async {
    final allowed = await _updater.canInstallPackages();
    if (!mounted) return;
    if (!allowed) {
      setState(() => _message = '这个开关还是关着的。允许之后再点一次「继续下载」。');
      return;
    }
    await _download();
  }

  Future<void> _openBrowser() async {
    final opened = await openDownloadPage(widget.info.url);
    if (!mounted) return;
    if (!opened) {
      setState(() {
        _phase = InstallPhase.failed;
        _message = '没能打开浏览器。可以手动访问 ${widget.info.url}';
      });
    }
  }

  void _cancel() {
    _stopped = true;
    Navigator.of(context).pop();
  }

  void _retry() => _download();

  /// 平均速度，用来区分「慢」和「卡死了」。拿不到就开始时的 0。
  String _speedText() {
    if (_phase != InstallPhase.downloading || _received <= 0) return '';
    final seconds = DateTime.now().difference(_startedAt).inMilliseconds / 1000;
    if (seconds < 1) return '';
    final bytesPerSecond = _received / seconds;
    final text = formatUpdateSize(bytesPerSecond.round());
    return text.isEmpty ? '' : '$text/s';
  }

  @override
  Widget build(BuildContext context) {
    return UpdateInstallView(
      phase: _phase,
      version: widget.info.version,
      received: _received,
      total: _total,
      speed: _speedText(),
      message: _message,
      onCancel: _cancel,
      onRetry: _retry,
      onContinue: _resumeAfterPermission,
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
    required this.onCancel,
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
  final VoidCallback onCancel;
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
                onCancel: onCancel,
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
      InstallPhase.checking => (Icons.system_update_alt, '准备更新'),
      InstallPhase.needPermission => (Icons.verified_user_outlined, '还需要一步授权'),
      InstallPhase.downloading => (Icons.downloading, '正在下载新版本'),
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
              '下载过程中请保持应用在前台，切到后台可能会被系统暂停。',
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
              '安装包已下载完成，正在打开系统安装界面。',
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
    required this.onCancel,
    required this.onRetry,
    required this.onContinue,
    required this.onOpenSettings,
    required this.onOpenBrowser,
  });

  final InstallPhase phase;
  final VoidCallback onCancel;
  final VoidCallback onRetry;
  final VoidCallback onContinue;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenBrowser;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // 主按钮：这一步最该做的事
    final (primaryLabel, primaryAction) = switch (phase) {
      InstallPhase.needPermission =>
        ('去打开开关', onOpenSettings),
      InstallPhase.downloading => ('取消', onCancel),
      InstallPhase.installing => ('关闭', onCancel),
      InstallPhase.failed => ('重试', onRetry),
      InstallPhase.checking => ('取消', onCancel),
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
        // 次要入口：授权页给「已开好，继续」，其余给「用浏览器下载」。
        // 用 Wrap 而不是 Row —— 1.4 倍字号下两个按钮并排会挤出屏幕。
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 4,
          children: [
            if (phase == InstallPhase.needPermission)
              TextButton(
                onPressed: onContinue,
                child: const Text('已经打开了，继续下载'),
              )
            else if (phase != InstallPhase.installing)
              TextButton(
                onPressed: onOpenBrowser,
                style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.onSurfaceVariant,
                ),
                child: const Text('用浏览器下载'),
              ),
          ],
        ),
      ],
    );
  }
}
