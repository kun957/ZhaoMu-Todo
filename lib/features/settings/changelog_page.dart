import 'package:material_ui/material_ui.dart';

import '../../core/changelog.dart';

/// 更新日志：按版本倒序列出每一版改了什么。
///
/// 内容来自 [kChangelog]（代码内静态数据），不联网、不查数据库，
/// 所以离线、第一次安装都能正常打开。
class ChangelogPage extends StatelessWidget {
  const ChangelogPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 8, 20, 6),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back),
                        tooltip: '返回',
                      ),
                      const SizedBox(width: 2),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '更新日志',
                              style: theme.textTheme.headlineSmall,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '当前 v$kAppVersion · 共 ${kChangelog.length} 个版本',
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                    children: [
                      for (var i = 0; i < kChangelog.length; i++) ...[
                        if (i > 0) const SizedBox(height: 12),
                        _VersionCard(
                          entry: kChangelog[i],
                          isCurrent: kChangelog[i].version == kAppVersion,
                        ),
                      ],
                      const SizedBox(height: 20),
                      Text(
                        '更新日志随版本发布更新，只记录会影响使用的改动。',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 单个版本的卡片：版本号 + 日期 + 一句话标题 + 逐条变化。
class _VersionCard extends StatelessWidget {
  const _VersionCard({required this.entry, required this.isCurrent});

  final ChangelogEntry entry;
  final bool isCurrent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Material(
      color: scheme.surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  entry.label,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 8),
                if (isCurrent)
                  _Pill(
                    text: '当前版本',
                    background: scheme.primaryContainer,
                    foreground: scheme.onPrimaryContainer,
                  )
                else if (entry.milestone)
                  _Pill(
                    text: '最初版本',
                    background: scheme.surfaceContainerHighest,
                    foreground: scheme.onSurfaceVariant,
                  ),
                const Spacer(),
                Text(entry.date, style: theme.textTheme.labelSmall),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              entry.title,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            if (entry.summary != null) ...[
              const SizedBox(height: 4),
              Text(entry.summary!, style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: 10),
            for (final item in entry.items)
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Icon(
                        _iconFor(item.kind),
                        size: 15,
                        color: _colorFor(item.kind, scheme),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        item.text,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 类型 → 图标：新功能用「亮点」，改进用「上升箭头」，修复用「扳手」。
  IconData _iconFor(ChangeKind kind) => switch (kind) {
        ChangeKind.feature => Icons.auto_awesome_outlined,
        ChangeKind.improve => Icons.trending_up_rounded,
        ChangeKind.fix => Icons.build_outlined,
      };

  /// 类型 → 颜色：新增用主色，改进用第三色，修复保持中性。
  Color _colorFor(ChangeKind kind, ColorScheme scheme) => switch (kind) {
        ChangeKind.feature => scheme.primary,
        ChangeKind.improve => scheme.tertiary,
        ChangeKind.fix => scheme.onSurfaceVariant,
      };
}

/// 版本号后面的小标签（当前版本 / 最初版本）。
class _Pill extends StatelessWidget {
  const _Pill({
    required this.text,
    required this.background,
    required this.foreground,
  });

  final String text;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
