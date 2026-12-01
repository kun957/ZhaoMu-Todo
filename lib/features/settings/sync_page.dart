import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/sync_client.dart';
import '../../data/sync_controller.dart';
import '../../data/sync_pair.dart';
import '../../data/sync_store.dart';
import 'sync_pair_page.dart';
import 'sync_scan_page.dart';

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

  /// 新用户：让服务端开一个空间，把返回的同步码直接存好。
  ///
  /// 地址优先用输入框里的，其次是内置默认地址。两边都没有就提示先填地址 ——
  /// 这一步说明「普通用户不需要知道服务地址」的前提是开发者把常量填了。
  Future<void> _createSpace() async {
    if (_busy) return;
    final typed = _urlController.text.trim();
    final baseUrl = SyncStore.normalizeBaseUrl(
      typed.isEmpty ? kDefaultSyncBaseUrl : typed,
    );
    if (baseUrl.isEmpty) {
      setState(() => _testError = '请先填写服务地址');
      return;
    }

    setState(() {
      _busy = true;
      _testError = null;
      _serverStatus = null;
    });
    SyncClient? client;
    try {
      client = SyncClient(baseUrl: baseUrl, token: '');
      final created = await client.createSpace(name: '我的待办');
      _urlController.text = baseUrl;
      _tokenController.text = created.token;
      await _save();
      if (!mounted) return;
      await _test();
    } catch (error) {
      if (!mounted) return;
      setState(() => _testError = '$error');
    } finally {
      client?.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 第二台设备：扫另一台设备的二维码，用配对码换同步码。
  Future<void> _scanToJoin() async {
    if (_busy) return;
    final payload = await Navigator.of(context).push<PairPayload>(
      MaterialPageRoute<PairPayload>(builder: (_) => const SyncScanPage()),
    );
    if (payload == null || !mounted) return;

    setState(() {
      _busy = true;
      _testError = null;
      _serverStatus = null;
    });
    try {
      final claimed = await SyncClient.claimPairCode(
        baseUrl: payload.baseUrl,
        code: payload.code,
      );
      _urlController.text = payload.baseUrl;
      _tokenController.text = claimed.token;
      await _save();
      if (!mounted) return;
      await _test();
    } catch (error) {
      if (!mounted) return;
      setState(() => _testError = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 已配置的设备：显示二维码给另一台设备扫。
  void _showPairCode() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SyncPairPage()),
    );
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
                if (!state.configured) ...[
                  const SizedBox(height: 16),
                  _OnboardingCard(
                    canScan: !kIsWeb && (Platform.isAndroid || Platform.isIOS),
                    busy: _busy,
                    onCreate: _createSpace,
                    onScan: _scanToJoin,
                  ),
                ],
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
                        if (state.configured) ...[
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : _showPairCode,
                            icon: const Icon(Icons.qr_code_2),
                            label: const Text('显示配对二维码'),
                          ),
                        ],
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

/// 未配置时的引导卡：新用户建空间、老用户扫码加入、或者直接手填。
///
/// 这一段是「普通用户能不能自己把云同步跑起来」的关键 —— 以前他们卡在
/// 「同步码从哪来」，现在点一下按钮就有了。
class _OnboardingCard extends StatelessWidget {
  const _OnboardingCard({
    required this.canScan,
    required this.busy,
    required this.onCreate,
    required this.onScan,
  });

  /// 桌面端没有相机，扫码按钮直接不出现。
  final bool canScan;
  final bool busy;
  final VoidCallback onCreate;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('第一次使用', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Text(
              '新用户点第一个按钮，会自动开通一个同步空间并填好同步码；'
              '已经有一台设备在同步的，用第二个按钮把它接过来。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.6,
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: busy ? null : onCreate,
                icon: const Icon(Icons.add_circle_outline),
                label: const Text('创建新的同步空间'),
              ),
            ),
            if (canScan) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: busy ? null : onScan,
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('扫码加入已有的空间'),
                ),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                const Expanded(child: Divider()),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    '已有同步码',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const Expanded(child: Divider()),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '在下面直接填服务地址和同步码。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
