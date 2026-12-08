import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/official_server.dart';
import '../../core/theme_controller.dart';
import '../../data/attachment_blob_client.dart';
import '../../data/attachment_sync.dart';
import '../../data/database.dart' show AttachmentUpload;
import '../../data/space.dart';
import '../../data/space_store.dart';
import '../../data/sync_client.dart';
import '../../data/sync_controller.dart';
import '../../data/sync_pair.dart';
import '../../data/sync_store.dart';
import '../tasks/task_providers.dart';
import 'account_page.dart';
import 'account_security_page.dart';
import 'purchase_page.dart';
import 'sync_pair_page.dart';
import 'sync_scan_page.dart';
import 'webdav_page.dart';

/// 云同步设置页。
///
/// 给用户看的只有一件事：**登录账号**。登录同一个账号就是同一份待办，
/// 不需要知道同步码、设备名、服务地址这些词 —— 它们只在部署和排查时有用，
/// 所以全部收进底部的「连接设置」折叠区：老用户和自建服务的人仍然找得到，
/// 普通用户不会在主路径上撞见。
///
/// 三个状态各说一句话：
/// 没连上 → 登录 / 注册；已登录 → 账号和同步状态；旧连接 → 引导绑账号。
class SyncPage extends ConsumerStatefulWidget {
  const SyncPage({super.key});

  @override
  ConsumerState<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends ConsumerState<SyncPage> {
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _tokenController = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  bool _showToken = false;

  /// 已登录的账号名；空串表示这台设备是手填同步码连上的。
  String _accountName = '';

  /// 测试连接的结果，成功时只报云端有多少条记录。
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
    super.dispose();
  }

  Future<void> _load() async {
    final store = ref.read(syncStoreProvider);
    final config = await store.load();
    _urlController.text = config.baseUrl;
    _tokenController.text = config.token;
    _accountName = config.accountName;
    if (!mounted) return;
    setState(() => _loading = false);
  }

  /// 保存「连接设置」里手填的地址和同步码。
  ///
  /// 已登录时只更新地址，**绝不动 token**：那份 token 是账号登录换来的，
  /// 覆盖成空串等于把用户退出登录了。
  Future<void> _saveManual() async {
    final store = ref.read(syncStoreProvider);
    final config = await store.load();
    final typedToken = _tokenController.text.trim();
    await store.saveEndpoint(
      baseUrl: _urlController.text,
      token: typedToken.isEmpty ? config.token : typedToken,
    );
    // 设备名只在服务端的设备列表里出现，用户不用管：第一次连上时自动取一个。
    if (config.deviceName.trim().isEmpty) {
      await store.saveDeviceName(defaultDeviceName());
    }
    final saved = await store.load();
    _urlController.text = saved.baseUrl;
    _tokenController.text = saved.token;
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
      await _saveManual();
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
    final hasAccount = _accountName.trim().isNotEmpty;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(hasAccount ? '退出登录？' : '断开连接？'),
        content: Text(
          hasAccount
              ? '这台设备会退出登录，本机任务和专注记录都还在。\n\n'
                  '云端数据也还在，换设备重新登录同一个账号就能接上。'
              : '这台设备不再和云端同步，本机已经记下的内容不会变。\n\n'
                  '以后想同步，重新登录账号就行。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(hasAccount ? '退出登录' : '断开'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    // 已登录的话顺手把这枚 token 吊销掉。别的设备各有各的 token，
    // 不受影响；吊销失败也不该拦住本地退出。
    if (hasAccount) {
      final config = await ref.read(syncStoreProvider).load();
      final client = SyncClient(baseUrl: config.baseUrl, token: config.token);
      try {
        await client.logout();
      } catch (_) {
        // 网络不通也继续：本地清掉之后，这枚 token 下次登录时会被轮换掉。
      } finally {
        client.close();
      }
    }

    await ref.read(syncStoreProvider).clearEndpoint();
    // 退出登录 = 回到本机空间。账号的数据完整留在它自己的空间里，
    // 下次登录同一个账号会原样接上 —— 不是删数据，只是换回了自己的抽屉。
    await ref.read(activeSpaceProvider.notifier).switchToLocal();
    // 本机空间若还记着上次用过的「网盘同步」，切过去会直接落到网盘通道上。
    // 退出登录应该回到干净的本地空间，同步方式复位成官方（凭据仍留着）。
    await ref.read(syncStoreProvider).saveMode(SyncMode.server);
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    await ref.read(syncControllerProvider.notifier).refresh();
    if (!mounted) return;
    setState(() {
      _serverStatus = null;
      _testError = null;
    });
  }

  /// 打开登录 / 注册 / 绑定页面。
  ///
  /// 成功后重读配置：账号页写的是 SharedPreferences，本页的输入框和
  /// 状态卡都要跟着刷新。
  Future<void> _openAccount({AccountMode mode = AccountMode.login}) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => AccountPage(
          mode: mode,
          baseUrl: _urlController.text,
        ),
      ),
    );
    if (changed != true || !mounted) return;
    await _load();
    if (!mounted) return;
    await ref.read(syncControllerProvider.notifier).refresh();
    // 登录成功后账号名已经有了，界面直接进「已登录」形态；
    // 不在这里顺手测一次连接 —— 那会在登录成功后再打一次网，且失败时
    // 错误提示没有地方显示（主界面已经不渲染测试结果了）。
  }

  /// 第二台设备：扫另一台设备的二维码，用配对码换这枚设备自己的 token。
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
      // 一设备一 token：服务端会把新 token 记在这台设备名下。
      final config = await ref.read(syncStoreProvider).load();
      final claimed = await SyncClient.claimPairCode(
        baseUrl: payload.baseUrl,
        code: payload.code,
        deviceId: config.deviceId,
        deviceName: config.deviceName.trim().isEmpty
            ? defaultDeviceName()
            : config.deviceName.trim(),
      );
      _urlController.text = payload.baseUrl;
      _tokenController.text = claimed.token;
      await _saveManual();

      // 顺带问一句这个空间绑没绑账号：绑了就把账号名也记下来，
      // 界面直接显示「已登录」，没绑就保留「绑定账号」的入口。
      final probe = SyncClient(baseUrl: payload.baseUrl, token: claimed.token);
      try {
        final info = await probe.me();
        if (info.username.isNotEmpty) {
          await ref.read(syncStoreProvider).saveAccountName(info.username);
        }
      } catch (_) {
        // 探测失败不影响加入：同步照样能跑。
      } finally {
        probe.close();
      }

      if (!mounted) return;
      await _load();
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

  /// 打开账号安全页：邮箱、改密码、退出登录、注销账号都在那边。
  Future<void> _openSecurity() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const AccountSecurityPage()),
    );
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    await ref.read(syncControllerProvider.notifier).refresh();
  }

  /// 打开「开通专业版」页：扫码付款 / 兑换码都在那里。
  Future<void> _openRedeem() async {
    if (_busy) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const PurchasePage()),
    );
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    await ref.read(syncControllerProvider.notifier).refresh();
  }

  /// 打开「用我的网盘」页。
  ///
  /// 回来后整页重读配置：那边可能已经把同步方式切到网盘（或切回来），
  /// 输入框和状态卡都要跟着换。
  Future<void> _openWebDav() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const WebDavPage()),
    );
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    await ref.read(syncControllerProvider.notifier).refresh();
  }

  /// 断开网盘同步：清网盘参数，同步方式回到官方。
  ///
  /// 官方那边的地址 / 同步码不动 —— 用户多半是「试一下网盘，不行再切回去」。
  Future<void> _disconnectWebDav() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('断开网盘同步？'),
        content: const Text(
          '这台设备不再往网盘写数据，本机任务和专注记录都还在。\n\n'
          '网盘上已经传上去的文件不会删。',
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
    if (ok != true || !mounted) return;
    await ref.read(syncStoreProvider).clearWebDav();
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    await ref.read(syncControllerProvider.notifier).refresh();
  }

  /// 切换同步通道：官方服务器 ⇄ 我的网盘。
  ///
  /// 所有入口都走这里，保证「先拉全 → 再切 → 再首推」只有一份实现。
  /// 真正的迁移在 [SyncController.switchChannel] 里做。
  Future<void> _switchChannel({SyncMode? to}) async {
    if (_busy) return;
    final state = ref.read(syncControllerProvider);
    final target =
        to ?? (state.isWebDav ? SyncMode.server : SyncMode.webdav);
    if (target == state.mode) return;

    final config = await ref.read(syncStoreProvider).load();
    if (!mounted) return;
    // 目标通道还没配置：先去对应的页面把它配好，那边保存后会自己切。
    if (target == SyncMode.webdav && !config.webdavConfigured) {
      await _openWebDav();
      return;
    }
    if (target == SyncMode.server && !config.serverConfigured) {
      await _openAccount();
      return;
    }

    final label = target == SyncMode.webdav ? '我的网盘' : '官方服务器';
    final content = target == SyncMode.webdav
        ? '切过去之前，会先把服务器上的数据完整同步一遍，再把整份数据写进网盘。\n\n'
            '服务器那份会保留，但从现在起不再更新，不能当备份用。'
        : '切过去之前，会先把网盘上的数据完整同步一遍，再把整份数据写进服务器。\n\n'
            '网盘那份会保留，但从现在起不再更新。';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('改用$label同步？'),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('切换'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() {
      _busy = true;
      _testError = null;
    });
    try {
      final switched =
          await ref.read(syncControllerProvider.notifier).switchChannel(target);
      if (!mounted) return;
      if (!switched) {
        final error = ref.read(syncControllerProvider).error;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error ?? '切换没完成，请检查网络后再试')),
        );
      }
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 从网盘切回官方同步。账号配置还在，切回来就能直接接着用。
  Future<void> _switchToServer() => _switchChannel(to: SyncMode.server);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = ref.watch(syncControllerProvider);
    final hasAccount = _accountName.trim().isNotEmpty;
    final canScan = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
    // 空间列表同步读 prefs，数量很少（本机 + 登录过的账号），不用异步。
    final spaces = SpaceStore(ref.watch(sharedPreferencesProvider)).loadAll();
    final activeSpace = ref.watch(activeSpaceProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('云同步')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
              children: [
                if (!state.configured)
                  _ConnectCard(
                    busy: _busy,
                    onLogin: () => _openAccount(),
                    onRegister: () => _openAccount(mode: AccountMode.register),
                    onWebDav: _openWebDav,
                  )
                else if (state.isWebDav) ...[
                  _StatusBar(state: state),
                  const SizedBox(height: 14),
                  _WebDavCard(
                    state: state,
                    accountName: _accountName,
                    busy: _busy,
                    onSync: _syncNow,
                    onManage: _openWebDav,
                    onSwitchToServer: _switchToServer,
                    onDisconnect: _disconnectWebDav,
                  ),
                  const SizedBox(height: 14),
                  const _ImageSyncCard(),
                ] else ...[
                  _StatusBar(state: state),
                  const SizedBox(height: 14),
                  if (hasAccount)
                    _AccountCard(
                      username: _accountName,
                      syncing: state.syncing,
                      pending: state.pending,
                      busy: _busy,
                      subscription: state.subscription,
                      onSync: _syncNow,
                      onSecurity: _openSecurity,
                      onLogout: _disconnect,
                      onRedeem: _openRedeem,
                      onSwitchChannel: () => _switchChannel(to: SyncMode.webdav),
                    )
                  else
                    _BindCard(
                      busy: _busy,
                      onBind: () => _openAccount(mode: AccountMode.bind),
                      onDisconnect: _disconnect,
                    ),
                  const SizedBox(height: 14),
                  const _ImageSyncCard(),
                ],
                if (spaces.length > 1) ...[
                  const SizedBox(height: 14),
                  _SpaceCard(spaces: spaces, active: activeSpace),
                ],
                const SizedBox(height: 14),
                _connectionCard(
                  theme,
                  configured: state.configured,
                  hasAccount: hasAccount,
                  canScan: canScan,
                  webDav: state.isWebDav,
                  onSwitchToServer: _switchToServer,
                  onOpenWebDav: _openWebDav,
                ),
                const SizedBox(height: 16),
                _footnote(theme),
              ],
            ),
    );
  }

  /// 部署与排查用的连接设置。默认收起，主路径上不出现。
  Widget _connectionCard(
    ThemeData theme, {
    required bool configured,
    required bool hasAccount,
    required bool canScan,
    required bool webDav,
    required VoidCallback onSwitchToServer,
    required VoidCallback onOpenWebDav,
  }) {
    final scheme = theme.colorScheme;
    final url = _urlController.text.trim();

    return _cardSurface(
      scheme,
      Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          tilePadding: const EdgeInsets.fromLTRB(18, 4, 12, 4),
          childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          title: Text(
            '连接设置',
            style: theme.textTheme.titleMedium?.copyWith(fontSize: 15),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              webDav
                  ? '当前用你自己的网盘同步'
                  : hasAccount
                      ? '这台设备连着的同步服务'
                      : configured
                          ? '地址和同步码在这里改'
                          : '自己部署的同步服务：手动填地址和同步码',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          children: [
            if (webDav) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '同步方式：我的网盘（WebDAV）',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.6,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: _busy ? null : onOpenWebDav,
                  child: const Text('打开网盘设置'),
                ),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: _busy ? null : onSwitchToServer,
                child: const Text('切回账号同步'),
              ),
            ] else ...[
              if (hasAccount)
                Align(
                  alignment: Alignment.centerLeft,
                  child: SelectableText(
                    // 官方那台不报 URL：用户看到的应该是「官方服务器」，
                    // 而不是一串他不需要记住的域名。
                    url.isEmpty
                        ? '还没有填写'
                        : (isOfficialServer(url) ? '官方服务器' : url),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.6,
                    ),
                  ),
                )
              else ...[
                TextField(
                  controller: _urlController,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: '服务地址',
                    hintText: 'https://你的服务地址',
                    helperText: '自己部署的同步服务，不用带结尾的斜杠',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _tokenController,
                  obscureText: !_showToken,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: '同步码',
                    hintText: '老版本剩下的那串连接码',
                    helperText: '只在没有账号时用；有账号就直接登录',
                    border: const OutlineInputBorder(),
                    suffix: TextButton(
                      onPressed: () => setState(() => _showToken = !_showToken),
                      child: Text(
                        _showToken ? '隐藏' : '显示',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonal(
                    onPressed: _busy ? null : _test,
                    child: const Text('保存并测试'),
                  ),
                ),
                if (_testError != null) ...[
                  const SizedBox(height: 12),
                  _Notice(color: scheme.error, text: _testError!),
                ],
                if (_serverStatus != null) ...[
                  const SizedBox(height: 12),
                  _Notice(
                    color: scheme.primary,
                    text: '连接成功，云端已有 ${_serverStatus!.records} 条记录',
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (canScan)
                      TextButton(
                        onPressed: _busy ? null : _scanToJoin,
                        child: const Text('扫码接手另一台设备'),
                      ),
                    if (configured)
                      TextButton(
                        onPressed: _busy ? null : _showPairCode,
                        child: const Text('显示配对二维码'),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _busy ? null : onOpenWebDav,
                  child: const Text('改用我自己的网盘'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 页脚：一句「数据还在本机」，压住用户对云的顾虑。
  Widget _footnote(ThemeData theme) {
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Text(
        '任务始终存在这台设备上。云同步只是让另一台设备也能看到同一份；'
        '没网、退出登录都不会影响已经记下的内容。',
        style: theme.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
          height: 1.6,
        ),
      ),
    );
  }
}

/// 卡片外观：无投影、20 圆角、一条极淡的边。
///
/// 用 [Material] 而不是 [Container]：ListTile 的水波纹画在最近的 Material
/// 上，外面套一层带底色的 BoxDecoration 会把波纹和背景一起盖掉。
Widget _cardSurface(
  ColorScheme scheme,
  Widget child, {
  Color? color,
  double radius = 20,
  EdgeInsetsGeometry? padding,
}) {
  final borderRadius = BorderRadius.circular(radius);
  return Material(
    color: color ?? scheme.surface,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: borderRadius,
      side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
    ),
    child: padding == null ? child : Padding(padding: padding, child: child),
  );
}

/// 同步状态：一条轻量的状态条，只在已连接时出现。
class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.state});

  final SyncState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final (String title, String subtitle, Color color) = switch (state) {
      SyncState(configured: false) => (
          '还没有连接',
          '登录账号就能开始同步',
          scheme.onSurfaceVariant,
        ),
      // 刚注册（或到期很久）的账号：从没开通过，说「已同步」会让人误会。
      SyncState(subscription: final sub?)
          when sub.isExpired && sub.expiresAt == null =>
        (
          '账号还没开通',
          '开通后手机和电脑才能同步，本地功能不受影响',
          scheme.onSurfaceVariant,
        ),
      SyncState(syncing: true) => (
          '正在同步…',
          '正在核对两边的数据',
          scheme.primary,
        ),
      SyncState(error: final error?) => (
          '同步没成功',
          error,
          scheme.error,
        ),
      SyncState(pending: final pending) when pending > 0 => (
          '$pending 条改动等待上传',
          _whenLabel(state.lastSyncedAt),
          scheme.primary,
        ),
      SyncState(subscription: final sub?) when sub.isPermanent => (
          '专业版 · 永久',
          '这台设备可以一直同步',
          scheme.primary,
        ),
      _ => (
          state.lastSyncedAt == null ? '连接正常' : '已同步',
          state.message ?? _whenLabel(state.lastSyncedAt),
          scheme.primary,
        ),
    };

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withValues(alpha: 0.16)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // 一条竖色条代替图标：状态还是能一眼分开，但没有多余的图形。
          Container(
            width: 3,
            height: 30,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: color,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color:
                        state.error == null ? scheme.onSurfaceVariant : color,
                    height: 1.45,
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

/// 已登录：账号本身 + 三件事（同步、账号安全、退出登录）。
class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.username,
    required this.syncing,
    required this.pending,
    required this.busy,
    required this.subscription,
    required this.onSync,
    required this.onSecurity,
    required this.onLogout,
    required this.onRedeem,
    required this.onSwitchChannel,
  });

  final String username;
  final bool syncing;
  final int pending;
  final bool busy;

  /// 专业版状态。null = 服务端是老部署，没这个概念，整块不显示。
  final SyncSubscription? subscription;

  final VoidCallback onSync;
  final VoidCallback onSecurity;
  final VoidCallback onLogout;
  final VoidCallback onRedeem;

  /// 改成用网盘同步。账号本身不动，只换数据往哪儿送。
  final VoidCallback onSwitchChannel;

  /// 账号卡副标题：有订阅信息就说明专业版状态，否则退回通用文案。
  String get _subtitle {
    final sub = subscription;
    if (sub == null) return '已登录 · 手机和电脑共用一份待办';
    if (sub.isPermanent) return '专业版 · 永久';
    if (sub.isActive) return '专业版 · 有效期至 ${sub.expiryDateText ?? '—'}';
    if (sub.inGrace) return '已到期 · 还能读，续费后才能继续上传';
    // expiresAt == null：从来没开通过，别写成「已到期」吓人。
    if (sub.expiresAt == null) return '账号还没开通 · 开通后手机和电脑才能同步';
    return '已到期 · 数据仍可下载';
  }

  /// 快到期、已经到期时副标题上色，别让人漏看。未开通不算错误，不上色。
  Color? _subtitleColor(ColorScheme scheme) {
    final sub = subscription;
    if (sub == null) return null;
    if (sub.isPermanent) return null;
    if (sub.isActive) return sub.expiringSoon ? scheme.error : null;
    if (sub.expiresAt == null) return null;
    return scheme.error;
  }

  /// 「开通专业版 / 续费」那一行的说明，按当前状态换话术。
  String get _actionSubtitle {
    final sub = subscription;
    if (sub == null) return '扫码开通专业版，或用朋友给的兑换码';
    if (sub.isPermanent) return '已经是永久，再兑换不会叠加';
    if (sub.isActive) return '到期前续费，有效期顺延';
    if (sub.expiresAt == null) return '扫码开通专业版，或用朋友给的兑换码';
    return '续费后继续同步，已有的数据不会丢';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final initial =
        username.isEmpty ? '?' : username.substring(0, 1).toUpperCase();
    final syncSubtitle = syncing
        ? '正在同步…'
        : pending > 0
            ? '$pending 条改动等待上传'
            : '把两边的改动对齐';

    return _cardSurface(
      scheme,
      Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        scheme.primary,
                        Color.lerp(scheme.primary, Colors.black, 0.22)!,
                      ],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: scheme.primary.withValues(alpha: 0.24),
                        blurRadius: 14,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  child: Text(
                    initial,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        username,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontSize: 17,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: _subtitleColor(scheme),
                        ),
                      ),
                    ],
                  ),
                ),
                if (subscription != null) ...[
                  const SizedBox(width: 10),
                  _PlanBadge(subscription: subscription!),
                ],
              ],
            ),
          ),
          Divider(
            height: 1,
            indent: 18,
            endIndent: 18,
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
          _ActionTile(
            title: '立即同步',
            subtitle: syncSubtitle,
            onTap: busy ? null : onSync,
            busy: busy,
          ),
          Divider(
            height: 1,
            indent: 18,
            endIndent: 18,
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
          // 账号和数据放哪儿是两件事：账号决定用哪个抽屉，这一行决定抽屉
          // 的数据推到服务器还是网盘。切换会先拉全再切，不是简单改个开关。
          _ActionTile(
            title: '数据去向',
            subtitle: '官方服务器 · 点这里改用我的网盘',
            onTap: busy ? null : onSwitchChannel,
          ),
          Divider(
            height: 1,
            indent: 18,
            endIndent: 18,
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
          // 只有服务端带订阅信息时才出现这一行：连老部署的人看不到，
          // 也就不会去点一个不存在的入口。
          if (subscription != null) ...[
            _ActionTile(
              title: (subscription?.isActive ?? false) ? '续费' : '开通专业版',
              subtitle: _actionSubtitle,
              onTap: busy ? null : onRedeem,
            ),
            Divider(
              height: 1,
              indent: 18,
              endIndent: 18,
              color: scheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ],
          _ActionTile(
            title: '账号安全',
            subtitle: '邮箱、密码、注销账号',
            onTap: busy ? null : onSecurity,
          ),
          Divider(
            height: 1,
            indent: 18,
            endIndent: 18,
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
          _ActionTile(
            title: '退出登录',
            subtitle: '只清这台设备，任务不受影响',
            color: scheme.error,
            onTap: busy ? null : onLogout,
          ),
        ],
      ),
    );
  }
}

/// 账号卡右侧的专业版徽章。
///
/// 四种样子：永久 / 正常（主色）/ 快到期（错误色）/ 未开通或已到期（灰）。
class _PlanBadge extends StatelessWidget {
  const _PlanBadge({required this.subscription});

  final SyncSubscription subscription;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final String label;
    final Color color;
    if (subscription.isPermanent) {
      label = '永久';
      color = scheme.primary;
    } else if (subscription.isActive) {
      // 快到期时徽章位置太窄，只给短日期（03-03 到期），完整日期在副标题里。
      label = subscription.expiringSoon
          ? '${subscription.expiryShortText ?? '即将'} 到期'
          : '专业版';
      color = subscription.expiringSoon ? scheme.error : scheme.primary;
    } else if (subscription.inGrace) {
      label = '已到期';
      color = scheme.error;
    } else if (subscription.expiresAt == null) {
      label = '未开通';
      color = scheme.outline;
    } else {
      label = '已到期';
      color = scheme.outline;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

/// 账号卡里的一行操作。
class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.color,
    this.busy = false,
  });

  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final Color? color;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 18),
      title: Text(
        title,
        style: theme.textTheme.titleMedium?.copyWith(
          fontSize: 15,
          color: color,
        ),
      ),
      subtitle: Text(subtitle, style: theme.textTheme.bodySmall),
      trailing: busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : null,
      onTap: onTap,
    );
  }
}

/// 空间切换：本机空间 + 登录过的账号，各自是一份独立的数据。
///
/// 只有存在多个空间时才显示。切换会重建整棵数据树（换库），所以一定要
/// 先把「当前空间还有没上传的改动」说清楚。
class _SpaceCard extends ConsumerWidget {
  const _SpaceCard({required this.spaces, required this.active});

  final List<Space> spaces;
  final Space active;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _cardSurface(
      scheme,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 6),
            child: Text(
              '空间',
              style: theme.textTheme.titleMedium?.copyWith(fontSize: 15),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
            child: Text(
              '每个账号一份独立的数据和备份，切过去只看得到它自己的内容。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
          for (var i = 0; i < spaces.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                indent: 18,
                endIndent: 18,
                color: scheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 18),
              leading: Icon(
                spaceIcon(spaces[i]),
                color: spaces[i].id == active.id
                    ? scheme.primary
                    : scheme.onSurfaceVariant,
              ),
              title: Text(
                spaces[i].isLocal ? '本机空间' : spaces[i].label,
                style: theme.textTheme.titleMedium?.copyWith(fontSize: 15),
              ),
              subtitle: Text(
                spaces[i].isLocal
                    ? '不登录也能用，数据只在这台设备'
                    : '账号 ${spaces[i].accountName} 的独立空间',
                style: theme.textTheme.bodySmall,
              ),
              trailing: spaces[i].id == active.id
                  ? Icon(Icons.check_circle, size: 20, color: scheme.primary)
                  : const Icon(Icons.chevron_right),
              onTap: spaces[i].id == active.id
                  ? null
                  : () => _confirmSwitch(context, ref, spaces[i]),
            ),
          ],
        ],
      ),
    );
  }

  IconData spaceIcon(Space space) =>
      space.isLocal ? Icons.smartphone_outlined : Icons.person_outline;

  Future<void> _confirmSwitch(
    BuildContext context,
    WidgetRef ref,
    Space space,
  ) async {
    final pending = ref.read(syncControllerProvider).pending;
    final label = space.isLocal ? '本机空间' : '「${space.label}」';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('切换空间？'),
        content: Text(
          '切到$label后，看到的是它自己的任务、专注记录和备份；'
          '当前空间的数据不会丢，切回来还在。'
          '${pending > 0 ? '\n\n当前还有 $pending 条改动没上传，它们会留在这个空间，等回来再传。' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('切换'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(activeSpaceProvider.notifier).switchTo(space);
  }
}

/// 旧连接：用同步码连上的，引导绑定账号。
class _BindCard extends StatelessWidget {
  const _BindCard({
    required this.busy,
    required this.onBind,
    required this.onDisconnect,
  });

  final bool busy;
  final VoidCallback onBind;
  final VoidCallback onDisconnect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return _cardSurface(
      scheme,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '给这台设备绑一个账号',
            style: theme.textTheme.titleMedium?.copyWith(fontSize: 16),
          ),
          const SizedBox(height: 8),
          Text(
            '现在这台设备是用旧版同步码连上的。绑上账号以后，换手机、重装 App '
            '只要登录就行，也不怕那串码丢了找不回来。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton(
                onPressed: busy ? null : onBind,
                child: const Text('绑定账号'),
              ),
              TextButton(
                onPressed: busy ? null : onDisconnect,
                child: const Text('断开连接'),
              ),
            ],
          ),
        ],
      ),
      padding: const EdgeInsets.all(18),
    );
  }
}

/// 未连接时的主卡：登录 / 注册，或者改用自己网盘。
class _ConnectCard extends StatelessWidget {
  const _ConnectCard({
    required this.busy,
    required this.onLogin,
    required this.onRegister,
    required this.onWebDav,
  });

  final bool busy;
  final VoidCallback onLogin;
  final VoidCallback onRegister;
  final VoidCallback onWebDav;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Material(
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
      ),
      child: Ink(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              scheme.primaryContainer.withValues(alpha: 0.85),
              scheme.surface,
            ],
          ),
          border: Border.all(color: scheme.primary.withValues(alpha: 0.14)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 28, 22, 20),
          child: Column(
            children: [
              Text(
                '手机和电脑，共用一份待办',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(fontSize: 18),
              ),
              const SizedBox(height: 8),
              Text(
                '登录同一个账号就行：换手机、重装 App，再登录一次，'
                '任务和专注记录都还在。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.7,
                ),
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: busy ? null : onLogin,
                  child: const Text('登录账号'),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: busy ? null : onRegister,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: scheme.primary,
                    side: BorderSide(
                      color: scheme.primary.withValues(alpha: 0.35),
                    ),
                  ),
                  child: const Text('注册新账号'),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '第一次用？注册一个账号就等于开通一份同步空间。',
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 18),
              Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 14),
              // 第二条路：不登录、也不部署服务器，把数据存进用户自己的网盘。
              // 放在主按钮下面是刻意的 —— 大多数人还是走登录，网盘是备选。
              Text(
                '不想用账号？把待办存进你自己的网盘也行。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 6),
              TextButton.icon(
                onPressed: busy ? null : onWebDav,
                icon: const Icon(Icons.cloud_outlined, size: 18),
                label: const Text('用我的网盘（WebDAV）'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 网盘模式下的主卡：网盘连接本身 + 三件事（同步、设置、断开）。
///
/// 和账号卡刻意长得像：用户不需要知道「这次走的是哪套协议」，只需要
/// 「能同步、能改设置、能停」。
class _WebDavCard extends StatelessWidget {
  const _WebDavCard({
    required this.state,
    required this.accountName,
    required this.busy,
    required this.onSync,
    required this.onManage,
    required this.onSwitchToServer,
    required this.onDisconnect,
  });

  final SyncState state;

  /// 登录着的账号名。空串表示这是一台没登录、只用网盘的设备。
  ///
  /// 网盘模式下也把账号名显示出来：不然切到网盘之后账号像「消失」了，
  /// 用户会以为自己被退出登录了。
  final String accountName;
  final bool busy;
  final VoidCallback onSync;
  final VoidCallback onManage;
  final VoidCallback onSwitchToServer;
  final VoidCallback onDisconnect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final syncing = state.syncing;
    final subtitle = syncing
        ? '正在同步…'
        : state.pending > 0
            ? '${state.pending} 条改动等待上传'
            : '把两边的改动对齐';

    return _cardSurface(
      scheme,
      Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: scheme.primaryContainer,
                  ),
                  child: Icon(
                    Icons.cloud_outlined,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '我的网盘',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontSize: 17,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        accountName.trim().isEmpty
                            ? '数据存在你自己的网盘里 · 手机和电脑共用一份'
                            : '账号 $accountName · 数据存在你自己的网盘里',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(
            height: 1,
            indent: 18,
            endIndent: 18,
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
          _ActionTile(
            title: '立即同步',
            subtitle: subtitle,
            onTap: busy ? null : onSync,
            busy: busy,
          ),
          Divider(
            height: 1,
            indent: 18,
            endIndent: 18,
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
          _ActionTile(
            title: '网盘设置',
            subtitle: '地址、账号、目录',
            onTap: busy ? null : onManage,
          ),
          Divider(
            height: 1,
            indent: 18,
            endIndent: 18,
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
          _ActionTile(
            title: '改用官方服务器',
            subtitle: '数据不再写进网盘，网盘里的文件会保留',
            onTap: busy ? null : onSwitchToServer,
          ),
          Divider(
            height: 1,
            indent: 18,
            endIndent: 18,
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
          _ActionTile(
            title: '断开网盘同步',
            subtitle: '只清这台设备，任务不受影响',
            color: scheme.error,
            onTap: busy ? null : onDisconnect,
          ),
        ],
      ),
    );
  }
}

/// 一行带颜色的提示文字（不用图标，靠颜色和缩进区分）。
class _Notice extends StatelessWidget {
  const _Notice({required this.color, required this.text});

  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 3,
          height: 16,
          margin: const EdgeInsets.only(top: 2),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style:
                theme.textTheme.bodySmall?.copyWith(color: color, height: 1.5),
          ),
        ),
      ],
    );
  }
}

/// 「多久以前同步的」——只在用户能理解的时间尺度上说。
String _whenLabel(DateTime? time) {
  if (time == null) return '还没有同步过';
  final diff = DateTime.now().difference(time);
  if (diff.inMinutes < 1) return '刚刚同步';
  if (diff.inHours < 1) return '${diff.inMinutes} 分钟前同步';
  if (diff.inDays < 1) return '${diff.inHours} 小时前同步';
  if (diff.inDays < 30) return '${diff.inDays} 天前同步';
  return '很久没有同步了';
}

/// 「笔记图片」区块：上传进度 + 立即上传。
///
/// 只在「已连接」时出现。服务端不支持图片通道（老版本 Worker 没有 `/blob`
/// 路由）时显示一行说明，而不是报错 —— 那种情况下功能整块静默关闭。
class _ImageSyncCard extends ConsumerStatefulWidget {
  const _ImageSyncCard();

  @override
  ConsumerState<_ImageSyncCard> createState() => _ImageSyncCardState();
}

class _ImageSyncCardState extends ConsumerState<_ImageSyncCard> {
  BlobSupport _support = BlobSupport.unknown;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _probe();
  }

  Future<void> _probe() async {
    try {
      final config = await ref.read(syncStoreProvider).load();
      if (!config.configured) return;
      final support = await ref.read(attachmentSyncProvider).probe(config);
      if (mounted) setState(() => _support = support);
    } catch (_) {
      // 网络问题：保持 unknown，下次进页面再探。
      if (mounted) setState(() => _support = BlobSupport.unknown);
    }
  }

  Future<void> _uploadNow() async {
    setState(() => _busy = true);
    try {
      await ref.read(attachmentSyncProvider).uploadNow();
      await _probe();
    } catch (_) {
      // 具体原因已经写进队列行的 lastError，这里不弹窗。
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final queue =
        ref.watch(attachmentQueueProvider).valueOrNull ?? <AttachmentUpload>[];
    final pending = queue.length;
    final failed = queue.where((row) => row.attempts > 0).length;
    final bytes = queue.fold<int>(0, (sum, row) => sum + row.byteSize);

    if (_support == BlobSupport.unsupported) {
      return _cardSurface(
        scheme,
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child: Row(
            children: [
              Icon(
                Icons.image_not_supported_outlined,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '当前服务地址不支持图片同步（服务端版本较旧），'
                  '笔记图片仍保存在这台设备上。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 队列空只说明「没有排着队的」，不等于云端每一张都有 —— 历史上队列被
    // 清空过的那批图就是这样，界面却写着「已同步到云端」，会让人以为没事。
    final subtitle = pending == 0
        ? '没有待上传的图片'
        : '待上传 $pending 张 · ${_sizeText(bytes)}'
            '${failed > 0 ? ' · $failed 张等待重试' : ''}';

    return _cardSurface(
      scheme,
      ListTile(
        leading: Icon(Icons.image_outlined, color: scheme.primary),
        title: Text(
          '笔记图片',
          style: theme.textTheme.titleMedium?.copyWith(fontSize: 15),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        trailing: _busy
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : TextButton(
                // 队列空也要能点：这个按钮不只是「清队列」，还会扫一遍本地
                // 目录，把「本机有、云端没有」的图补上去 —— 正是这种情况
                // 队列里什么都没有，用户却需要它。
                onPressed: _uploadNow,
                child: const Text('立即上传'),
              ),
      ),
    );
  }

  static String _sizeText(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}
