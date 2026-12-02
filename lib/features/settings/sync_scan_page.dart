import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../data/sync_pair.dart';

/// 扫另一台设备显示出来的配对二维码。
///
/// 扫到合法内容就立刻关闭页面并返回解析结果，由调用方去换同步码 ——
/// 这个页面只负责「看」和「返回」，不碰网络，失败原因统一在调用方展示。
class SyncScanPage extends ConsumerStatefulWidget {
  const SyncScanPage({super.key});

  @override
  ConsumerState<SyncScanPage> createState() => _SyncScanPageState();
}

class _SyncScanPageState extends ConsumerState<SyncScanPage> {
  /// 第一帧可能连续回调多次，用这个锁住，避免 pop 两次。
  bool _handled = false;

  /// 扫到了但不是配对码，提示一下，别让用户以为坏了。
  bool _invalidHint = false;

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    if (capture.barcodes.isEmpty) return;
    final raw = capture.barcodes.first.rawValue;
    if (raw == null || raw.isEmpty) return;

    final payload = PairPayload.tryParse(raw);
    if (payload == null) {
      if (!_invalidHint) setState(() => _invalidHint = true);
      return;
    }

    _handled = true;
    Navigator.of(context).pop(payload);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('扫码接手')),
      body: Stack(
        children: [
          MobileScanner(onDetect: _onDetect),
          // 取景框：只是视觉引导，扫描本身是全屏的。
          IgnorePointer(
            child: Center(
              child: Container(
                width: 240,
                height: 240,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: theme.colorScheme.onInverseSurface.withValues(
                      alpha: 0.9,
                    ),
                    width: 3,
                  ),
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 40,
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '对准另一台设备上的二维码',
                    style: theme.textTheme.titleSmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _invalidHint
                        ? '这不是朝暮Todo 的配对码，换一个再试'
                        : '在「设置 → 云同步 → 连接设置」里点「显示配对二维码」',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: _invalidHint
                          ? theme.colorScheme.error
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
