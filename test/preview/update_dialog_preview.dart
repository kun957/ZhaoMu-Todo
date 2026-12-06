// 本地出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/update_dialog_preview.dart --update-goldens
//
// 图出在 test/preview/goldens/ 下：自动弹窗、手动检查弹窗、强制更新、深色。
// 图标在 golden 里会显示成方块 —— 测试环境没加载图标字体，那是已知现象，
// 这几张图只用来看版式（有没有溢出、按钮挤不挤），真实外观以模拟器截图为准。
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/version_check.dart';
import 'package:todo/features/update/update_dialog.dart';

Future<void> _loadFonts() async {
  final loader = FontLoader(kAppFontFamily);
  for (final path in [
    'assets/fonts/NotoSansSC-Regular.ttf',
    'assets/fonts/NotoSansSC-Medium.ttf',
    'assets/fonts/NotoSansSC-SemiBold.ttf',
  ]) {
    final bytes = await File(path).readAsBytes();
    loader.addFont(
      Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)),
    );
  }
  await loader.load();
}

const _notes = [
  '进 App 就弹更新橱窗，这一版改了什么一眼能看到。',
  '可以选立即更新、稍后更新，或者今天不再提醒。',
  '自己点「检查更新」时也会弹，但不会给「今天不再提醒」。',
  '更新说明从三条变成了五条。',
  '弹窗里能直接跳到完整的更新说明。',
];

const _info = UpdateInfo(
  version: '0.19.15',
  url:
      'https://github.com/kun957/ZhaoMu-Todo/releases/download/v0.19.15/zhaomu-todo-0.19.15.apk',
  size: 48234496,
  notes: _notes,
  page: 'https://github.com/kun957/ZhaoMu-Todo/releases/tag/v0.19.15',
);

/// 弹窗背后随便垫一个首页，让遮罩和层级看得出来。
class _FakeHome extends StatelessWidget {
  const _FakeHome();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('今天')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final title in ['写周报', '给妈妈打电话', '看一下新版改了什么'])
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const Icon(Icons.circle_outlined),
                title: Text(title),
                subtitle: Text(
                  '今天',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

void main() {
  setUpAll(() async {
    await _loadFonts();
  });

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  Future<void> pumpDialog(
    WidgetTester tester, {
    required bool allowMuteToday,
    UpdateInfo info = _info,
    bool dark = false,
    double scale = 1,
  }) async {
    tester.view.physicalSize = const Size(360 * 2, 740 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: const _FakeHome(),
      ),
    );
    await tester.pumpAndSettle();

    // 直接走 showDialog，遮罩和真实调用路径一致
    showDialog<UpdateAction>(
      context: tester.element(find.byType(_FakeHome)),
      barrierDismissible: !info.force,
      builder: (_) => UpdateDialog(
        info: info,
        allowMuteToday: allowMuteToday,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> captureGolden(WidgetTester tester, String name) async {
    try {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  testWidgets('preview: 更新橱窗（自动弹出，含今天不再提醒）', (tester) async {
    await pumpDialog(tester, allowMuteToday: true);
    await captureGolden(tester, 'update_dialog_auto');
  });

  testWidgets('preview: 更新橱窗（手动检查，两个按钮）', (tester) async {
    await pumpDialog(tester, allowMuteToday: false);
    await captureGolden(tester, 'update_dialog_manual');
  });

  testWidgets('preview: 更新橱窗（强制更新）', (tester) async {
    await pumpDialog(
      tester,
      allowMuteToday: true,
      info: const UpdateInfo(
        version: '0.19.15',
        url: 'https://example.com/a.apk',
        size: 48234496,
        notes: ['这一版把同步协议换掉了，旧版本已经连不上服务器。'],
        page: 'https://example.com/release',
        force: true,
      ),
    );
    await captureGolden(tester, 'update_dialog_force');
  });

  testWidgets('preview: 更新橱窗（深色）', (tester) async {
    await pumpDialog(tester, allowMuteToday: true, dark: true);
    await captureGolden(tester, 'update_dialog_dark');
  });

  testWidgets('preview: 更新橱窗（大字号）', (tester) async {
    await pumpDialog(tester, allowMuteToday: true, scale: 1.4);
    await captureGolden(tester, 'update_dialog_large_text');
  });
}
