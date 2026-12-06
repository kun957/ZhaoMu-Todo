import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/official_server.dart';
import '../../data/sync_client.dart';
import '../../data/sync_controller.dart';
import '../../data/sync_store.dart';

/// 用邮箱验证码找回密码。
///
/// 这是忘记密码**唯一**的路：恢复码机制已经下架，邮箱是服务端能随时
/// 重发验证码的那把钥匙。
///
/// 注意「发验证码」对任何邮箱都返回同一句话 —— 服务端刻意不暴露
/// 这个邮箱有没有注册过。
class EmailRecoverPage extends ConsumerStatefulWidget {
  const EmailRecoverPage({super.key, this.baseUrl = ''});

  final String baseUrl;

  @override
  ConsumerState<EmailRecoverPage> createState() => _EmailRecoverPageState();
}

class _EmailRecoverPageState extends ConsumerState<EmailRecoverPage> {
  final TextEditingController _email = TextEditingController();
  final TextEditingController _code = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  final TextEditingController _baseUrl = TextEditingController();

  bool _busy = false;
  bool _sending = false;
  bool _sent = false;
  int _countdown = 0;
  String? _error;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _email.dispose();
    _code.dispose();
    _password.dispose();
    _confirm.dispose();
    _baseUrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final config = await ref.read(syncStoreProvider).load();
    if (!mounted) return;
    if (widget.baseUrl.trim().isNotEmpty) {
      _baseUrl.text = widget.baseUrl;
    } else if (config.baseUrl.isNotEmpty) {
      _baseUrl.text = config.baseUrl;
    }
    // 官方地址不显示：留空 = 官方。和账号页一个规矩，别把 URL 摆给用户看。
    if (isOfficialServer(_baseUrl.text)) _baseUrl.text = '';
    setState(() {});
  }

  SyncConfig _config = const SyncConfig();

  String _resolveBaseUrl() {
    final typed = _baseUrl.text.trim();
    final fallback = typed.isNotEmpty
        ? typed
        : (widget.baseUrl.trim().isNotEmpty
            ? widget.baseUrl.trim()
            : kOfficialServerUrl);
    return SyncStore.normalizeBaseUrl(fallback);
  }

  void _startCountdown() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _countdown--;
        if (_countdown <= 0) timer.cancel();
      });
    });
  }

  Future<void> _sendCode() async {
    if (_sending || _countdown > 0) return;
    final email = _email.text.trim();
    if (email.isEmpty) {
      setState(() => _error = '先填邮箱');
      return;
    }

    setState(() {
      _sending = true;
      _error = null;
    });
    final config = await ref.read(syncStoreProvider).load();
    _config = config;
    final baseUrl = _resolveBaseUrl();
    if (baseUrl.isEmpty) {
      setState(() {
        _sending = false;
        _error = '请先填写服务地址';
      });
      return;
    }
    final client = SyncClient(baseUrl: baseUrl, token: '');
    try {
      final message = await client.forgotPassword(email);
      if (!mounted) return;
      setState(() {
        _sent = true;
        _countdown = 60;
      });
      _startCountdown();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } on SyncApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) setState(() => _error = '发送失败：$error');
    } finally {
      client.close();
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _submit() async {
    if (_busy) return;
    final email = _email.text.trim();
    final code = _code.text.trim();
    final password = _password.text;

    if (email.isEmpty || code.isEmpty) {
      setState(() => _error = '邮箱和验证码都要填');
      return;
    }
    if (password.length < 8) {
      setState(() => _error = '密码至少 8 位');
      return;
    }
    if (password != _confirm.text) {
      setState(() => _error = '两次输入的密码不一样');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    final store = ref.read(syncStoreProvider);
    final config = _config.configured
        ? _config
        : await store.load();
    final baseUrl = _resolveBaseUrl();
    if (baseUrl.isEmpty) {
      setState(() {
        _busy = false;
        _error = '请先填写服务地址';
      });
      return;
    }
    final deviceName = config.deviceName.trim().isEmpty
        ? defaultDeviceName()
        : config.deviceName.trim();
    final client = SyncClient(baseUrl: baseUrl, token: '');
    try {
      final session = await client.resetPassword(
        email: email,
        code: code,
        newPassword: password,
        deviceId: config.deviceId,
        deviceName: deviceName,
        dekBase64: store.readDekBase64(),
      );
      await store.saveEndpoint(baseUrl: baseUrl, token: session.token);
      await store.saveDeviceName(deviceName);
      await store.saveAccountName(session.username);
      if (session.dekBase64.isNotEmpty) {
        await store.saveCipher(
          dekBase64: session.dekBase64,
          kdfSalt: session.kdfSalt,
          kdfIterations: session.kdfIterations,
        );
        await store.saveRemoteE2ee(true);
      } else if (session.e2ee) {
        // 云端还是密文，但这台设备没有钥匙：登录照常，同步时会提示
        // 「需要另一台已登录的设备」。
        await store.saveRemoteE2ee(true);
      }
      await ref.read(syncControllerProvider.notifier).refresh();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on SyncApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) setState(() => _error = '重设失败：$error');
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('用邮箱找回')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          Text(
            '输入注册或绑定账号时用的邮箱，我们会发一封 6 位验证码的邮件。'
            '收到后填在下面，就能重设密码并在这台设备上登录。',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.6,
            ),
          ),
          if (ref.read(syncStoreProvider).e2eeEnabled) ...[
            const SizedBox(height: 12),
            Text(
              '这个账号开了数据加密：这台设备还留着密钥，重设后会自动用新密码'
              '重新锁好，数据不受影响。换一台没有密钥的设备重设，就只能找回'
              '账号，旧数据仍要另一台已登录的设备打开。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
                height: 1.6,
              ),
            ),
          ],
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('邮箱', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      hintText: 'you@example.com',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _sending || _countdown > 0 ? null : _sendCode,
                      icon: _sending
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.mark_email_unread_outlined),
                      label: Text(
                        _countdown > 0
                            ? '$_countdown 秒后可重发'
                            : (_sent ? '重新发送验证码' : '发送验证码'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text('验证码', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _code,
                    keyboardType: TextInputType.number,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    maxLength: 6,
                    decoration: const InputDecoration(
                      hintText: '6 位数字',
                      border: OutlineInputBorder(),
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text('新密码', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _password,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      hintText: '至少 8 位',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text('再输一次', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _confirm,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: EdgeInsets.zero,
                    shape: const Border(),
                    collapsedShape: const Border(),
                    leading: const Icon(Icons.dns_outlined, size: 20),
                    title: Text('服务器', style: theme.textTheme.titleSmall),
                    subtitle: Text(
                      _baseUrl.text.trim().isEmpty
                          ? '官方服务器 · 不用改'
                          : _baseUrl.text.trim(),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    children: [
                      TextField(
                        controller: _baseUrl,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          hintText: 'https://你的服务地址',
                          helperText: '留空就用官方服务器；自己填的不用带结尾斜杠',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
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
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('重设密码并登录'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '收不到邮件？先看看垃圾箱；邮箱已经不用了的话，在还登录着的设备上'
            '「账号安全」里换绑邮箱，再回来重设。',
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
