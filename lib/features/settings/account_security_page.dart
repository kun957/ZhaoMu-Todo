import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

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

    // 云端已加密、但这台设备没有数据密钥（邮箱重置后的新设备最常见）：
    // 改密会只换登录口令、不重包 DEK，新密码就再也解不开旧数据了。
    // 直接拦住，让用户先回有密钥的设备上改，或在那台设备上重设。
    final store = ref.read(syncStoreProvider);
    if (store.remoteE2ee && !store.e2eeEnabled) {
      _toast('这台设备还没拿到加密密钥，改密码会让旧数据解不开。'
          '请先在另一台还登录着、且有密钥的设备上改');
      return;
    }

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
    // 退出登录 = 回到干净的本地空间。本机空间若还记着上次用过的「网盘同步」，
    // 切过去会直接落到网盘通道上，用户会以为退出登录把他带进了网盘。
    // 这里把同步方式复位成官方；网盘凭据仍留着，想用再切一下就行。
    await ref.read(syncStoreProvider).saveMode(SyncMode.server);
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
      // 回本机空间继续用本机数据。同步方式一并复位成官方，别让本机空间
      // 还记着上次的网盘通道。
      await ref.read(activeSpaceProvider.notifier).switchToLocal();
      await ref.read(syncStoreProvider).saveMode(SyncMode.server);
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
