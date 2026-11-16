import 'package:material_ui/material_ui.dart';

import '../../core/desktop_shell.dart';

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
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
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
                      subtitle: const Text('轻清单 0.5.0 · Flutter 跨平台版本'),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Text(
                  '下一版路线：重复任务 · 后台通知 · 统计报表 · 桌面托盘与全局快捷键 · 多端同步',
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
