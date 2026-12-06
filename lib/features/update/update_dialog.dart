import 'package:material_ui/material_ui.dart';

import '../../core/apk_updater.dart';
import '../../core/changelog.dart';
import '../../core/version_check.dart';

/// 用户在更新橱窗里的选择。
enum UpdateAction {
  /// 下载并安装新版本。
  ///
  /// Android 上走应用内下载 + 系统安装器（见 `startUpdateInstall`），
  /// 桌面和 Web 仍旧把安装包链接交给系统默认程序。
  download,

  /// 待会儿再说：本次使用内不再弹，横幅保留。
  later,

  /// 今天别再提醒：今天不再弹，横幅也一起收起。
  muteToday,

  /// 忽略此版本：这一版不再主动提醒（弹窗、横幅、红点全停），
  /// 服务端发了更新的版本才恢复。手动「检查更新」不受影响。
  ignoreVersion,
}

/// 弹出更新橱窗。用户点外部或按返回键关掉时返回 null。
///
/// [autoPrompted] 说明这个橱窗是不是启动时自动弹出来的。自动弹的才在底部
/// 给「今天不再提醒」「忽略此版本」这些收起提醒的出口 —— 用户自己点了
/// 「检查更新」，本来就是他主动要看，再塞关掉提醒的选项等于把按钮按废。
Future<UpdateAction?> showUpdateDialog(
  BuildContext context,
  UpdateInfo info, {
  required bool autoPrompted,
  bool stale = false,
}) {
  return showDialog<UpdateAction>(
    context: context,
    // 标了强制更新的版本不给点外部关闭，否则「必须更新」形同虚设
    barrierDismissible: !info.force,
    builder: (_) => UpdateDialog(
      info: info,
      autoPrompted: autoPrompted,
      stale: stale,
    ),
  );
}

/// 更新橱窗本体。
///
/// 是一个放大的 `Dialog` 而不是 `AlertDialog`：说明有十几二十条，`AlertDialog`
/// 的默认内边距和按钮区根本装不下，而且「标题 + 两行正文 + 两个按钮」的样子
/// 让人一眼以为是个确认框，会条件反射地按掉。这里给它独立的头部、
/// 可滚动的中段和全宽主按钮，用户才愿意往下读完再决定。
///
/// 拆成独立 widget 是为了单独出预览图、单独测布局：360 宽配 1.4 倍字号、
/// 整篇说明、无说明、强制更新这几种情况都是会挤爆的。
class UpdateDialog extends StatelessWidget {
  const UpdateDialog({
    super.key,
    required this.info,
    required this.autoPrompted,
    this.stale = false,
  });

  final UpdateInfo info;

  /// 这个橱窗是不是启动时自动弹出来的。决定底部要不要出现
  /// 「今天不再提醒」「忽略此版本」。
  final bool autoPrompted;

  /// 这份信息是上次查到的（这次没连上服务器）。
  final bool stale;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 矮屏（横屏手机、分屏）下别顶到边：留 84% 高度，中段自己滚。
    final maxHeight = MediaQuery.sizeOf(context).height * 0.84;

    return Dialog(
      // 显式指定底色：中段底部那层渐隐要和它同色，否则会出现一道色带。
      // 主题里本来就写的是 surface，这里只是把它钉死，不随主题版本漂移。
      backgroundColor: scheme.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 420, maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Header(info: info),
            Flexible(
              child: _ScrollArea(
                background: scheme.surface,
                child: _Body(info: info, stale: stale),
              ),
            ),
            _Actions(info: info, autoPrompted: autoPrompted),
          ],
        ),
      ),
    );
  }
}

/// 可滚动的中段。
///
/// 说明有十几条时会超出屏幕，用户得知道「下面还有」。光靠截断的一行字
/// 说明不了这件事，所以底部压一层渐隐：内容像被页面边缘吸收掉，一眼就
/// 知道还能往下滑；滑到底时渐隐消失，也不会挡住最后一行。
class _ScrollArea extends StatefulWidget {
  const _ScrollArea({required this.child, required this.background});

  final Widget child;

  /// 渐隐用的颜色，必须和对话框底色一致。
  final Color background;

  @override
  State<_ScrollArea> createState() => _ScrollAreaState();
}

class _ScrollAreaState extends State<_ScrollArea> {
  final ScrollController _controller = ScrollController();

  /// 下面还有没露出来的内容。
  bool _more = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_sync);
    // 首帧之后才知道内容有多高，这时才算得出要不要渐隐
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _sync() {
    if (!mounted || !_controller.hasClients) return;
    final position = _controller.position;
    // 留 12 像素余量：正好停在最后一行时不该再压一层灰
    final more = position.maxScrollExtent - position.pixels > 12;
    if (more != _more) setState(() => _more = more);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Scrollbar(
          controller: _controller,
          child: SingleChildScrollView(
            controller: _controller,
            // 底部要留够：中段是滚动裁切的，裁切边正好压在最后一行字上
            // 会被看成「按钮盖住了说明」，留一截空白才读得出是「还能往下滚」
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: widget.child,
          ),
        ),
        if (_more)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 32,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      widget.background.withValues(alpha: 0),
                      widget.background,
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 顶部：图标 + 「发现新版本」+ 版本号，铺一层浅色渐变。
class _Header extends StatelessWidget {
  const _Header({required this.info});

  final UpdateInfo info;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final onColor = scheme.onPrimaryContainer;

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.primaryContainer,
            // 往主色偏一点，头部才不是一块死板的色块；用 alphaBlend 而不是
            // 直接叠半透明，深色主题下才不会透出背景显得脏。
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
            child: Icon(
              Icons.rocket_launch_outlined,
              size: 26,
              color: scheme.onPrimary,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '发现新版本',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: onColor.withValues(alpha: 0.8),
                    letterSpacing: 0.6,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'v${info.version}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: onColor,
                    fontWeight: FontWeight.w700,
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

/// 中段：版本对比、这次没连上的说明、整篇更新条目。
class _Body extends StatelessWidget {
  const _Body({required this.info, required this.stale});

  final UpdateInfo info;
  final bool stale;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final size = formatUpdateSize(info.size);
    final detail = info.detail;
    final count = info.detailItemCount;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '当前 $kAppVersion${size.isEmpty ? '' : ' · 安装包 $size'}',
          style: muted,
        ),
        if (stale) ...[
          const SizedBox(height: 6),
          Text('刚才没连上服务器，这是上次查到的版本。', style: muted),
        ],
        const SizedBox(height: 18),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Text(
                detail.isEmpty && info.notes.isEmpty ? '这一版改了什么' : '这一版更新了什么',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            // 条数不是装饰：二十几条说明只露出一屏，先告诉用户「一共多少」，
            // 他才知道往下滑到底能看到什么，而不是滑两下以为漏了。
            if (count > 0)
              Text(
                '共 $count 项',
                style: muted?.copyWith(fontSize: 12),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (detail.isNotEmpty)
          _NoteBlocks(blocks: detail)
        else if (info.notes.isNotEmpty)
          for (final note in info.notes)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: _NoteBullet(text: note),
            )
        else
          Text(
            '服务端这次没带更新说明，可以到 Release 页面看完整内容。',
            style: muted,
          ),
        // 只有服务端没给整篇说明时才留这个入口。正常情况下用户在弹窗里
        // 往下滑就能读完，不必再去浏览器里重新找一遍。
        if (detail.isEmpty && info.page.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: TextButton.icon(
              onPressed: () async {
                // 不关弹窗：用户看完说明回来还能接着按「立即更新」
                await openDownloadPage(info.page);
              },
              icon: const Icon(Icons.open_in_new, size: 16),
              label: const Text('在浏览器里看完整说明'),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                minimumSize: const Size(0, 34),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: scheme.primary,
              ),
            ),
          ),
        const SizedBox(height: 10),
        Text(_footnote(info), style: muted),
      ],
    );
  }

  /// 最后那句「点了会发生什么」。
  ///
  /// 平台必须分开写：Android 已经是应用内下载 + 直接调起安装器，再说
  /// 「会在浏览器里下载」就是骗人；桌面上那句话仍然准确。
  static String _footnote(UpdateInfo info) {
    if (info.force) {
      return '这一版需要更新后才能继续使用。覆盖安装即可，任务和专注记录都会保留。';
    }
    if (ApkUpdater.supported) {
      return '点「立即更新」会在这里下载，下完点一次「安装」就行。任务和专注记录都会保留。';
    }
    return '点「立即更新」会在浏览器里下载安装包，覆盖安装即可，任务和专注记录都会保留。';
  }
}

/// 整篇说明：分组标题 + 小标题 + 每一条改动，按服务端给好的顺序摊开。
///
/// 这里只排原样内容，不做折叠也不做「展开更多」：用户要的就是滑到底能
/// 看完全部，多一层点击等于把刚才那个链接又塞回来一次。
class _NoteBlocks extends StatelessWidget {
  const _NoteBlocks({required this.blocks});

  final List<UpdateNoteBlock> blocks;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    var firstSection = true;

    for (final block in blocks) {
      switch (block.kind) {
        case UpdateNoteKind.section:
          rows.add(
            _NoteSection(title: block.text, first: firstSection),
          );
          firstSection = false;
          break;
        case UpdateNoteKind.heading:
          rows.add(Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 7, left: 15),
            child: Text(
              block.text,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    height: 1.4,
                  ),
            ),
          ));
          break;
        case UpdateNoteKind.item:
          rows.add(Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: _NoteBullet(text: block.text),
          ));
          break;
        case UpdateNoteKind.text:
          rows.add(Padding(
            padding: const EdgeInsets.only(bottom: 9, left: 15),
            child: Text(
              block.text,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    height: 1.5,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ));
          break;
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }
}

/// 一个分组标题：左侧一道主色短竖条 + 加粗标题。
///
/// 加竖条而不是加底色块：分组多的时候，色块会连成一片把说明挤得像表格式
/// 的表格，竖条只在左边点一下，滚动时也好认「现在读到哪一组」。
class _NoteSection extends StatelessWidget {
  const _NoteSection({required this.title, required this.first});

  final String title;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Padding(
      // 第二个分组起要拉开距离，否则上一组的最后一条和下一组的标题粘在一起
      padding: EdgeInsets.only(top: first ? 0 : 20, bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 3,
            height: 14,
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                color: scheme.onSurface,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一条说明：小圆点 + 正文。
class _NoteBullet extends StatelessWidget {
  const _NoteBullet({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 用一个小圆点而不是「·」字符：字号放大后字符点会跟着变粗，
        // 圆点尺寸固定，多行条目看着才整齐。
        Padding(
          padding: const EdgeInsets.only(top: 7),
          child: Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary,
              shape: BoxShape.circle,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
          ),
        ),
      ],
    );
  }
}

/// 底部：全宽的「立即更新」+ 一行次要按钮。
class _Actions extends StatelessWidget {
  const _Actions({required this.info, required this.autoPrompted});

  final UpdateInfo info;
  final bool autoPrompted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 一条极细的分隔：说明区会滚动裁切，有这条线才看得出「上面是内容、
        // 下面是按钮」，否则裁在字中间时像被按钮压住了
        Divider(
          height: 1,
          thickness: 1,
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 不用固定高度：1.4 倍字号下 48 装不下按钮文字，交给按钮自己长高
              FilledButton(
                onPressed: () =>
                    Navigator.of(context).pop(UpdateAction.download),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                ),
                child: const Text('立即更新'),
              ),
              // 强制更新时不留任何退路：少一个按钮，就少一次「点掉继续用旧版」
              if (!info.force) ...[
                const SizedBox(height: 6),
                // 「稍后更新」单独占一行：三个次要按钮挤一行时，字号一大
                // 就折成 2+1 歪在中间；分开排之后每行一件事，谁都不挤谁。
                TextButton(
                  onPressed: () =>
                      Navigator.of(context).pop(UpdateAction.later),
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                  ),
                  child: const Text('稍后更新'),
                ),
                // 「今天不再提醒」「忽略此版本」均分底行，中间一条细竖线
                // 分开点击区（样式对齐上面的横分隔线）。都是收起提醒的
                // 出口，只有自动弹的橱窗才给：用户没主动问，打扰他了就该能退出。
                if (autoPrompted)
                  Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          onPressed: () => Navigator.of(context)
                              .pop(UpdateAction.muteToday),
                          style: TextButton.styleFrom(
                            foregroundColor:
                                theme.colorScheme.onSurfaceVariant,
                            // 半行不到 140 宽，默认内边距会把「今天不再提醒」
                            // 挤到折行；收紧一点，1.4 倍字号下也保持一行
                            padding:
                                const EdgeInsets.symmetric(horizontal: 4),
                          ),
                          child: const Text('今天不再提醒'),
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 16,
                        color: theme.colorScheme.outlineVariant
                            .withValues(alpha: 0.5),
                      ),
                      Expanded(
                        child: TextButton(
                          onPressed: () => Navigator.of(context)
                              .pop(UpdateAction.ignoreVersion),
                          style: TextButton.styleFrom(
                            foregroundColor:
                                theme.colorScheme.onSurfaceVariant,
                            padding:
                                const EdgeInsets.symmetric(horizontal: 4),
                          ),
                          child: const Text('忽略此版本'),
                        ),
                      ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
