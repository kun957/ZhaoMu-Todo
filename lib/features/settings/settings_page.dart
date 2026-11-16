import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/desktop_shell.dart';
import '../../core/theme_controller.dart';
import '../../core/theme_presets.dart';

/// 设置页：MVP 阶段先做信息展示，把「数据在哪、接下来做什么」讲清楚。
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
              children: [
                Text(
                  '设置',
                  style: theme.textTheme.headlineMedium,
                ),
                const SizedBox(height: 20),
                if (DesktopShell.instance.isDesktop) ...[
                  _SectionCard(
                    children: const [
                      _AutoStartTile(),
                      Divider(height: 1),
                      ListTile(
                        leading: Icon(Icons.keyboard_outlined),
                        title: Text('全局快捷键'),
                        subtitle: Text('Ctrl + Shift + Space 随时呼出窗口'),
                      ),
                      Divider(height: 1),
                      ListTile(
                        leading: Icon(Icons.minimize_outlined),
                        title: Text('关闭窗口'),
                        subtitle: Text('收进系统托盘，应用继续在后台运行'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                ],
                _SectionCard(
                  children: [
                    const _ThemePickerTile(),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.dark_mode_outlined),
                      title: const Text('外观'),
                      subtitle: const Text('跟随系统深浅色'),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.storage_outlined),
                      title: const Text('数据存储'),
                      subtitle: const Text('本地 SQLite，离线可用，不上传任何数据'),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.sync_outlined),
                      title: const Text('云同步'),
                      subtitle: const Text('下一版本支持：多端登录后增量同步'),
                      trailing: Chip(
                        label: const Text('规划中'),
                        labelStyle: theme.textTheme.labelSmall,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _SectionCard(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.info_outline),
                      title: const Text('关于'),
                      subtitle: const Text('朝暮Todo 0.10.0 · Flutter 跨平台版本'),
                    ),
                    const Divider(height: 1),
                    const ListTile(
                      leading: Icon(Icons.text_fields),
                      title: Text('字体'),
                      subtitle: Text('MiSans · 小米科技（免费商用）'),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Text(
                  '下一步：多端云同步 · 周报导出 · 番茄白噪音 · 自定义主题色',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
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

/// 主题色选择：三套手调预设 +（移动端）「跟随壁纸」。
class _ThemePickerTile extends ConsumerWidget {
  const _ThemePickerTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final current = ref.watch(themeSeedProvider);
    final brightness = theme.brightness;
    final canFollowWallpaper =
        !kIsWeb && (Platform.isAndroid || Platform.isIOS);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.palette_outlined,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 16),
              Text('主题色', style: theme.textTheme.bodyLarge),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 14,
            runSpacing: 10,
            children: [
              for (final preset in ThemePreset.values)
                _Swatch(
                  color: preset.previewColor(brightness),
                  label: preset.label,
                  selected: current == preset.seed,
                  onTap: () =>
                      ref.read(themeSeedProvider.notifier).select(preset.seed),
                ),
              if (canFollowWallpaper)
                _Swatch(
                  gradient: const SweepGradient(
                    colors: [
                      Color(0xFF1F6F5C),
                      Color(0xFF2C5A85),
                      Color(0xFFA34E37),
                      Color(0xFF1F6F5C),
                    ],
                  ),
                  label: '跟随壁纸',
                  selected: current == AppThemeSeed.auto,
                  onTap: () => ref
                      .read(themeSeedProvider.notifier)
                      .select(AppThemeSeed.auto),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    this.color,
    this.gradient,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Color? color;
  final Gradient? gradient;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: color,
                gradient: gradient,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? theme.colorScheme.onSurface
                      : Colors.transparent,
                  width: 2,
                ),
              ),
              child: selected
                  ? const Icon(Icons.check, size: 18, color: Colors.white)
                  : null,
            ),
            const SizedBox(height: 5),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: selected
                    ? theme.colorScheme.onSurface
                    : theme.colorScheme.onSurfaceVariant,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

/// 开机自启开关：状态存在系统里（注册表 / LaunchAgents），每次进来重新读。
class _AutoStartTile extends StatefulWidget {
  const _AutoStartTile();

  @override
  State<_AutoStartTile> createState() => _AutoStartTileState();
}

class _AutoStartTileState extends State<_AutoStartTile> {
  bool _enabled = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final value = await DesktopShell.instance.isAutoStartEnabled();
    if (!mounted) return;
    setState(() {
      _enabled = value;
      _loading = false;
    });
  }

  Future<void> _toggle(bool value) async {
    setState(() => _enabled = value);
    final ok = await DesktopShell.instance.setAutoStart(value);
    if (!mounted) return;
    if (!ok) {
      setState(() => _enabled = !value);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('设置开机自启失败')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      secondary: const Icon(Icons.power_settings_new_outlined),
      title: const Text('开机自启'),
      subtitle: const Text('登录系统后自动在托盘运行'),
      value: _enabled,
      onChanged: _loading ? null : _toggle,
    );
  }
}
