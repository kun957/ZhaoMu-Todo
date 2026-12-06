// 更新橱窗的布局与按钮语义。
//
// 两个容易出问题的地方：
//   1. 说明有多条时高度会撑破屏幕 —— 中段必须能自己滚，且矮屏下不能顶到边；
//   2. 按钮该出现哪一个 —— 自动弹的才有「今天不再提醒」「忽略此版本」，
//      强制更新一个退路都没有。
//
// 夹具版本号故意写成 0.19.15（不是当前版本 +1 的那一个）：每次发版都会有
// changelog_test 之外的一批用例因为「新版本号不再比当前版本新」而失效，
// 这里留一档余量。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/version_check.dart';
import 'package:todo/features/update/update_dialog.dart';

const _notes = [
  '进 App 就弹更新橱窗，这一版改了什么一眼能看到。',
  '可以选立即更新、稍后更新、今天不再提醒，或者忽略此版本。',
  '自己点「检查更新」时也会弹，但不给收起提醒的按钮。',
  '更新说明从三条变成了五条。',
  '弹窗里能直接跳到完整的更新说明。',
];

const _newer = UpdateInfo(
  version: '0.19.15',
  url: 'https://example.com/zhaomu-todo-0.19.15.apk',
  size: 48031651,
  notes: _notes,
  page: 'https://github.com/kun957/ZhaoMu-Todo/releases/tag/v0.19.15',
);

/// 服务端给了整篇说明的样子：三组、组内还有小标题，条数多到必须滚动。
final _detail = <UpdateNoteBlock>[
  const UpdateNoteBlock(UpdateNoteKind.section, '新功能'),
  const UpdateNoteBlock(UpdateNoteKind.heading, '用自己的网盘同步，不用再部署服务器'),
  ...List.generate(
    8,
    (i) => UpdateNoteBlock(UpdateNoteKind.item, '网盘同步第 ${i + 1} 条改动，写长一点好把高度撑起来。'),
  ),
  const UpdateNoteBlock(UpdateNoteKind.section, '优化'),
  ...List.generate(
    7,
    (i) => UpdateNoteBlock(UpdateNoteKind.item, '优化第 ${i + 1} 条，同样写得长一点。'),
  ),
  const UpdateNoteBlock(UpdateNoteKind.section, '修复'),
  ...List.generate(
    6,
    (i) => UpdateNoteBlock(UpdateNoteKind.item, '修复第 ${i + 1} 条，说明写得长一点。'),
  ),
];

final _detailed = UpdateInfo(
  version: '0.19.15',
  url: 'https://example.com/zhaomu-todo-0.19.15.apk',
  size: 48031651,
  notes: _notes,
  detail: _detail,
  page: 'https://github.com/kun957/ZhaoMu-Todo/releases/tag/v0.19.15',
);

/// 弹一次橱窗，返回用户的选择；同时把「有没有溢出」交给调用方检查。
Future<UpdateAction?> _open(
  WidgetTester tester, {
  required bool autoPrompted,
  UpdateInfo info = _newer,
  bool stale = false,
  double scale = 1,
  Size size = const Size(360 * 2, 720 * 2),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  UpdateAction? action;
  var opened = false;

  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () async {
                opened = true;
                action = await showUpdateDialog(
                  context,
                  info,
                  autoPrompted: autoPrompted,
                  stale: stale,
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  expect(opened, isTrue);
  return action;
}

void main() {
  testWidgets('自动弹的橱窗：标题、版本号、说明、四个按钮', (tester) async {
    await _open(tester, autoPrompted: true);

    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.text('v0.19.15'), findsOneWidget);
    expect(find.text('这一版更新了什么'), findsOneWidget);
    // 说明条目全都在树里（内容多时中段滚动，但不该被截断丢掉）
    for (final note in _notes) {
      expect(find.text(note), findsOneWidget);
    }

    expect(find.text('立即更新'), findsOneWidget);
    expect(find.text('稍后更新'), findsOneWidget);
    expect(find.text('今天不再提醒'), findsOneWidget);
    expect(find.text('忽略此版本'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('手动检查的橱窗：不给收起提醒的按钮', (tester) async {
    await _open(tester, autoPrompted: false);

    expect(find.text('立即更新'), findsOneWidget);
    expect(find.text('稍后更新'), findsOneWidget);
    // 用户自己点的检查，再给一个「今天别提醒我」「忽略此版本」
    // 等于把刚按的按钮按废
    expect(find.text('今天不再提醒'), findsNothing);
    expect(find.text('忽略此版本'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点「立即更新」返回 download', (tester) async {
    UpdateAction? got;
    var reported = false;
    // 直接调 showUpdateDialog 拿返回值，不经过 _open 的封装
    tester.view.physicalSize = const Size(360 * 2, 720 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                got = await showUpdateDialog(
                  context,
                  _newer,
                  autoPrompted: true,
                );
                reported = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();

    expect(reported, isTrue);
    expect(got, UpdateAction.download);
  });

  testWidgets('点「稍后更新」返回 later', (tester) async {
    final got = await _openAndTap(tester, '稍后更新');
    expect(got, UpdateAction.later);
  });

  testWidgets('点「今天不再提醒」返回 muteToday', (tester) async {
    final got = await _openAndTap(tester, '今天不再提醒');
    expect(got, UpdateAction.muteToday);
  });

  testWidgets('点「忽略此版本」返回 ignoreVersion', (tester) async {
    final got = await _openAndTap(tester, '忽略此版本');
    expect(got, UpdateAction.ignoreVersion);
  });

  testWidgets('强制更新：只留一条路，且点外部关不掉', (tester) async {
    const forced = UpdateInfo(
      version: '0.19.15',
      url: 'https://example.com/a.apk',
      notes: ['这一版把同步协议换掉了，旧版本已经连不上服务器。'],
      force: true,
    );
    await _open(tester, autoPrompted: true, info: forced);

    expect(find.text('立即更新'), findsOneWidget);
    expect(find.text('稍后更新'), findsNothing);
    expect(find.text('今天不再提醒'), findsNothing);
    expect(find.text('忽略此版本'), findsNothing);
    // 强制更新底部要说明「为什么没有退路」，且不能只说「必须更新」不讲后果
    expect(find.textContaining('需要更新后才能继续使用'), findsOneWidget);

    // barrierDismissible 为 false：点空白处（0,0 在对话框外）不该关掉
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本'), findsOneWidget);
  });

  testWidgets('没有说明时给出兜底文案，不留白', (tester) async {
    const bare = UpdateInfo(version: '0.19.15', url: 'https://example.com/a.apk');
    await _open(tester, autoPrompted: true, info: bare);

    expect(find.text('这一版改了什么'), findsOneWidget);
    expect(find.textContaining('没带更新说明'), findsOneWidget);
    // 没有 Release 页就不该出现浏览器入口这个死链接
    expect(find.text('在浏览器里看完整说明'), findsNothing);
  });

  testWidgets('整篇说明按分组摊开，下滑就能读完，不用点链接', (tester) async {
    await _open(tester, autoPrompted: true, info: _detailed);

    // 分组标题与组内小标题都在
    expect(find.text('新功能'), findsOneWidget);
    expect(find.text('优化'), findsOneWidget);
    expect(find.text('修复'), findsOneWidget);
    expect(find.text('用自己的网盘同步，不用再部署服务器'), findsOneWidget);
    // 条数写在标题右侧：用户先知道一共多少条，才有动力往下滑
    expect(find.text('共 21 项'), findsOneWidget);
    // 内容已经在弹窗里了，不该再挂一个「去浏览器看」的链接
    expect(find.text('在浏览器里看完整说明'), findsNothing);

    // 最后一条一开始在屏幕外（滚动视口外），滑下去能读到
    final last = find.text('修复第 6 条，说明写得长一点。');
    expect(last, findsOneWidget);
    expect(last.hitTestable(), findsNothing);

    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(last.hitTestable(), findsOneWidget);
  });

  testWidgets('整篇说明撑满时按钮仍在屏幕里', (tester) async {
    // 矮屏 + 二十多条：中段滚起来，底部按钮不能被顶出去
    await _open(
      tester,
      autoPrompted: true,
      info: _detailed,
      size: const Size(360 * 2, 420 * 2),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('立即更新'), findsOneWidget);
    expect(find.text('稍后更新'), findsOneWidget);
  });

  testWidgets('说明多到撑满时要能滚，不能溢出', (tester) async {
    // 矮屏（横屏 / 分屏）+ 8 条说明：最坏情况
    await _open(
      tester,
      autoPrompted: true,
      info: UpdateInfo(
        version: '0.19.15',
        url: 'https://example.com/a.apk',
        notes: List.generate(8, (i) => '第 ${i + 1} 条更新说明，写长一点好把高度撑起来。'),
        page: 'https://example.com/release',
      ),
      size: const Size(360 * 2, 420 * 2),
    );

    expect(tester.takeException(), isNull);
    // 按钮永远在屏幕里：中段滚动，底部不能被挤出去
    expect(find.text('立即更新'), findsOneWidget);
  });

  testWidgets('360 宽 + 1.4 倍字号不溢出', (tester) async {
    await _open(tester, autoPrompted: true, scale: 1.4);
    expect(tester.takeException(), isNull);
    expect(find.text('立即更新'), findsOneWidget);
  });

  testWidgets('这份是上次查到的会说清楚', (tester) async {
    await _open(tester, autoPrompted: true, stale: true);
    expect(find.textContaining('上次查到的版本'), findsOneWidget);
  });
}

/// 弹一次并点某个按钮，返回选择。
Future<UpdateAction?> _openAndTap(WidgetTester tester, String label) async {
  tester.view.physicalSize = const Size(360 * 2, 720 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  UpdateAction? got;
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              got = await showUpdateDialog(context, _newer, autoPrompted: true);
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
  return got;
}
