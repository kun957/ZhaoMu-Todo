import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/space.dart';
import '../../data/sync_client.dart' show SyncApiException;
import '../../data/sync_controller.dart';
import '../../data/sync_store.dart';
import '../../data/webdav_sync.dart';
import '../tasks/task_providers.dart';

/// 「用我的网盘」：填网盘的 WebDAV 地址，App 把数据文件直接写进用户自己的
/// 网盘，不需要部署任何服务器。
///
/// 和官方账号同步是**二选一**：
/// * 官方：登录账号，服务端负责合并和订阅；
/// * 网盘：填地址和账号密码，App 自己合并。
///
/// 两边的配置各存一份，来回切换不用重新登录、也不用重新填密码。
class WebDavPage extends ConsumerStatefulWidget {
  const WebDavPage({super.key});

  @override
  ConsumerState<WebDavPage> createState() => _WebDavPageState();
}

class _WebDavPageState extends ConsumerState<WebDavPage> {
  final TextEditingController _url = TextEditingController();
  final TextEditingController _user = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _dir = TextEditingController(text: 'zhaomu');

  bool _showPassword = false;
  bool _insecure = false;

  /// 实际同步目录（根目录 + 空间子目录），显示给用户看数据落在哪。
  String _actualDir = '';
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _message;
  WebDavStatus? _status;
  WebDavLocalStats? _stats;

  /// 预填的默认地址。
  ///
  /// 坚果云是国内最常用的 WebDAV，直接填好省一步；用别的网盘（Nextcloud、
  /// 群晖、Alist）自己改掉即可，不是写死的。
  static const String _defaultUrl = 'https://dav.jianguoyun.com/dav/';

  @override
  void initState() {
    super.initState();
    _load();
    // 进页面顺手拉一次别的设备的改动（内部有 8 秒节流，来回切页面不会刷请求）。
    // 用户不需要「先点一下同步」才看到另一端的更新。
    Future<void>.microtask(
      () => ref.read(syncControllerProvider.notifier).syncOnResume(),
    );
  }

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _password.dispose();
    _dir.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final config = await ref.read(syncStoreProvider).load();
    _url.text = config.webdavUrl.isEmpty ? _defaultUrl : config.webdavUrl;
    _user.text = config.webdavUser;
    _password.text = config.webdavPassword;
    _dir.text = config.webdavDir.isEmpty ? 'zhaomu' : config.webdavDir;
    _insecure = config.webdavInsecure;
    final actualDir = config.webdavEndpoint?.syncDir ?? '';
    final stats = await ref.read(webDavSyncServiceProvider).localStats();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _stats = stats;
      _actualDir = actualDir;
    });
  }

  /// 重新统计当前空间的数据量。
  Future<void> _refreshStats() async {
    final stats = await ref.read(webDavSyncServiceProvider).localStats();
    if (mounted) setState(() => _stats = stats);
  }

  /// 把当前表单写进本地配置（不切换同步方式）。
  Future<void> _persist() async {
    final url = _url.text.trim();
    final user = _user.text.trim();
    final password = _password.text;
    if (url.isEmpty) throw const SyncApiException('先填网盘的 WebDAV 地址');
    if (user.isEmpty) throw const SyncApiException('先填网盘账号');
    if (password.isEmpty) throw const SyncApiException('先填网盘密码');

    await ref.read(syncStoreProvider).saveWebDav(
          url: url,
          user: user,
          password: password,
          dir: _dir.text,
          insecure: _insecure,
        );
  }

  Future<void> _test() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
      _status = null;
    });
    try {
      await _persist();
      final status =
          await ref.read(syncControllerProvider.notifier).testWebDavConnection();
      if (!mounted) return;
      setState(() => _status = status);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '$error');
    } finally {
      await _refreshStats();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _enable() async {
    if (_busy) return;
    final state = ref.read(syncControllerProvider);
    // 正在用官方账号同步：切过去就等于停用账号同步，先问一句。
    if (state.configured && !state.isWebDav) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('切换到网盘同步？'),
          content: const Text(
            '切之前会先把服务器上的数据完整同步一遍，再整份写进网盘。\n\n'
            '服务器那份会保留，但从现在起不再更新。账号本身不受影响，'
            '以后切回账号同步还能接着用。',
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
    }

    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await _persist();
      final store = ref.read(syncStoreProvider);
      final config = await store.load();
      // 设备名会写进网盘上的快照，另一台设备的设置页能看到「这台是谁」。
      if (config.deviceName.trim().isEmpty) {
        await store.saveDeviceName(defaultDeviceName());
      }
      final controller = ref.read(syncControllerProvider.notifier);
      // 关键：先对旧通道完整同步，再改 mode。顺序由 switchChannel 保证。
      final switched = await controller.switchChannel(SyncMode.webdav);
      if (!switched) {
        final error = ref.read(syncControllerProvider).error;
        throw SyncApiException(error ?? '切换没完成，请检查网络后再试');
      }

      final after = ref.read(syncControllerProvider);
      if (!mounted) return;
      if (after.error != null) {
        setState(() => _error = after.error);
      } else {
        setState(() => _message = after.message ?? '已连接');
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '$error');
    } finally {
      await _refreshStats();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _syncNow() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await ref.read(syncControllerProvider.notifier).syncNow();
      final after = ref.read(syncControllerProvider);
      if (!mounted) return;
      setState(() {
        _error = after.error;
        _message = after.error == null ? (after.message ?? '同步完成') : null;
      });
    } finally {
      await _refreshStats();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('断开网盘同步？'),
        content: const Text(
          '这台设备不再往网盘写数据，本机任务和专注记录都还在。\n\n'
          '网盘上已经传上去的文件也不会删，以后想接着用，重新填一次就能接上。',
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

    setState(() => _busy = true);
    try {
      await ref.read(syncStoreProvider).clearWebDav();
      await ref.read(syncControllerProvider.notifier).refresh();
      if (!mounted) return;
      setState(() {
        _status = null;
        _message = null;
        _error = null;
      });
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = ref.watch(syncControllerProvider);
    final connected = state.isWebDav && state.configured;
    final space = ref.watch(activeSpaceProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('用我的网盘')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
              children: [
                _card(scheme, _intro(theme, scheme)),
                const SizedBox(height: 14),
                _card(scheme, _localDataBody(theme, scheme, space, state)),
                const SizedBox(height: 14),
                if (connected) ...[
                  _card(scheme, _statusBody(theme, scheme, state)),
                  const SizedBox(height: 14),
                ],
                _card(scheme, _formBody(theme, scheme)),
                const SizedBox(height: 14),
                if (_error != null) ...[
                  _notice(scheme, _error!, scheme.error),
                  const SizedBox(height: 12),
                ],
                if (_message != null) ...[
                  _notice(scheme, _message!, scheme.primary),
                  const SizedBox(height: 12),
                ],
                if (_status != null) ...[
                  _notice(
                    scheme,
                    '连接成功，网盘上已经有 ${_status!.deviceCount} 台设备的同步文件',
                    scheme.primary,
                  ),
                  const SizedBox(height: 12),
                ],
                _card(scheme, _actions(theme, scheme, connected: connected)),
                if (connected) ...[
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      '改完任务会自动上传，不用每次来这里点；'
                      '打开任务页、切回窗口时也会自动拉一次。'
                      '「立即同步」只是让你不想等的时候手动催一下。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.6,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    '数据文件放在网盘目录的 devices/ 下，每台设备一个，'
                    '互不覆盖；笔记里的图片放在 attachments/ 下。'
                    '第一次同步会把已有任务都传上去，之后每次只改一遍。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.6,
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _intro(ThemeData theme, ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.cloud_outlined, color: scheme.primary),
              const SizedBox(width: 10),
              Text(
                '用你自己的网盘同步',
                style: theme.textTheme.titleMedium?.copyWith(fontSize: 16),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '不用部署服务器：把待办直接存进你已经有的网盘里，'
            '手机和电脑填同一个地址、同一个目录，就能共用一份待办。\n\n'
            '支持坚果云、Nextcloud、群晖、Alist 这类提供 WebDAV 的网盘。'
            '记得填的是 WebDAV 地址（通常带 /dav），不是网页地址。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.7,
            ),
          ),
        ],
      ),
    );
  }

  /// 「这次要上传的数据」。
  ///
  /// 用户最容易踩的坑不是网络，而是**空间不对**：同步只传当前空间的数据，
  /// 平时登录账号用、网盘却配在本机空间时，界面显示「同步成功」，网盘里
  /// 却只有两个空文件夹。把条数和空间名直接摆出来，就没有猜的余地。
  Widget _localDataBody(
    ThemeData theme,
    ColorScheme scheme,
    Space space,
    SyncState state,
  ) {
    final stats = _stats;
    final spaceLabel = space.isLocal ? '本机空间' : '账号「${space.label}」';
    // 待上传条数用调度器的实时值：自动同步跑完会立刻归零，
    // 用页面自己的快照会一直停在「N 条待上传」上。
    final pending = state.pending;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.inventory_2_outlined, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Text(
                '这次要上传的数据',
                style: theme.textTheme.titleMedium?.copyWith(fontSize: 15),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            stats == null
                ? '正在统计…'
                : '${stats.summary} · $pending 条待上传',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 2),
          Text(
            '来自$spaceLabel',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (stats != null && stats.isEmpty) ...[
            const SizedBox(height: 10),
            _notice(
              scheme,
              '这个空间里还没有待办，所以只会先建好文件夹。'
              '同步只传当前空间的数据 —— 如果你平时是登录账号用的，'
              '先回去登录账号，再来这里同步。',
              scheme.error,
            ),
          ],
        ],
      ),
    );
  }

  Widget _statusBody(ThemeData theme, ColorScheme scheme, SyncState state) {
    final when = state.lastSyncedAt;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_outline, size: 20, color: scheme.primary),
              const SizedBox(width: 8),
              Text(
                '已连接',
                style: theme.textTheme.titleMedium?.copyWith(fontSize: 15),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            state.pending > 0
                ? '${state.pending} 条改动等待上传'
                : (when == null ? '还没有同步过' : '${_whenLabel(when)}同步过'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _formBody(ThemeData theme, ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '网盘设置',
            style: theme.textTheme.titleMedium?.copyWith(fontSize: 15),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'WebDAV 地址',
              hintText: 'https://dav.jianguoyun.com/dav/',
              helperText: '网盘里「WebDAV / 第三方应用」那一栏给的地址',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _user,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: '账号',
              hintText: '网盘登录邮箱 / 用户名',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _password,
            obscureText: !_showPassword,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: '密码',
              hintText: '建议用网盘的「应用专用密码」',
              helperText: '存在这台设备的应用私有目录里，不会上传',
              border: const OutlineInputBorder(),
              suffix: TextButton(
                onPressed: () => setState(() => _showPassword = !_showPassword),
                child: Text(
                  _showPassword ? '隐藏' : '显示',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _dir,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: '同步目录',
              hintText: 'zhaomu',
              helperText: _actualDir.isEmpty
                  ? '网盘里用来放待办的文件夹，留空就放在根目录'
                  : '当前实际路径：$_actualDir（账号会多加一层 acct-xx）',
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 4),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _insecure,
            onChanged: (value) => setState(() => _insecure = value),
            title: const Text('忽略证书错误'),
            subtitle: Text(
              '自建网盘用自签证书时打开；用不了先试试关掉',
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }

  Widget _actions(
    ThemeData theme,
    ColorScheme scheme, {
    required bool connected,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      child: Column(
        children: [
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: _busy ? null : _test,
              child: const Text('测试连接'),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _busy ? null : _enable,
              child: Text(connected ? '重新连接并同步' : '保存并开始同步'),
            ),
          ),
          if (connected) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonal(
                onPressed: _busy ? null : _syncNow,
                child: const Text('立即同步'),
              ),
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: _busy ? null : _disconnect,
              style: TextButton.styleFrom(foregroundColor: scheme.error),
              child: const Text('断开网盘同步'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _card(ColorScheme scheme, Widget child) {
    return Material(
      color: scheme.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: child,
    );
  }

  Widget _notice(ColorScheme scheme, String text, Color color) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.16)),
      ),
      child: Row(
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
              style: TextStyle(fontSize: 12.5, color: color, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }

  static String _whenLabel(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
    if (diff.inDays < 1) return '${diff.inHours} 小时前';
    return '${diff.inDays} 天前';
  }
}
