import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/qr_image_saver.dart';
import '../../data/sync_client.dart';
import '../../data/sync_controller.dart';

/// 开通专业版页：选档位 → 扫码付款 → 点「我已付款」→ 等核销 → 自动生效。
///
/// 为什么是「扫码 + 确认」而不是纯自动：个人收款码没有支付回调，服务端
/// 只能靠「用户填的备注短码」把一笔到账和一份订单对上。这条链路不需要
/// 任何支付平台，也就没有资金池和手续费；以后接了第三方聚合支付，这一页
/// 只需要把「我已付款」换成平台回调，界面不用动。
class PurchasePage extends ConsumerStatefulWidget {
  const PurchasePage({super.key});

  @override
  ConsumerState<PurchasePage> createState() => _PurchasePageState();
}

class _PurchasePageState extends ConsumerState<PurchasePage> {
  bool _loading = true;
  String? _error;
  BillingConfig? _config;
  int _selectedDays = 30;
  BillingOrder? _order;
  bool _busy = false;
  bool _paid = false;

  /// 长按收款码：存相册 / 拉起微信扫一扫。
  final QrImageSaver _qrSaver = const QrImageSaver();

  /// 付款后每 3 秒问一次「核销了没」。界面上说清楚是「自动刷新」，
  /// 免得用户以为要自己退出去再进来。
  Timer? _poll;
  static const Duration _pollInterval = Duration(seconds: 3);
  static const int _maxPolls = 100;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final controller = ref.read(syncControllerProvider.notifier);
    try {
      final config = await controller.billingConfig();
      // 把「我手上还有没有没结的单」一起拉回来：用户付完款退出页面再进来，
      // 要靠它显示「已付款、等待确认」，而不是一片空白让人以为钱被吞了。
      // 老部署没有这个接口，404 当「没有未结的单」。
      BillingOrder? current;
      try {
        current = await controller.currentOrder();
      } on SyncApiException {
        current = null;
      }
      if (!mounted) return;
      setState(() {
        _config = config;
        _loading = false;
        if (config.plans.isNotEmpty) {
          _selectedDays = config.plans
              .firstWhere(
                (plan) => plan.days == _selectedDays,
                orElse: () => config.plans.first,
              )
              .days;
        }
        if (current != null) {
          _order = current;
          _paid = current.isPaid;
        }
      });
      // 已提交的单继续轮询，核销后自动切到「已开通」。
      if (current != null && current.status == 'submitted') {
        _startPolling();
      }
      // 截图 / 演示用：构建时传 `--dart-define=DEMO_AUTO_ORDER=true`
      // 就自动下一单，直接落到「收款码 + 订单号」那一屏。正式包不传就是 false。
      if (const bool.fromEnvironment('DEMO_AUTO_ORDER')) {
        await _createOrder();
      }
      // 本地缓存可能还停在「未开通」，进页面顺手和服务端对一次。
      await controller.refreshSubscription();
    } on SyncApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '拿不到价格：$error';
        _loading = false;
      });
    }
  }

  Future<void> _createOrder() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final order = await ref
          .read(syncControllerProvider.notifier)
          .createOrder(_selectedDays);
      if (!mounted) return;
      setState(() {
        _order = order;
        _busy = false;
        _paid = order.isPaid;
      });
      if (order.isPaid) {
        _finishPaid();
      } else {
        _startPolling();
      }
    } on SyncApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '下单失败：$error';
      });
    }
  }

  Future<void> _submitPaid() async {
    final order = _order;
    if (order == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final updated = await ref
          .read(syncControllerProvider.notifier)
          .submitOrder(order.id);
      if (!mounted) return;
      setState(() {
        _order = updated;
        _busy = false;
      });
      _startPolling();
      _toast('已提交，确认到账后会自动开通');
    } on SyncApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    }
  }

  Future<void> _confirmReopen() async {
    final order = _order;
    if (order == null || _busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('还没付款？'),
        content: const Text(
          '如果只是误点了「我已付款」、钱还没付，可以撤回提交回到待付款。'
          '订单号和备注短码不变，付款窗口会重新计时 30 分钟。\n\n'
          '如果其实已经付了款，不用撤回，管理员核对到账后会自动开通。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('重新付款'),
          ),
        ],
      ),
    );
    if (ok == true) await _reopenOrder();
  }

  Future<void> _reopenOrder() async {
    final order = _order;
    if (order == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final updated = await ref
          .read(syncControllerProvider.notifier)
          .reopenOrder(order.id);
      if (!mounted) return;
      _poll?.cancel();
      setState(() {
        _order = updated;
        _busy = false;
      });
      // 撤回的同时刚好被管理员核销：直接走开通完成。
      if (updated.isPaid) {
        await _finishPaid();
        return;
      }
      _toast('已回到待付款，可以重新扫码付款了');
    } on SyncApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '撤回失败：$error';
      });
    }
  }

  void _startPolling() {
    _poll?.cancel();
    var ticks = 0;
    _poll = Timer.periodic(_pollInterval, (timer) async {
      ticks++;
      if (ticks > _maxPolls) {
        timer.cancel();
        return;
      }
      final order = _order;
      if (order == null || !mounted) {
        timer.cancel();
        return;
      }
      try {
        final fresh = await ref
            .read(syncControllerProvider.notifier)
            .getOrder(order.id);
        if (!mounted) return;
        if (fresh.isPaid) {
          timer.cancel();
          setState(() => _order = fresh);
          _finishPaid();
        } else if (fresh.isClosed) {
          timer.cancel();
          if (mounted) setState(() => _order = fresh);
        }
      } catch (_) {
        // 轮询失败不打扰用户：下一次再试，真正下拉刷新在退出重进时。
      }
    });
  }

  Future<void> _finishPaid() async {
    _poll?.cancel();
    if (mounted) setState(() => _paid = true);
    // 真正去服务端拉一次订阅：refresh() 只读本地缓存、不请求网络，
    // 光调它界面不会变，用户会以为核销没生效。
    await ref.read(syncControllerProvider.notifier).refreshSubscription();
    if (!mounted) return;
    _toast('已开通，专业版生效');
  }

  Future<void> _openRedeem() async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) => const _RedeemDialog(),
    );
    if (code == null || !mounted) return;

    setState(() => _busy = true);
    try {
      await ref.read(syncControllerProvider.notifier).redeem(code);
      if (!mounted) return;
      setState(() => _busy = false);
      await _finishPaid();
    } on SyncApiException catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast(error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast('兑换失败：$error');
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 直接读控制器而不是构造时传进来：状态会随同步/核销实时更新，
    // 从上面直接跳进来（状态还没拉过）时也能自己补上。
    final sub = ref.watch(syncControllerProvider).subscription;
    return Scaffold(
      appBar: AppBar(title: const Text('开通专业版')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 32),
              children: [
                _statusCard(theme, sub),
                const SizedBox(height: 14),
                if (_error != null) ...[
                  _errorBox(theme, _error!),
                  const SizedBox(height: 14),
                ],
                if (_paid)
                  _paidCard(theme)
                else if (_order != null)
                  _payCard(theme, _order!)
                else ...[
                  _plansCard(theme),
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: _busy ? null : _createOrder,
                    child: Text(_busy ? '正在下单…' : '生成订单并去支付'),
                  ),
                ],
                const SizedBox(height: 18),
                _redeemTile(theme),
                const SizedBox(height: 18),
                _footnote(theme),
              ],
            ),
    );
  }

  Widget _statusCard(ThemeData theme, SyncSubscription? sub) {
    final scheme = theme.colorScheme;
    final String text;
    Color color = scheme.onSurface;

    // 有未结的订单时先说订单：用户最关心的是「我付的钱去哪了」。
    // 这时候订阅往往还是「未开通」，只显示那个会让人以为钱被吞了。
    final open = _order;
    if (open != null && open.status == 'submitted') {
      text = '已付款 · 等待确认（订单 ${open.shortCode}）';
      color = scheme.tertiary;
    } else if (open != null && open.status == 'pending') {
      text = '订单待付款 · 短码 ${open.shortCode}';
      color = scheme.tertiary;
    } else if (sub == null) {
      text = '还没同步过订阅状态';
    } else if (sub.isPermanent) {
      text = '专业版 · 永久';
    } else if (sub.isActive) {
      text = '专业版 · 有效期至 ${sub.expiryDateText ?? '—'}';
      if (sub.expiringSoon) color = scheme.error;
    } else if (sub.inGrace) {
      text = '专业版已到期 · 续费后才能继续上传';
      color = scheme.error;
    } else if (sub.expiresAt == null) {
      // 新注册的账号：从没开通过，别写成「已到期」。
      text = '账号还没开通 · 扫码支付或兑换码开通';
      color = scheme.onSurfaceVariant;
    } else {
      text = '专业版已到期 · 数据仍可下载';
      color = scheme.error;
    }

    return _surface(
      scheme,
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Row(
          children: [
            Icon(Icons.workspace_premium_outlined, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                text,
                style: theme.textTheme.titleSmall?.copyWith(color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _plansCard(ThemeData theme) {
    final plans = _config?.plans ?? const <BillingPlan>[];
    if (plans.isEmpty) {
      return _surface(
        theme.colorScheme,
        const Padding(
          padding: EdgeInsets.all(18),
          child: Text('服务端没有给出可购买的档位'),
        ),
      );
    }
    return _surface(
      theme.colorScheme,
      Column(
        children: [
          for (var i = 0; i < plans.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                indent: 18,
                endIndent: 18,
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
              ),
            InkWell(
              onTap: () => setState(() => _selectedDays = plans[i].days),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                child: Row(
                  children: [
                    // 自绘选择点：Radio 的 groupValue 在新版 Flutter 已废弃，
                    // 而这里只有「单选一组」这么点需求，不值得为它引入 RadioGroup。
                    _selectDot(
                      theme,
                      selected: _selectedDays == plans[i].days,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${plans[i].label} · ${plans[i].days} 天',
                            style: theme.textTheme.titleSmall,
                          ),
                          if (plans[i].days >= 365)
                            Text(
                              '折合每月更便宜',
                              style: theme.textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                    Text(
                      plans[i].priceText,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _payCard(ThemeData theme, BillingOrder order) {
    final scheme = theme.colorScheme;
    final expired = order.isClosed;

    return _surface(
      scheme,
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
        child: Column(
          children: [
            if (expired)
              _qrPlaceholder(theme)
            else
              _qrView(theme, order),
            if (!expired) ...[
              const SizedBox(height: 10),
              Text(
                Platform.isAndroid
                    ? '长按（或点一下）这里，直接存到相册并打开微信扫一扫'
                    : '长按（或点一下）这里可以保存收款码',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 14),
            Text(
              order.status == 'submitted'
                  ? '已支付 ${order.priceText}'
                  : '请支付 ${order.priceText}',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '付款备注请填：',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            SelectableText(
              order.shortCode,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: 4,
                color: scheme.primary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              order.status == 'submitted'
                  ? '订单号 ${order.shortCode} · 已提交，等待核对'
                  : '订单号 ${order.shortCode}，30 分钟内有效',
              style: theme.textTheme.bodySmall,
            ),
            if (_config?.hint.isNotEmpty == true) ...[
              const SizedBox(height: 12),
              Text(
                _config!.hint,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 16),
            if (expired)
              Text(
                '这个订单已经过期，回上一页重新下单即可',
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
              )
            else if (order.status == 'submitted') ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '已提交，正在等待确认…',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '管理员核对到账后会自动开通',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy ? null : _confirmReopen,
                child: const Text('点错了 / 还没付款？重新付款'),
              ),
            ] else
              FilledButton(
                onPressed: _busy ? null : _submitPaid,
                child: Text(_busy ? '提交中…' : '我已付款'),
              ),
            // 已提交的单不能再「重新生成」—— 服务端会复用同一张，
            // 点了只会让人以为换了个订单号，徒增困惑。
            if (order.status != 'submitted') ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy ? null : _createOrder,
                child: const Text('重新生成订单'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 收款码本体：点一下 / 长按都弹出「存相册 / 拉起微信扫一扫」。
  ///
  /// 为什么是这两个动作而不是「长按直接付款」：微信没有对第三方开放
  /// 「识别这张图里的二维码」，我们只能把用户原来那串
  /// 「截图 → 打开微信 → 扫一扫 → 相册选图」压成「点一下 → 相册里选它」。
  Widget _qrView(ThemeData theme, BillingOrder order) {
    final qr = _config?.payQrUrl ?? '';
    return GestureDetector(
      onTap: _busy ? null : () => _openQrActions(order),
      onLongPress: _busy ? null : () => _openQrActions(order),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        // 默认用打进安装包的那张（assets/pay/qr.png）；
        // 服务端配了 PAY_QR_URL 就用远程那张覆盖，换码不用发版。
        child: qr.isEmpty
            ? _builtinQr(theme)
            : Image.network(
                qr,
                width: 200,
                height: 200,
                fit: BoxFit.contain,
                // 图床挂了 / 断网时退回内置那张，别让用户看空框。
                errorBuilder: (_, __, ___) => _builtinQr(theme),
              ),
      ),
    );
  }

  Future<void> _openQrActions(BillingOrder order) async {
    final action = await showModalBottomSheet<_QrAction>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (Platform.isAndroid) ...[
              ListTile(
                leading: const Icon(Icons.qr_code_scanner),
                title: const Text('存到相册并打开微信扫一扫'),
                subtitle: const Text('进扫码页点右上角「相册」，选刚存的那张图'),
                onTap: () =>
                    Navigator.of(sheetContext).pop(_QrAction.saveAndScan),
              ),
              ListTile(
                leading: const Icon(Icons.download_outlined),
                title: const Text('只存到相册'),
                subtitle: const Text('之后自己用微信「扫一扫 → 相册」选它'),
                onTap: () => Navigator.of(sheetContext).pop(_QrAction.saveOnly),
              ),
            ] else
              ListTile(
                leading: const Icon(Icons.download_outlined),
                title: const Text('保存收款码'),
                subtitle: const Text('存到「下载」目录，用手机微信扫屏幕上的码即可'),
                onTap: () => Navigator.of(sheetContext).pop(_QrAction.saveOnly),
              ),
            ListTile(
              leading: const Icon(Icons.copy_all_outlined),
              title: const Text('复制订单备注'),
              subtitle: Text(order.shortCode),
              onTap: () => Navigator.of(sheetContext).pop(_QrAction.copyCode),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;

    switch (action) {
      case _QrAction.copyCode:
        await Clipboard.setData(ClipboardData(text: order.shortCode));
        _toast('备注 ${order.shortCode} 已复制，付款时填在「添加备注」里');
      case _QrAction.saveOnly:
        await _saveQr(openWechat: false);
      case _QrAction.saveAndScan:
        await _saveQr(openWechat: true);
    }
  }

  Future<void> _saveQr({required bool openWechat}) async {
    try {
      final bytes = await _qrSaver.loadBytes(
        assetPath: 'assets/pay/qr.png',
        url: _config?.payQrUrl ?? '',
      );
      if (bytes == null) {
        _toast('取不到收款码图片，换个网络再试一次');
        return;
      }
      final result = await _qrSaver.save(bytes, baseName: '朝暮Todo收款码');
      if (!mounted) return;

      if (!openWechat) {
        _toast('已存到「${result.location}」，微信「扫一扫 → 相册」里选它');
        return;
      }

      final opened = await _qrSaver.openWechatScanner();
      if (!mounted) return;
      _toast(
        opened
            ? '已存到相册并打开了微信，点右上角「相册」选「${result.fileName}」'
            : '已存到「${result.location}」。没找到微信，请手动打开微信扫一扫再选这张图',
      );
    } on QrSaveException catch (error) {
      _toast(error.message);
    } catch (error) {
      _toast('保存失败：$error');
    }
  }

  Widget _paidCard(ThemeData theme) {
    final scheme = theme.colorScheme;
    return _surface(
      scheme,
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 22, 18, 22),
        child: Column(
          children: [
            Icon(Icons.check_circle_outline, size: 44, color: scheme.primary),
            const SizedBox(height: 10),
            Text(
              '已开通，专业版生效',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '返回云同步页就能看到新的开通状态',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  /// 档位前面的单选点。
  Widget _selectDot(ThemeData theme, {required bool selected}) {
    final scheme = theme.colorScheme;
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? scheme.primary : scheme.outlineVariant,
          width: selected ? 2 : 1.5,
        ),
      ),
      child: selected
          ? Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: scheme.primary,
              ),
            )
          : null,
    );
  }

  /// 内置收款码：`assets/pay/qr.png`，随安装包一起发布。
  ///
  /// 换码要么替换这个文件重新打包，要么在服务端配 `PAY_QR_URL` 覆盖。
  Widget _builtinQr(ThemeData theme) {
    return Image.asset(
      'assets/pay/qr.png',
      width: 200,
      height: 200,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => _qrPlaceholder(theme),
    );
  }

  Widget _qrPlaceholder(ThemeData theme) {
    final scheme = theme.colorScheme;
    return Container(
      width: 200,
      height: 200,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.all(16),
      child: Text(
        '服务端还没配收款码\n联系管理员获取',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall,
      ),
    );
  }

  Widget _redeemTile(ThemeData theme) {
    return _surface(
      theme.colorScheme,
      ListTile(
        leading: const Icon(Icons.confirmation_number_outlined),
        title: const Text('有兑换码？'),
        subtitle: const Text('朋友给的码、买到的卡密都在这里核销'),
        trailing: const Icon(Icons.chevron_right),
        onTap: _busy ? null : _openRedeem,
      ),
    );
  }

  Widget _footnote(ThemeData theme) {
    return Text(
      '付款走你自己的收款码，不经过任何第三方支付平台。'
      '订单只用于核对到账，不会保存你的支付信息。',
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }

  Widget _errorBox(ThemeData theme, String message) {
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: scheme.errorContainer.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        message,
        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onErrorContainer),
      ),
    );
  }

  Widget _surface(ColorScheme scheme, Widget child) {
    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: child,
    );
  }
}

/// 兑换码输入弹窗（和云同步页那个同形，只是这里自带主题）。
class _RedeemDialog extends StatefulWidget {
  const _RedeemDialog();

  @override
  State<_RedeemDialog> createState() => _RedeemDialogState();
}

class _RedeemDialogState extends State<_RedeemDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final code = _controller.text.trim();
    if (code.isEmpty) return;
    Navigator.of(context).pop(code);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('兑换码'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '输入购买后拿到的兑换码，一个码只能用一次。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _controller,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.characters,
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(
              hintText: 'XXXX-XXXX-XXXX-XXXX',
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
          onPressed: _submit,
          child: const Text('兑换'),
        ),
      ],
    );
  }
}

/// 收款码长按 / 点击后可以做的事。
enum _QrAction {
  /// 存到相册，然后拉起微信扫一扫。
  saveAndScan,

  /// 只存到相册（桌面版只有这一项）。
  saveOnly,

  /// 复制订单短码，付款时填在备注里。
  copyCode,
}
