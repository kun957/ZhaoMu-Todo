// 小组件外观设置页：加载默认值、窄屏不溢出、调色板能打开并返回颜色。
//
// 落盘走的是原生通道，测试环境下平台不是 Android，bridge 会安静地返回
// 默认值（见 HomeWidgetBridge.supported）—— 正好用来验证「读不到也不崩」。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/data/widget_appearance.dart';
import 'package:todo/features/settings/widget_appearance_page.dart';

Widget _app() => const MaterialApp(home: WidgetAppearancePage());

/// 固定一块屏幕，测完自动还原（`TestFlutterView.reset`）。
void _sizeTo(WidgetTester tester, Size logical, {double ratio = 3}) {
  tester.view.physicalSize = logical * ratio;
  tester.view.devicePixelRatio = ratio;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('读不到原生设置时显示默认外观，开关和预览都在', (tester) async {
    _sizeTo(tester, const Size(390, 844));
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    expect(find.text('桌面小组件'), findsOneWidget);
    expect(find.text('卡片外观'), findsOneWidget);
    expect(find.text('显示哪些内容'), findsOneWidget);
    // 七个显示开关
    expect(find.text('清单名'), findsOneWidget);
    expect(find.text('排序按钮'), findsOneWidget);
    expect(find.text('日期与条数'), findsOneWidget);
    expect(find.text('新建按钮'), findsOneWidget);
    expect(find.text('设置按钮'), findsOneWidget);
    expect(find.text('行尾日期标签'), findsOneWidget);
    expect(find.text('空清单提示'), findsOneWidget);
    // 还没改过，恢复默认是禁用的（列表是懒加载的，先滚到底）
    await tester.scrollUntilVisible(find.text('恢复默认外观'), 300);
    final reset = tester.widget<ListTile>(
      find.widgetWithText(ListTile, '恢复默认外观'),
    );
    expect(reset.enabled, isFalse);
  });

  testWidgets('关掉「清单名」后预览里不再出现清单胶囊', (tester) async {
    _sizeTo(tester, const Size(390, 844));
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    expect(find.text('今天 ▾'), findsOneWidget);
    await tester.tap(find.text('清单名'));
    await tester.pumpAndSettle();
    expect(find.text('今天 ▾'), findsNothing);
  });

  testWidgets('关掉「设置按钮」后预览里的齿轮一并消失', (tester) async {
    _sizeTo(tester, const Size(390, 844));
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.settings_outlined), findsWidgets);
    // 开关在列表下面，先滚到可见再点（否则点在屏幕外，等于没点）
    await tester.scrollUntilVisible(find.text('设置按钮'), 300);
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置按钮'));
    await tester.pumpAndSettle();
    // 开关本身的小图标还在，卡片预览里那颗齿轮没了
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
  });

  testWidgets('调色板能打开，点确定后当前颜色跟着变', (tester) async {
    _sizeTo(tester, const Size(390, 844));
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    await tester.tap(find.text('卡片底色'));
    await tester.pumpAndSettle();

    // 弹窗里有预设色和三个动作
    expect(find.text('常用颜色'), findsOneWidget);
    expect(find.text('跟随系统深浅'), findsOneWidget);
    expect(find.text('确定'), findsOneWidget);

    // 选第一个预设（纯白）后确定
    await tester.tap(find.byKey(const ValueKey<String>('widget-color-${0xFFFFFFFF}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(find.text('#FFFFFF'), findsOneWidget);
  });

  testWidgets('320 宽的窄屏上预览和滑块不溢出', (tester) async {
    _sizeTo(tester, const Size(320, 640), ratio: 2);
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    // 有溢出时 flutter_test 会把异常记到 takeException 里
    expect(tester.takeException(), isNull);
    expect(find.text('不透明度'), findsOneWidget);
    expect(find.text('文字大小'), findsOneWidget);
  });

  test('默认外观的预览色和卡片设置一致', () {
    final palette = WidgetAppearance.defaults.paletteFor(Brightness.light);
    expect(palette.card, WidgetPalette.light.card);
    expect(palette.accent, WidgetPalette.light.accent);
  });
}
