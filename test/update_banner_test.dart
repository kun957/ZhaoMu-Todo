// 首页更新横幅的布局与点击行为。
//
// 重点是「挤不挤爆」：一行里塞了图标、两行文字、一个文字按钮和一个图标按钮，
// 360 宽 + 大字号是最糟的组合。溢出在 Flutter 里是会抛异常的，所以这里
// 显式检查 takeException 为空，别让版式问题等到用户装上才发现。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/version_check.dart';
import 'package:todo/features/tasks/widgets/update_banner.dart';

const _info = UpdateInfo(
  version: '0.19.10',
  url: 'https://example.com/zhaomu-todo-0.19.10.apk',
  notes: ['首页横幅现在会显示这一版的说明，最长能到两行'],
);

Widget _host({
  required Widget banner,
  double scale = 1,
}) {
  return MaterialApp(
    theme: AppTheme.light(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(body: Column(children: [banner])),
  );
}

void _phone(WidgetTester tester, {double width = 360}) {
  tester.view.physicalSize = Size(width * 2, 800 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('360 宽手机上不溢出，并显示版本号与第一条说明', (tester) async {
    _phone(tester);
    await tester.pumpWidget(
      _host(
        banner: UpdateBanner(
          info: _info,
          isFirst: true,
          onOpen: () {},
          onDismiss: () {},
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.textContaining('0.19.10'), findsOneWidget);
    expect(find.textContaining('首页横幅现在会显示'), findsOneWidget);
    expect(find.text('去更新'), findsOneWidget);
  });

  testWidgets('大字号下依然不溢出', (tester) async {
    _phone(tester);
    await tester.pumpWidget(
      _host(
        scale: 1.4,
        banner: UpdateBanner(
          info: _info,
          isFirst: true,
          onOpen: () {},
          onDismiss: () {},
        ),
      ),
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('没有说明时只显示版本号，不会留个空占位', (tester) async {
    _phone(tester);
    await tester.pumpWidget(
      _host(
        banner: UpdateBanner(
          // 服务端走兜底分支时 notes 是空的
          info: const UpdateInfo(
            version: '0.19.10',
            url: 'https://example.com/a.apk',
          ),
          isFirst: true,
          onOpen: () {},
          onDismiss: () {},
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('有新版本 0.19.10'), findsOneWidget);
  });

  testWidgets('点「去更新」和点叉分别回调，互不干扰', (tester) async {
    _phone(tester);
    var opened = 0;
    var dismissed = 0;

    await tester.pumpWidget(
      _host(
        banner: UpdateBanner(
          info: _info,
          isFirst: true,
          onOpen: () => opened++,
          onDismiss: () => dismissed++,
        ),
      ),
    );

    await tester.tap(find.text('去更新'));
    expect(opened, 1);
    expect(dismissed, 0);

    await tester.tap(find.byIcon(Icons.close));
    expect(opened, 1);
    expect(dismissed, 1);
  });
}
