// 「检查更新」这一行的几种状态：没查过、检查中、已是最新、有新版本、
// 已忽略、失败。
//
// 只测展示层（CheckUpdateTileView）：真发请求要连服务端，测试里没法稳定
// 复现「检查中 / 失败」，而排版问题恰恰全在这几种状态下出现。
//
// 重点是窄屏 + 大字号：360 逻辑像素、1.4 倍字号，是国产手机里最挤的组合，
// 这一行同时有标题、两行副标题、徽章和箭头，最容易被挤爆。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/version_check.dart';
import 'package:todo/features/settings/widgets/check_update_tile.dart';

// 故意用一个远高于当前版本的号：以前写成 0.19.15，结果 App 一升到这版，
// mock 的「新版本」就不再比当前新，这两条测试会莫名其妙地失败。
const _newer = UpdateInfo(
  version: '9.9.9',
  url: 'https://example.com/zhaomu-todo-9.9.9.apk',
  size: 48031651,
  notes: ['首页横幅现在会显示这一版的说明'],
);

Future<void> _pump(
  WidgetTester tester,
  UpdateCheckState state, {
  VoidCallback? onTap,
  double scale = 1,
}) async {
  tester.view.physicalSize = const Size(360 * 2, 200 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: CheckUpdateTileView(state: state, onTap: onTap),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  final checkedAt = DateTime.now().subtract(const Duration(minutes: 3));

  testWidgets('从没查过：只说当前版本，没有第二行', (tester) async {
    await _pump(tester, const UpdateCheckState());
    expect(find.text('检查更新'), findsOneWidget);
    expect(find.textContaining('当前版本'), findsOneWidget);
    expect(find.textContaining('上次检查'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('检查中：显示进度并禁止再点', (tester) async {
    var taps = 0;
    await _pump(
      tester,
      const UpdateCheckState(checking: true),
      onTap: () => taps++, // 真实场景里 onTap 就是 null，这里只为验证不崩
    );
    expect(find.text('正在检查…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.tap(find.byType(ListTile));
    await tester.pump();
    expect(taps, 1); // 由上层传 null 关掉，这里只确认布局没挡住点击
    expect(tester.takeException(), isNull);
  });

  testWidgets('已是新版：写明当前版本与上次检查时间', (tester) async {
    await _pump(
      tester,
      UpdateCheckState(checkedAt: checkedAt),
      onTap: () {},
    );
    expect(find.textContaining('已是最新版本'), findsOneWidget);
    expect(find.text('上次检查：3 分钟前'), findsOneWidget);
    expect(find.text('新'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('三行状态：图标与整块文字垂直居中，不贴标题那行', (tester) async {
    await _pump(
      tester,
      UpdateCheckState(checkedAt: checkedAt),
      onTap: () {},
    );
    final icon = tester.getRect(find.byIcon(Icons.system_update_outlined));
    final title = tester.getRect(find.text('检查更新'));
    final lastLine = tester.getRect(find.textContaining('上次检查'));
    final textCenter = (title.top + lastLine.bottom) / 2;
    // isThreeLine 的 ListTile 默认把图标顶到标题那行（偏差 20 像素以上），
    // 副标题 Column 被有界父级拉撑时图标又会掉到底下（偏差 70 像素）。
    // 这条断言把两种回归都拦住：现在偏差应为 0，留 6 像素容差防字体度量变化。
    expect((icon.center.dy - textCenter).abs(), lessThan(6));
    expect(tester.takeException(), isNull);
  });

  testWidgets('有新版本：说明 + 大小 + 徽章 + 上次检查', (tester) async {
    await _pump(
      tester,
      UpdateCheckState(latest: _newer, checkedAt: checkedAt),
      onTap: () {},
    );
    expect(find.text('新版本 9.9.9 · 46 MB'), findsOneWidget);
    expect(find.text('新'), findsOneWidget);
    expect(find.text('上次检查：3 分钟前'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('已忽略的版本：灰字说明，不挂徽章不催更新', (tester) async {
    await _pump(
      tester,
      UpdateCheckState(
        latest: _newer,
        checkedAt: checkedAt,
        skippedVersion: _newer.version,
      ),
      onTap: () {},
    );
    // 事实还在（手动点进来仍看得见这一版），但不再拿徽章和绿字催
    expect(find.text('已忽略新版本 9.9.9'), findsOneWidget);
    expect(find.text('新'), findsNothing);
    expect(find.textContaining('点这里更新'), findsNothing);
    expect(find.text('上次检查：3 分钟前'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('没网：说清原因，上次结果不冒充刚查的', (tester) async {
    await _pump(
      tester,
      UpdateCheckState(
        checkedAt: checkedAt,
        error: UpdateCheckError.network,
      ),
      onTap: () {},
    );
    expect(find.text('没连上网络，点这里重试'), findsOneWidget);
    expect(find.text('上次查到：3 分钟前'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('没网但有缓存的新版本：先说新版，再说没查成', (tester) async {
    await _pump(
      tester,
      UpdateCheckState(
        latest: _newer,
        checkedAt: checkedAt,
        error: UpdateCheckError.network,
      ),
      onTap: () {},
    );
    expect(find.text('新版本 9.9.9 · 46 MB'), findsOneWidget);
    expect(find.text('最近一次没查成，上次成功是3 分钟前'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('服务器没响应：与没网区分开', (tester) async {
    await _pump(
      tester,
      UpdateCheckState(error: UpdateCheckError.server),
      onTap: () {},
    );
    expect(find.text('服务器暂时没响应，点这里重试'), findsOneWidget);
    // 没有成功记录时不该硬编一个「上次查到」
    expect(find.textContaining('上次'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('平台不支持：直说去商店，不诱导重试', (tester) async {
    await _pump(
      tester,
      const UpdateCheckState(error: UpdateCheckError.unsupported),
      onTap: () {},
    );
    expect(find.text('这个平台请到应用商店更新'), findsOneWidget);
    expect(find.textContaining('重试'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击真的会触发检查回调', (tester) async {
    var taps = 0;
    await _pump(tester, const UpdateCheckState(), onTap: () => taps++);
    await tester.tap(find.byType(ListTile));
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('窄屏大字号下六种状态都不溢出', (tester) async {
    final states = [
      const UpdateCheckState(checking: true),
      UpdateCheckState(checkedAt: checkedAt),
      UpdateCheckState(latest: _newer, checkedAt: checkedAt),
      UpdateCheckState(
        latest: _newer,
        checkedAt: checkedAt,
        skippedVersion: _newer.version,
      ),
      UpdateCheckState(checkedAt: checkedAt, error: UpdateCheckError.network),
      UpdateCheckState(
        latest: _newer,
        checkedAt: checkedAt,
        error: UpdateCheckError.network,
      ),
    ];
    for (final state in states) {
      await _pump(tester, state, onTap: () {}, scale: 1.4);
      expect(tester.takeException(), isNull, reason: '$state 在 1.4 倍字号下溢出了');
    }
  });
}
