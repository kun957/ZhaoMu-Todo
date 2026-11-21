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

    // 入口在「关于」卡片里，默认视口需要先往下滚
    final entry = find.text('更新日志');
    await tester.dragUntilVisible(
      entry,
      find.byType(Scrollable).first,
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();

    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(find.byType(ChangelogPage), findsOneWidget);
    expect(prefs.getString('changelog_seen_version'), kAppVersion);
  });
}
