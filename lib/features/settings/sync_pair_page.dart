import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../data/sync_client.dart';
import '../../data/sync_controller.dart';
import '../../data/sync_pair.dart';

/// 显示配对二维码，让另一台设备完成「扫码登录」。
///
/// 二维码里只有「服务地址 + 一次性配对码」，5 分钟有效、用过即焚。
/// 扫码的设备会向服务端换到**它自己的**一枚同步凭据 —— 二维码里不含
/// 任何长期凭据，拍照、投屏、截图都不至于泄漏。
class SyncPairPage extends ConsumerStatefulWidget {
  const SyncPairPage({super.key});

  @override
  ConsumerState<SyncPairPage> createState() => _SyncPairPageState();
}

class _SyncPairPageState extends ConsumerState<SyncPairPage> {
  PairTicket? _ticket;
  String? _error;
  bool _loading = true;

  /// 每秒滴答一次，驱动倒计时文案。
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _load();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final ticket =
          await ref.read(syncServiceProvider).createPairTicket();
      if (!mounted) return;
      setState(() {
        _ticket = ticket;
        _loading = false;
      });
    } on SyncApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '生成配对码失败：$error';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('扫码登录'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
            tooltip: '重新生成',
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
            children: [_buildBody(theme)],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 80),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 60),
        child: Column(
          children: [
            Icon(Icons.error_outline,
                size: 40, color: theme.colorScheme.error),
            const SizedBox(height: 12),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(onPressed: _load, child: const Text('重试')),
          ],
        ),
      );
    }

    final ticket = _ticket!;
    final payload = PairPayload(baseUrl: ticket.url, code: ticket.code);

    return Column(
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                QrImageView(
                  data: payload.encode(),
                  version: QrVersions.auto,
                  size: 220,
                  backgroundColor: Colors.white,
                  padding: EdgeInsets.zero,
                ),
                const SizedBox(height: 16),
                Text(
                  '或手动输入配对码',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                SelectableText(
                  ticket.code,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    letterSpacing: 6,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                _Countdown(expiresAt: ticket.expiresAt),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          '在另一台设备上打开「设置 → 云同步 → 连接设置」，'
          '点「扫码接手另一台设备」，对着上面这个二维码扫一下。',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.6,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '配对码 5 分钟内有效，用过一次就作废。'
          '扫码的设备会拿到属于它自己的同步凭据，'
          '二维码里不含长期凭据，截图外传也不会泄漏。',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.6,
          ),
        ),
      ],
    );
  }
}

/// 剩余有效期。
class _Countdown extends StatelessWidget {
  const _Countdown({required this.expiresAt});

  final DateTime expiresAt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final left = expiresAt.difference(DateTime.now());
    if (left.isNegative) {
      return Text(
        '已过期，点右上角刷新',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.error,
        ),
      );
    }
    final mm = left.inMinutes.toString().padLeft(2, '0');
    final ss = (left.inSeconds % 60).toString().padLeft(2, '0');
    return Text(
      '有效期 $mm:$ss',
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.primary,
      ),
    );
  }
}
