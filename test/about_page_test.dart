// 「关于」从设置页末端的几行改成独立一页之后，入口与页内的四件事。
//
// 重点不是像素，而是路径不能断：设置 → 关于朝暮Todo → 检查更新/更新日志，
// 以及有新版本时入口上要能看出来（否则横幅一关就没提示了）。
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/changelog.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/features/settings/about_page.dart';
import 'package:todo/features/settings/settings_page.dart';

const _newer = {
  'version': '99.0.0',
  'url': 'https://example.com/zhaomu-todo-99.0.0.apk',
  'size': 48234496,
  'notes': ['一条说明'],
};

Future<ProviderContainer> _pumpSettings(
  WidgetTester tester, {
  Map<String, Object> extraPrefs = const {},
}) async {
  SharedPreferences.setMockInitialValues({
    'changelog_seen_version': kAppVersion,
    ...extraPrefs,
  });
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: AppTheme.light(), home: const SettingsPage()),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

/// 设置列表很长，「关于」在最后，先滚到它跟前。
Future<void> _scrollToAbout(WidgetTester tester) async {
  await tester.dragUntilVisible(
    find.text('关于朝暮Todo'),
    find.byType(Scrollable).first,
    const Offset(0, -300),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('设置页的「关于」只占一行，副标题就是当前版本', (tester) async {
    await _pumpSettings(tester);
    await _scrollToAbout(tester);

    expect(find.text('关于朝暮Todo'), findsOneWidget);
    expect(find.text('v$kAppVersion'), findsOneWidget);
    // 原来的两行已经搬走了，设置页不该再出现它们
    expect(find.text('检查更新'), findsNothing);
    expect(find.text('更新日志'), findsNothing);
  });

  testWidgets('点进去是独立关于页：版本号 + 检查更新 + 更新日志', (tester) async {
    await _pumpSettings(tester);
    await _scrollToAbout(tester);
    await tester.tap(find.text('关于朝暮Todo'));
    await tester.pumpAndSettle();

    expect(find.byType(AboutPage), findsOneWidget);
    expect(find.text('v$kAppVersion'), findsOneWidget);
    // 版本号后面不再跟构建号，只写版本号
    expect(find.textContaining('构建'), findsNothing);
    expect(find.text('检查更新'), findsOneWidget);
    expect(find.text('更新日志'), findsOneWidget);
    // 开源许可已经从这一页拿掉了
    expect(find.text('开源许可'), findsNothing);
    // 检查更新这一行在关于页里也照常显示当前版本
    expect(find.text('当前版本 $kAppVersion'), findsOneWidget);
  });

  testWidgets('有新版本时，设置入口自己会说出来（横幅关了也不怕）', (tester) async {
    await _pumpSettings(
      tester,
      extraPrefs: {
        'update_checked_at_ms': DateTime.now().millisecondsSinceEpoch,
        'update_latest_result': jsonEncode(_newer),
        // 用户已经把首页横幅关掉了
        'update_ignored_version': '99.0.0',
      },
    );
    await _scrollToAbout(tester);

    expect(find.text('v$kAppVersion · 有新版本 99.0.0'), findsOneWidget);
  });
}
