// 下载 / 安装过程窗口的布局与按钮语义。
//
// 这里只测纯展示层 UpdateInstallView：它被拆出来就是为了能不进网络、不进
// 原生通道，把各种状态各自摆一遍。真正跑下载的那层（UpdateInstallDialog）
// 依赖 path_provider 和 Android 通道，在桌面测试环境里根本起不来，硬测
// 只会得到一堆假的通过。下载流程本身在 test/update_download_manager_test.dart
// 里用假的下载器测。
//
// 重点检查两件事：
//   1. 360 宽 + 1.4 倍字号下每种状态都不溢出 —— 这行字最长、按钮最多；
//   2. 每种状态给的按钮是不是那一步该做的事，别让用户在两个都能点的
//      按钮之间猜。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/features/update/update_install_dialog.dart';

/// 记录哪个回调被点了。
class _Taps {
  int dismiss = 0;
  int cancelDownload = 0;
  int install = 0;
  int retry = 0;
  int continueDownload = 0;
  int settings = 0;
  int browser = 0;
}

Future<_Taps> _pump(
  WidgetTester tester, {
  required InstallPhase phase,
  int received = 0,
  int? total = 48031651,
  String speed = '',
  String message = '',
  double scale = 1,
  Size size = const Size(360 * 2, 720 * 2),
  // 总大小未知时进度条走不确定态，动画永远不结束，pumpAndSettle 会一直等到
  // 超时。这种用例只 pump 两帧，看布局不看动画有没有跑完。
  bool settle = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final taps = _Taps();
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: UpdateInstallView(
          phase: phase,
          version: '0.19.19',
          received: received,
          total: total,
          speed: speed,
          message: message,
          onDismiss: () => taps.dismiss++,
          onCancelDownload: () => taps.cancelDownload++,
          onInstall: () => taps.install++,
          onRetry: () => taps.retry++,
          onContinue: () => taps.continueDownload++,
          onOpenSettings: () => taps.settings++,
          onOpenBrowser: () => taps.browser++,
        ),
      ),
    ),
  );
  await tester.pump();
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 300));
  }
  return taps;
}

void main() {
  for (final phase in InstallPhase.values) {
    testWidgets('$phase 在 360 宽 + 1.4 倍字号下不溢出', (tester) async {
      await _pump(
        tester,
        phase: phase,
        received: 24000000,
        speed: '1.4 MB/s',
        message: '这是一句比较长的说明，用来把高度撑起来，检查大字下会不会挤爆。',
        scale: 1.4,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('下载中显示百分比和已下载大小', (tester) async {
    await _pump(tester, phase: InstallPhase.downloading, received: 24000000);
    // 24000000 / 48031651 ≈ 50%，大小超过 10 MB 时只保留整数位：
    // 23 MB / 46 MB。这里按 formatUpdateSize 的实际口径断言，
    // 别写成「22.9 MB」—— 那是在用另一种取整规则测同一行字。
    expect(find.text('49%'), findsOneWidget);
    expect(find.textContaining('23 MB'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  testWidgets('总大小未知时进度条走不确定态，不显示百分比', (tester) async {
    await _pump(
      tester,
      phase: InstallPhase.downloading,
      received: 1200000,
      total: null,
      settle: false,
    );
    expect(find.textContaining('%'), findsNothing);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, isNull);
  });

  testWidgets('下载中主按钮是「去后台下载」（关窗不停），另有「取消下载」', (tester) async {
    final taps = await _pump(tester, phase: InstallPhase.downloading);
    expect(find.text('重试'), findsNothing);
    expect(find.text('用浏览器下载'), findsNothing);

    // 主按钮：关掉窗口但下载继续 —— 用户最常见的意图是去干别的，不是放弃。
    await tester.tap(find.text('去后台下载'));
    expect(taps.dismiss, 1);
    expect(taps.cancelDownload, 0);

    await tester.tap(find.text('取消下载'));
    expect(taps.cancelDownload, 1);
  });

  testWidgets('下载中那句话告诉用户可以切后台、进度在通知栏', (tester) async {
    await _pump(tester, phase: InstallPhase.downloading);
    expect(find.textContaining('切到后台'), findsOneWidget);
    expect(find.textContaining('通知栏'), findsOneWidget);
  });

  testWidgets('已下好时主按钮是「安装」，另有「取消下载」', (tester) async {
    final taps = await _pump(tester, phase: InstallPhase.ready);
    expect(find.text('安装'), findsOneWidget);
    expect(find.text('取消下载'), findsOneWidget);

    await tester.tap(find.text('安装'));
    expect(taps.install, 1);

    await tester.tap(find.text('取消下载'));
    expect(taps.cancelDownload, 1);
  });

  testWidgets('没开权限时主按钮是去开开关，另有「继续下载」', (tester) async {
    final taps = await _pump(tester, phase: InstallPhase.needPermission);
    expect(find.text('去打开开关'), findsOneWidget);
    expect(find.text('已经打开了，继续下载'), findsOneWidget);
    // 这一步不该出现「重试」：还没开始下，重试没有意义
    expect(find.text('重试'), findsNothing);

    await tester.tap(find.text('去打开开关'));
    expect(taps.settings, 1);

    await tester.tap(find.text('已经打开了，继续下载'));
    expect(taps.continueDownload, 1);
  });

  testWidgets('失败时给「重试」和「用浏览器下载」', (tester) async {
    final taps = await _pump(
      tester,
      phase: InstallPhase.failed,
      message: '连不上服务器，检查一下网络',
    );
    expect(find.text('连不上服务器，检查一下网络'), findsOneWidget);

    await tester.tap(find.text('重试'));
    expect(taps.retry, 1);

    await tester.tap(find.text('用浏览器下载'));
    expect(taps.browser, 1);
  });

  testWidgets('已交给安装器时只剩「关闭」，不再给浏览器兜底', (tester) async {
    final taps = await _pump(tester, phase: InstallPhase.installing);
    // 安装器已经盖在上面，这时候再给一个「用浏览器下载」只会让用户
    // 以为刚才白下了，去重下一遍。
    expect(find.text('用浏览器下载'), findsNothing);
    expect(find.text('关闭'), findsOneWidget);

    await tester.tap(find.text('关闭'));
    expect(taps.dismiss, 1);
  });

  testWidgets('窄屏横过来（320 宽）也不溢出', (tester) async {
    await _pump(
      tester,
      phase: InstallPhase.needPermission,
      scale: 1.4,
      size: const Size(320 * 2, 480 * 2),
    );
    expect(tester.takeException(), isNull);
  });
}
