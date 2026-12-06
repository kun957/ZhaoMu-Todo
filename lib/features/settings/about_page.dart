import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/changelog.dart';
import '../../core/theme.dart';
import 'changelog_page.dart';
import 'widgets/check_update_tile.dart';

/// 「关于朝暮Todo」独立页。
///
/// 之前「检查更新」和「更新日志」是塞在设置列表最后的两行，看版本号得滚三屏。
/// 这两行本来就属于「关于」这一类，拆成一页之后：设置页少一行、层级与
/// 微信「设置 → 关于微信 → 检查新版本」那种习惯一致，版本号也终于有个
/// 正常的位置展示。
class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              children: const [
                _AppHeader(),
                SizedBox(height: 24),
                _AboutCard(children: [CheckUpdateTile()]),
                SizedBox(height: 24),
                _AboutCard(children: [_ChangelogRow()]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 图标 + 名称 + 版本号。
class _AppHeader extends StatelessWidget {
  const _AppHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Image.asset(
            'assets/icon/app_logo.png',
            width: 72,
            height: 72,
            filterQuality: FilterQuality.high,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          '朝暮Todo',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'v$kAppVersion',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// 和设置页同一种卡片：surface 底、圆角、行间一条细分隔线。
class _AboutCard extends StatelessWidget {
  const _AboutCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) rows.add(const Divider(height: 1));
      rows.add(children[i]);
    }
    return Material(
      color: scheme.surface,
      borderRadius: BorderRadius.circular(kRadius),
      clipBehavior: Clip.antiAlias,
      child: Column(children: rows),
    );
  }
}

/// 更新日志入口。有未读时右侧挂一个「新」，和原来的行为一致。
class _ChangelogRow extends ConsumerWidget {
  const _ChangelogRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final unread = ref.watch(changelogUnreadProvider);
    final latest = kChangelog.first;

    return ListTile(
      leading: const Icon(Icons.new_releases_outlined),
      title: const Text('更新日志'),
      subtitle: Text('${latest.label} · ${latest.title}'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (unread)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '新',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: () {
        // 打开即视为已读：回到设置页时小红点应该已经消失
        ref.read(changelogSeenProvider.notifier).markRead();
        Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const ChangelogPage()),
        );
      },
    );
  }
}
