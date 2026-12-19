// 更新日志的几处一致性：版本号与 pubspec 同步、从新到旧、每条都有内容。
//
// 版本号在 core/changelog.dart 里另存了一份常量（Dart 读不到 pubspec），
// 这里读 pubspec 兜住「发版忘了改」的情况。
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/changelog.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/features/settings/changelog_page.dart';
import 'package:todo/features/settings/settings_page.dart';

List<int> _parse(String version) => version.split('.').map(int.parse).toList();

/// 逐段比较版本号：a 新于 b 时返回正数。
int _compareVersions(String a, String b) {
  final pa = _parse(a);
  final pb = _parse(b);
  for (var i = 0; i < pa.length; i++) {
    final diff = pa[i] - pb[i];
    if (diff != 0) return diff;
  }
  return 0;
}

void main() {
  test('版本号与 pubspec 一致', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)', multiLine: true)
        .firstMatch(pubspec);
    expect(match, isNotNull, reason: 'pubspec.yaml 里找不到 version: x.y.z+n');
    expect(match!.group(1), kAppVersion);
    expect(int.parse(match.group(2)!), kAppBuild);
  });

  test('最新一条就是当前版本', () {
    expect(kChangelog.first.version, kAppVersion);
  });

  test('按版本从新到旧排列，且没有重复', () {
    for (var i = 1; i < kChangelog.length; i++) {
      expect(
        _compareVersions(kChangelog[i - 1].version, kChangelog[i].version),
        greaterThan(0),
        reason: '${kChangelog[i - 1].version} 应新于 ${kChangelog[i].version}',
      );
    }
    final versions = kChangelog.map((entry) => entry.version).toSet();
    expect(versions.length, kChangelog.length, reason: '版本号不能重复');
  });

  test('每条记录的字段都完整', () {
    final datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');
    for (final entry in kChangelog) {
      expect(entry.version, matches(RegExp(r'^\d+\.\d+\.\d+$')));
      expect(entry.date, matches(datePattern), reason: entry.version);
      expect(entry.title.trim(), isNotEmpty, reason: entry.version);
      expect(entry.items, isNotEmpty, reason: entry.version);
      for (final item in entry.items) {
        expect(item.text.trim(), isNotEmpty, reason: entry.version);
      }
    }
  });

  // 分组规则和发版脚本共用一套段名；顺序写反了 App 里和 Release 页就对不上。
  test('分组标题用的是发版脚本那三个段名', () {
    expect(
      ChangeKind.values.map((kind) => kind.label).toList(),
      ['新功能', '优化', '修复'],
    );
  });

  testWidgets('老版本也按同样的规则分组，类型顺序不受条目书写顺序影响', (tester) async {
    tester.view.physicalSize = const Size(800, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 故意把 fix 写在最前面：卡片应该按「新功能 → 优化 → 修复」重排。
    // 第二版整版只有一条修复，标题照样要留着。
    const entries = [
      ChangelogEntry(
        version: '9.9.9',
        date: '2026-01-01',
        title: '三种都有',
        items: [
          ChangeItem(ChangeKind.fix, '修了一点'),
          ChangeItem(ChangeKind.feature, '加了个功能'),
          ChangeItem(ChangeKind.improve, '调了一下'),
        ],
      ),
      ChangelogEntry(
        version: '9.9.8',
        date: '2026-01-01',
        title: '只有修复',
        items: [ChangeItem(ChangeKind.fix, '只修了一个')],
      ),
    ];

    await tester.pumpWidget(
      const MaterialApp(home: ChangelogPage(entries: entries)),
    );

    expect(find.text('新功能'), findsOneWidget);
    expect(find.text('优化'), findsOneWidget);
    expect(find.text('修复'), findsNWidgets(2));

    final newY = tester.getTopLeft(find.text('新功能')).dy;
    final improveY = tester.getTopLeft(find.text('优化')).dy;
    final fixY = tester.getTopLeft(find.text('修复').first).dy;
    expect(newY, lessThan(improveY));
    expect(improveY, lessThan(fixY));
  });

  test('首次安装记为已读，不会一打开就提示有新版本', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await ChangelogSeenController.ensureInitialized(prefs);
    expect(prefs.getString('changelog_seen_version'), kAppVersion);

    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    expect(container.read(changelogUnreadProvider), isFalse);
  });

  test('从旧版本升级时算未读，打开后变已读', () async {
    SharedPreferences.setMockInitialValues({'changelog_seen_version': '0.9.0'});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);

    expect(container.read(changelogUnreadProvider), isTrue);

    await container.read(changelogSeenProvider.notifier).markRead();
    expect(container.read(changelogUnreadProvider), isFalse);
    expect(prefs.getString('changelog_seen_version'), kAppVersion);
  });

  testWidgets('更新日志页展示当前版本与最新一版的内容', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: ChangelogPage()));

    // 标题栏副标题 + 最新一张卡片的版本号
    expect(
      find.text('当前 v$kAppVersion · 共 ${kChangelog.length} 个版本'),
      findsOneWidget,
    );
    expect(find.text(kChangelog.first.label), findsOneWidget);
    expect(find.text('当前版本'), findsOneWidget);
    expect(find.text(kChangelog.first.title), findsOneWidget);
  });

  testWidgets('真实数据里每张卡片都带分组标题和小图标', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: ChangelogPage()));

    // 具体哪几组、顺序如何，由上面那条造数据的用例管。最新几版可能只有
    // 修复，首屏未必有「优化」/「新功能」，往下翻到带这些分组的版本再断言。
    // 不用 dragUntilVisible，它要求目标只有一个元素，而分组标题会重复出现。
    for (var i = 0; i < 20 && find.text('优化').evaluate().isEmpty; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
      await tester.pumpAndSettle();
    }
    expect(find.text('优化'), findsWidgets);
    for (var i = 0; i < 20 && find.text('新功能').evaluate().isEmpty; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
      await tester.pumpAndSettle();
    }
    expect(find.text('新功能'), findsWidgets);
    expect(find.byIcon(Icons.auto_awesome_outlined), findsWidgets);
  });

  testWidgets('设置页的更新日志入口能打开页面，并把新版本标记为已读', (tester) async {
    SharedPreferences.setMockInitialValues({'changelog_seen_version': '0.9.0'});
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
    await tester.pump();

    // 路径：设置列表 →「关于朝暮Todo」→ 更新日志
    final about = find.text('关于朝暮Todo');
    await tester.dragUntilVisible(
      about,
      find.byType(Scrollable).first,
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    await tester.tap(about);
    await tester.pumpAndSettle();

    final entry = find.text('更新日志');
    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(find.byType(ChangelogPage), findsOneWidget);
    expect(prefs.getString('changelog_seen_version'), kAppVersion);
  });
}
