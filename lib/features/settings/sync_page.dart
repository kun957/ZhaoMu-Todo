import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/sync_client.dart';
import '../../data/sync_controller.dart';

/// 云同步设置页。
///
/// 这一版只做「客户端」：服务端（Cloudflare Worker）要用户自己部署，
/// 地址和同步码都填在这里。所以页面的重点是**把失败原因说清楚** ——
/// 地址写错、同步码不对、网络不通，三种错误的表现完全不同。
class SyncPage extends ConsumerStatefulWidget {
  const SyncPage({super.key});

  @override
  ConsumerState<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends ConsumerState<SyncPage> {
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _tokenController = TextEditingController();
  final TextEditingController _deviceController = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  bool _showToken = false;

  /// 测试连接的结果，成功时显示云端规模。
  SyncServerStatus? _serverStatus;
  String? _testError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _urlController.dispose();
    _tokenController.dispose();
    _deviceController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final store = ref.read(syncStoreProvider);
    final config = await store.load();
    _urlController.text = config.baseUrl;
    _tokenController.text = config.token;
    _deviceController.text =
        config.deviceName.isEmpty ? _defaultDeviceName() : config.deviceName;
    if (!mounted) return;
    setState(() => _loading = false);
  }

  static String _defaultDeviceName() {
    if (kIsWeb) return '浏览器';
    if (Platform.isAndroid) return 'Android 手机';
    if (Platform.isIOS) return 'iPhone';
    if (Platform.isWindows) return 'Windows 电脑';
    if (Platform.isMacOS) return 'Mac';
    return 'Linux 电脑';
  }

  Future<void> _save() async {
    final store = ref.read(syncStoreProvider);
    await store.saveEndpoint(
      baseUrl: _urlController.text,
      token: _tokenController.text,
    );
    await store.saveDeviceName(_deviceController.text);
    final config = await store.load();
    _urlController.text = config.baseUrl;
    if (!mounted) return;
    ref.read(syncControllerProvider.notifier).refresh();
  }

  Future<void> _test() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _testError = null;
      _serverStatus = null;
    });
    try {
      await _save();
      final status =
          await ref.read(syncControllerProvider.notifier).testConnection();
      if (!mounted) return;
      setState(() => _serverStatus = status);
    } catch (error) {
      if (!mounted) return;
      setState(() => _testError = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _syncNow() async {
    if (_busy) return;
    await _save();
    setState(() {
      _busy = true;
      _testError = null;
    });
    try {
      await ref.read(syncControllerProvider.notifier).syncNow();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('断开云同步？'),
        content: const Text(
          '只清除这台设备上的地址和同步码，本地任务不会受影响。\n\n'
          '云端的数据仍然保留，重新填回同样的地址和同步码就能接上。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('断开'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(syncStoreProvider).clearEndpoint();
    await _load();
    if (!mounted) return;
    await ref.read(syncControllerProvider.notifier).refresh();
    if (!mounted) return;
    setState(() {
      _serverStatus = null;
      _testError = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = ref.watch(syncControllerProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('云同步')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              children: [
                _StatusCard(state: state),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('服务地址', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _urlController,
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          decoration: const InputDecoration(
                            hintText: 'https://sync.example.com',
                            helperText: '自己部署的同步服务地址，不用带结尾的斜杠',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text('同步码', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _tokenController,
                          obscureText: !_showToken,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: InputDecoration(
                            hintText: '服务端签发的访问码',
                            helperText: '手机和电脑填同一个同步码，才会同步到同一份数据',
                            border: const OutlineInputBorder(),
                            suffixIcon: IconButton(
                              icon: Icon(
                                _showToken
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                              ),
                              onPressed: () =>
                                  setState(() => _showToken = !_showToken),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text('设备名称', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _deviceController,
                          decoration: const InputDecoration(
                            hintText: '给这台设备起个名字',
                            helperText: '只用来在同步状态里区分是哪台设备',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              onPressed: _busy ? null : _test,
                              icon: const Icon(Icons.wifi_tethering),
                              label: const Text('保存并测试'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _busy || !state.configured
                                  ? null
                                  : _syncNow,
                              icon: const Icon(Icons.sync),
                              label: const Text('立即同步'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (_testError != null) ...[
                          const SizedBox(height: 8),
                          _Notice(
                            icon: Icons.error_outline,
                            color: theme.colorScheme.error,
                            text: _testError!,
                          ),
                        ],
                        if (_serverStatus != null) ...[
                          const SizedBox(height: 8),
                          _Notice(
                            icon: Icons.cloud_done_outlined,
                            color: theme.colorScheme.primary,
                            text: '连接正常：云端有 ${_serverStatus!.records} 条记录、'
                                '${_serverStatus!.devices} 台设备',
                          ),
                        ],
                        const SizedBox(height: 12),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('工作原理', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 8),
                        Text(
                          '数据仍然存在本机，云端只是另一份副本。'
                          '每次改动后会自动把变化推上去，打开 App 或手动同步时再把云端的拉下来。\n\n'
                          '两端同时改了同一条任务时，以最后修改的那一次为准。',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            height: 1.6,
                          ),
                        ),
                        if (state.configured) ...[
                          const SizedBox(height: 16),
                          TextButton.icon(
                            onPressed: _busy ? null : _disconnect,
                            icon: const Icon(Icons.link_off),
                            label: const Text('断开云同步'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

/// 顶部状态卡：待上传条数、上次同步时间、最近一条提示。
class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.state});

  final SyncState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final (String title, String subtitle, IconData icon, Color color) = switch (state) {
      SyncState(configured: false) => (
          '还没有连接',
          '填好下面的地址和同步码，就能在手机和电脑之间同步',
          Icons.cloud_off_outlined,
          scheme.onSurfaceVariant,
        ),
      SyncState(syncing: true) => (
          '正在同步…',
          '正在核对两边的数据',
          Icons.cloud_sync_outlined,
          scheme.primary,
        ),
      SyncState(error: final error?) => (
          '同步失败',
          error,
          Icons.error_outline,
          scheme.error,
        ),
      SyncState(pending: final pending) when pending > 0 => (
          '$pending 条待上传',
          _lastSyncedLabel(state.lastSyncedAt),
          Icons.cloud_upload_outlined,
          scheme.primary,
        ),
      _ => (
          '已连接',
          state.message ?? _lastSyncedLabel(state.lastSyncedAt),
          Icons.cloud_done_outlined,
          scheme.primary,
        ),
    };

    return Card(
      color: color.withValues(alpha: 0.08),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(color: color),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.5,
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

  static String _lastSyncedLabel(DateTime? time) {
    if (time == null) return '还没有同步过';
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return '刚刚同步';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前同步';
    if (diff.inDays < 1) return '${diff.inHours} 小时前同步';
    if (diff.inDays < 30) return '${diff.inDays} 天前同步';
    return '很久没有同步了';
  }
}

/// 一行带图标的提示。
class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.color,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(color: color, height: 1.5),
          ),
        ),
      ],
    );
  }
}
