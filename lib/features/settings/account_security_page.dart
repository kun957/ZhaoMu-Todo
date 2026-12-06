import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/attachment_sync.dart';
import '../../data/sync_client.dart';
import '../../data/sync_controller.dart';
import '../../data/sync_store.dart';
import '../tasks/task_providers.dart';

/// 账号安全：邮箱绑定、改密码、退出登录、注销账号。
///
/// 把「救命的东西」集中到一页：邮箱能随时重发，密码可以在已登录状态下
/// 直接改，注销账号单独放在最底下。没有恢复码之后，**邮箱就是忘记密码
/// 唯一的凭据**，所以「没绑邮箱」要说得足够醒目。
///
/// 注销账号会销毁整个云端同步空间，是最重的一步，所以单独一张危险卡片、
/// 还要再输一次密码，不和「退出登录」混在一起。
class AccountSecurityPage extends ConsumerStatefulWidget {
  const AccountSecurityPage({super.key, this.clientFactory});

  /// 测试钩子：创建 [SyncClient] 的方式。生产环境留空。
  final SyncClientFactory? clientFactory;

  @override
  ConsumerState<AccountSecurityPage> createState() =>
      _AccountSecurityPageState();
}

class _AccountSecurityPageState extends ConsumerState<AccountSecurityPage> {
  SyncConfig _config = const SyncConfig();
  AccountInfo? _info;
  bool _loading = true;
  bool _busy = false;
  bool _e2ee = false;
  bool _remoteE2ee = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final config = await ref.read(syncStoreProvider).load();
    if (!mounted) return;
    if (!config.configured) {
      Navigator.of(context).pop();
      return;
    }

    final client = SyncClient(baseUrl: config.baseUrl, token: config.token);
    try {
      final info = await client.me();
      if (!mounted) return;
      setState(() {
        _config = config;
        _info = info;
        _e2ee = ref.read(syncStoreProvider).e2eeEnabled;
        _remoteE2ee = ref.read(syncStoreProvider).remoteE2ee;
        _error = null;
        _loading = false;
      });
    } on SyncApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _config = config;
        _error = error.message;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _config = config;
        _error = '$error';
        _loading = false;
      });
    } finally {
      client.close();
    }
  }

  SyncClient _client() =>
      widget.clientFactory?.call(_config.baseUrl, _config.token) ??
      SyncClient(baseUrl: _config.baseUrl, token: _config.token);

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// 一个简单的单行输入对话框，取消返回 null。
  Future<String?> _askText({
    required String title,
    required String hint,
    required String helper,
    TextInputType? keyboardType,
    int? maxLength,
  }) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        return AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                helper,
                style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                keyboardType: keyboardType,
                autocorrect: false,
                enableSuggestions: false,
                maxLength: maxLength,
                decoration: InputDecoration(
                  hintText: hint,
                  border: const OutlineInputBorder(),
                  counterText: '',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(context).pop(controller.text.trim()),
              child: const Text('确定'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _bindEmail() async {
    if (_busy) return;
    final email = await _askText(
      title: _info?.email.isNotEmpty == true ? '更换邮箱' : '绑定邮箱',
      hint: 'you@example.com',
      helper: '验证通过后，忘记密码可以用它收验证码重设。',
      keyboardType: TextInputType.emailAddress,
    );
    if (email == null || email.isEmpty) return;

    setState(() => _busy = true);
    final client = _client();
    try {
      await client.setEmail(email);
      if (!mounted) return;
      final code = await _askText(
        title: '输入验证码',
        hint: '6 位数字',
        helper: '验证码已发到 $email，10 分钟内有效。没收到就看看垃圾箱。',
        keyboardType: TextInputType.number,
        maxLength: 6,
      );
      if (code == null || code.isEmpty) return;
      await client.verifyEmail(code);
      if (!mounted) return;
      _toast('邮箱已绑定');
      await _load();
    } on SyncApiException catch (error) {
      if (mounted) _toast(error.message);
    } catch (error) {
      if (mounted) _toast('绑定失败：$error');
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePassword() async {
    if (_busy) return;
    final password = TextEditingController();
    final confirm = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        return AlertDialog(
          title: const Text('修改密码'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '已登录的设备不用旧密码就能改。改完请记住新密码。',
                style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: password,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: '新密码',
                  hintText: '至少 8 位',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: confirm,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: '再输一次',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('保存'),
            ),
          ],
        );
      },
    );
    if (confirmed != true) return;

    final newPassword = password.text;
    if (newPassword.length < 8) {
      if (mounted) _toast('密码至少 8 位');
      return;
    }
    if (newPassword != confirm.text) {
      if (mounted) _toast('两次输入的密码不一样');
      return;
    }

    setState(() => _busy = true);
    final client = _client();
    try {
      await client.changePassword(
        newPassword: newPassword,
        dekBase64: ref.read(syncStoreProvider).readDekBase64(),
      );
      if (mounted) _toast('密码已更新');
    } on SyncApiException catch (error) {
      if (mounted) _toast(error.message);
    } catch (error) {
      if (mounted) _toast('修改失败：$error');
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 开启数据加密：现算一把 DEK，用口令包一份给服务端，然后把本地数据
  /// 全量重推一遍换成密文。
  ///
  /// 先让用户输一次密码不只是「确认身份」：包 DEK 用的 KEK 就是从它派生的，
  /// 密码错就等于包了一把谁也打不开的钥匙。服务端会用 verifier 核对，
  /// 对不上直接拒绝。
  /// 弹一个只输密码的小窗。返回 null 表示取消。
  Future<String?> _askPassword({
    required String title,
    required String helper,
    String label = '当前密码',
    String action = '确定',
  }) async {
    final controller = TextEditingController();
    final theme = Theme.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                helper,
                style: theme.textTheme.bodySmall?.copyWith(height: 1.6),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: controller,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: label,
                  hintText: '不会上传到服务器',
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (ok != true) return null;
    return controller.text;
  }

  Future<void> _enableEncryption() async {
    if (_busy) return;
    final store = ref.read(syncStoreProvider);
    if (store.e2eeEnabled) {
      _toast('这台设备已经开启加密了');
      return;
    }

    final secret = await _askPassword(
      title: '开启数据加密',
      action: '开启',
      helper: '开启后，待办内容和笔记图片会在这台设备上加密，服务器只存密文 ——'
          '服务端管理员也看不到里面写了什么。\n\n'
          '代价只有一条：忘记密码、设备又全丢了，数据就找不回来。'
          '还登录着的设备能帮你保住数据，所以别把所有设备同时退出。',
    );
    if (secret == null) return;
    if (secret.length < 8) {
      if (mounted) _toast('密码至少 8 位');
      return;
    }

    setState(() => _busy = true);
    final client = _client();
    try {
      final material = await client.enableEncryption(password: secret);
      await store.saveCipher(
        dekBase64: material.dekBase64,
        kdfSalt: material.kdfSalt,
        kdfIterations: material.kdfIterations,
      );
      await store.saveRemoteE2ee(true);
      final rows = await ref.read(syncServiceProvider).requeueAllRows();
      final images = await ref.read(attachmentSyncProvider).requeueAll();
      await ref.read(syncControllerProvider.notifier).syncNow();
      if (!mounted) return;
      setState(() {
        _e2ee = true;
        _remoteE2ee = true;
      });
      _toast('已开启加密：$rows 条数据、$images 张图片将以密文重新上传');
    } on SyncApiException catch (error) {
      if (mounted) _toast(error.message);
    } catch (error) {
      if (mounted) _toast('开启失败：$error');
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 已加密、但这台设备没钥匙：输入一次密码解开服务端存的 wrappedDEK。
  Future<void> _unlockEncryption() async {
    if (_busy) return;
    final store = ref.read(syncStoreProvider);
    final secret = await _askPassword(
      title: '解锁加密数据',
      action: '解锁',
      helper: '这个账号的云端数据是加密的，但这台设备还没拿到密钥。\n'
          '输入账号密码就能在本机解开；密码只在本地参与运算，不会上传。',
    );
    if (secret == null || secret.isEmpty) return;

    setState(() => _busy = true);
    final client = _client();
    try {
      final material = await client.unlockWithPassword(secret);
      await store.saveCipher(
        dekBase64: material.dekBase64,
        kdfSalt: material.kdfSalt,
        kdfIterations: material.kdfIterations,
      );
      await store.saveRemoteE2ee(true);
      await ref.read(syncControllerProvider.notifier).syncNow();
      if (!mounted) return;
      setState(() {
        _e2ee = true;
        _remoteE2ee = true;
      });
      _toast('已解锁，加密数据可以同步了');
    } on SyncApiException catch (error) {
      if (mounted) _toast(error.message);
    } catch (error) {
      if (mounted) _toast('解锁失败：$error');
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('退出登录？'),
        content: const Text(
          '只清除这台设备上保存的登录状态，本地任务不受影响。\n'
          '云端数据仍然保留，重新登录账号就能接上。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('退出登录'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final client = _client();
    try {
      await client.logout();
    } catch (_) {
      // 吊销失败不影响本地退出。
    } finally {
      client.close();
    }

    await ref.read(syncStoreProvider).clearEndpoint();
    // 和「退出登录」同一条规则：回到本机空间，账号空间的数据留在原处。
    await ref.read(activeSpaceProvider.notifier).switchToLocal();
    await ref.read(syncControllerProvider.notifier).refresh();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  /// 注销账号：连同云端同步空间一起删掉。
  ///
  /// 这是唯一能销毁同步空间的入口，所以比退出登录多一道密码确认 ——
  /// 拿到设备的人可以退出登录，但不该顺手把云端数据删干净。注销成功后
  /// 本地登录状态一起清掉，界面退回「未登录」，本机任务保留。
  Future<void> _deleteAccount() async {
    if (_busy) return;
    final secret = await showDialog<String>(
      context: context,
      builder: (context) => const _DeleteAccountDialog(),
    );
    if (secret == null) return;
    if (secret.isEmpty) {
      if (mounted) _toast('请输入密码');
      return;
    }

    setState(() => _busy = true);
    final client = _client();
    try {
      await client.deleteAccount(password: secret);
      await ref.read(syncStoreProvider).clearEndpoint();
      // 账号已注销，但这个空间里的本地数据还留着（只是不再同步），
      // 回本机空间继续用本机数据。
      await ref.read(activeSpaceProvider.notifier).switchToLocal();
      await ref.read(syncControllerProvider.notifier).refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('账号已注销，云端同步空间已删除')),
      );
      Navigator.of(context).pop();
    } on SyncApiException catch (error) {
      if (mounted) _toast(error.message);
    } catch (error) {
      if (mounted) _toast('注销失败：$error');
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final email = _info?.email ?? '';
    final verified = _info?.emailVerified == true;

    return Scaffold(
      appBar: AppBar(title: const Text('账号安全')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              children: [
                if (_error != null) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.error_outline,
                        size: 18,
                        color: theme.colorScheme.error,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _error!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                ],
                Card(
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.alternate_email),
                        title: const Text('邮箱'),
                        subtitle: Text(
                          !verified
                              ? '还没绑定。没绑邮箱就找不回密码，点右边现在绑一个'
                              : email,
                        ),
                        trailing: TextButton(
                          onPressed: _busy ? null : _bindEmail,
                          child: Text(
                            !verified ? '绑定' : '更换',
                          ),
                        ),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: Icon(
                          _e2ee
                              ? Icons.enhanced_encryption
                              : Icons.enhanced_encryption_outlined,
                        ),
                        title: const Text('数据加密'),
                        subtitle: Text(
                          _e2ee
                              ? '已开启：内容和图片加密后才上传，服务器看不到待办内容'
                              : _remoteE2ee
                                  ? '已加密，但这台设备还没解锁：输入一次密码即可解开'
                                  : '未开启：待办以明文存在服务器上，服务端管理员能直接看到',
                        ),
                        trailing: _e2ee
                            ? Icon(
                                Icons.check_circle_outline,
                                color: theme.colorScheme.primary,
                              )
                            : TextButton(
                                onPressed: _busy
                                    ? null
                                    : (_remoteE2ee
                                        ? _unlockEncryption
                                        : _enableEncryption),
                                child: Text(_remoteE2ee ? '解锁' : '开启'),
                              ),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.lock_outline),
                        title: const Text('修改密码'),
                        subtitle: const Text('已登录的设备不需要旧密码'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: _busy ? null : _changePassword,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: ListTile(
                    leading: Icon(
                      Icons.logout,
                      color: theme.colorScheme.error,
                    ),
                    title: Text(
                      '退出登录',
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                    subtitle: const Text('只清这台设备，本地任务不受影响'),
                    onTap: _busy ? null : _logout,
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: ListTile(
                    leading: Icon(
                      Icons.person_off_outlined,
                      color: theme.colorScheme.error,
                    ),
                    title: Text(
                      '注销账号',
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                    subtitle: const Text('永久删除云端同步空间，删了找不回来'),
                    onTap: _busy ? null : _deleteAccount,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '找回密码只剩两条路：绑了邮箱就用邮箱验证码重设；设备还登录着'
                  '就直接改密码。恢复码已经停用，所以邮箱一定要绑好、能收到信。\n\n'
                  '注销账号会删掉整个云端同步空间，所以需要再输一次密码。'
                  '忘了密码就先在上面重设，再回来注销。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.6,
                  ),
                ),
              ],
            ),
    );
  }
}

/// 注销账号的确认对话框。
///
/// 单独做成 StatefulWidget，是为了让密码输入框的 controller 跟着对话框
/// 一起销毁 —— 如果建在外层方法里，退场动画还没走完就被 dispose，Flutter
/// 会报「TextEditingController was used after being disposed」。
///
/// 返回输入的密码（可能为空串）；取消返回 null。
class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog();

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final TextEditingController _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('注销账号？'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '云端同步空间会被永久删除：里面的任务、专注记录，以及其他设备的'
            '登录状态都会一起清掉，删了找不回来。\n\n'
            '这台设备上的任务还在，但不会再同步。用户名注销后立刻释放，'
            '可以重新注册。',
            style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _password,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: '账号密码',
              helperText: '忘了密码？先退出这一步，用绑定邮箱重设',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          onPressed: () => Navigator.of(context).pop(_password.text),
          child: const Text('永久注销'),
        ),
      ],
    );
  }
}
