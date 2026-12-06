import 'package:material_ui/material_ui.dart';

import '../../core/changelog.dart';

/// 更新日志：按版本倒序列出每一版改了什么。
///
/// 内容来自 [kChangelog]（代码内静态数据），不联网、不查数据库，
/// 所以离线、第一次安装都能正常打开。
class ChangelogPage extends StatelessWidget {
  const ChangelogPage({super.key, this.entries = kChangelog});

  /// 要展示的版本列表，默认就是全部历史。
  ///
  /// 留成参数是为了能用自己造的两三条数据测排版（比如「一版里三种类型都有」
  /// 和「整版只有一条修复」），不用去翻几十张真卡片。
  final List<ChangelogEntry> entries;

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
                              '当前 v$kAppVersion · 共 ${entries.length} 个版本',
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
                      for (var i = 0; i < entries.length; i++) ...[
                        if (i > 0) const SizedBox(height: 12),
                        _VersionCard(
                          entry: entries[i],
                          isCurrent: entries[i].version == kAppVersion,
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
            ..._groupedRows(),
          ],
        ),
      ),
    );
  }

  /// 按「新功能 → 优化 → 修复」分组摊开，空组整段省掉。
  ///
  /// 组的顺序取 [ChangeKind.values] 的声明顺序（feature / improve / fix），
  /// 和发版脚本拼 Release 正文用的顺序是同一套，两边读起来一致。
  ///
  /// 全部版本都走这里，包括很早以前那些 —— 一份列表里新旧两种读法来回切，
  /// 翻到中间根本不知道自己看的是哪一年的规矩。只有一种类型时标题也留着：
  /// 那一行正好回答「这一版是加功能还是修 bug」，省掉反而要逐条去认图标。
  List<Widget> _groupedRows() {
    final rows = <Widget>[];
    var firstGroup = true;
    for (final kind in ChangeKind.values) {
      final group = entry.items.where((item) => item.kind == kind).toList();
      if (group.isEmpty) continue;
      rows.add(_KindHeader(kind: kind, first: firstGroup));
      firstGroup = false;
      for (final item in group) {
        rows.add(_ChangeRow(item: item));
      }
    }
    return rows;
  }
}

/// 一个分组标题：类型图标 + 「新功能 / 优化 / 修复」+ 一条细线。
///
/// 图标和每条前面的那个是同一套：看到 ✨ 就知道下面这几条都是新功能。
/// 右侧那条细线不是为了装饰 —— 一版里三组都出现时，它把「上一条」和
/// 「下一个标题」切开，否则大白话的条目会连成一片，读者分不清归到哪组。
class _KindHeader extends StatelessWidget {
  const _KindHeader({required this.kind, required this.first});

  final ChangeKind kind;

  /// 是不是这一版的第一组：后面几组要多留一点上方间距。
  final bool first;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = _colorFor(kind, scheme);

    return Padding(
      padding: EdgeInsets.only(top: first ? 0 : 10, bottom: 2),
      child: Row(
        children: [
          Icon(_iconFor(kind), size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            kind.label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              height: 1,
              color: scheme.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一条变化：类型小图标 + 正文。
class _ChangeRow extends StatelessWidget {
  const _ChangeRow({required this.item});

  final ChangeItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Icon(
              _iconFor(item.kind),
              size: 15,
              color: _colorFor(item.kind, theme.colorScheme),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(item.text, style: theme.textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}

/// 类型 → 图标：新功能用「亮点」，优化用「上升箭头」，修复用「扳手」。
IconData _iconFor(ChangeKind kind) => switch (kind) {
      ChangeKind.feature => Icons.auto_awesome_outlined,
      ChangeKind.improve => Icons.trending_up_rounded,
      ChangeKind.fix => Icons.build_outlined,
    };

/// 类型 → 颜色：新功能用主色，优化用第三色，修复保持中性。
Color _colorFor(ChangeKind kind, ColorScheme scheme) => switch (kind) {
      ChangeKind.feature => scheme.primary,
      ChangeKind.improve => scheme.tertiary,
      ChangeKind.fix => scheme.onSurfaceVariant,
    };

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
