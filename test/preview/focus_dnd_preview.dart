// 本地出图用，不参与 `flutter test`（文件名不以 _test.dart 结尾）。
//
//   flutter test test/preview/focus_dnd_preview.dart --update-goldens
//
// 图出在仓库外的 Todo/tool/ 下，用来肉眼检查专注页「勿扰时响铃」开关与
// 相邻卡片的圆角、间距、配色是否协调（浅色 / 深色、开 / 关）。
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/features/focus/dnd_alarm_switch.dart';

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
  final file = _findIconFont();
  if (file != null) {
    final bytes = await file.readAsBytes();
    await (FontLoader('MaterialIcons')
          ..addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer))))
        .load();
  }
}

File? _findIconFont() {
  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 6; i++) {
    for (final candidate in [
      '${dir.path}/material_fonts/materialicons-regular.otf',
      '${dir.path}/cache/artifacts/material_fonts/materialicons-regular.otf',
      '${dir.path}/artifacts/material_fonts/materialicons-regular.otf',
    ]) {
      final file = File(candidate);
      if (file.existsSync()) return file;
    }
    dir = dir.parent;
  }
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null) {
    final file = File(
      '$root/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
    );
    if (file.existsSync()) return file;
  }
  return null;
}

Widget _card(BuildContext context, {required IconData icon, required String title}) {
  final scheme = Theme.of(context).colorScheme;
  return Material(
    color: scheme.surface,
    borderRadius: BorderRadius.circular(14),
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: scheme.primaryContainer.withValues(alpha: 0.7),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 18, color: scheme.primary),
          ),
          const SizedBox(width: 12),
          Text(title, style: Theme.of(context).textTheme.bodyLarge),
        ],
      ),
    ),
  );
}

void main() {
  setUpAll(_loadFonts);

  Future<void> pumpPreview(WidgetTester tester, {bool dark = false}) async {
    tester.view.physicalSize = const Size(720, 720);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 340,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Builder(
                    builder: (context) => _card(
                      context,
                      icon: Icons.link_outlined,
                      title: '轻触选择专注事件',
                    ),
                  ),
                  const SizedBox(height: 10),
                  const DndAlarmSwitch(),
                  const SizedBox(height: 10),
                  Builder(
                    builder: (context) => _card(
                      context,
                      icon: Icons.bar_chart_outlined,
                      title: '今日番茄 2 个 · 专注时长 50 分钟',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('preview: 浅色开启 / 关闭', (tester) async {
    await pumpPreview(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../../tool/focus_dnd_light_on.png'),
    );
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../../tool/focus_dnd_light_off.png'),
    );
  });

  testWidgets('preview: 深色开启', (tester) async {
    await pumpPreview(tester, dark: true);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../../tool/focus_dnd_dark_on.png'),
    );
  });
}
