// 版本检查里几处容易出错、又不依赖网络的纯逻辑。
//
// 网络请求本身不在这里测：真发请求要连服务端，跑测试时会变成不稳定因素。
// 剩下的判断（版本比较、JSON 容错、失败归类、大小格式）才是发版时最容易
// 写错的地方。
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:todo/core/version_check.dart';

void main() {
  group('compareVersions', () {
    test('按数字比较，不按字符串', () {
      // 字符串上 "0.19.10" < "0.19.9"，但 10 段确实比 9 段新 ——
      // 这正是这类检查最经典的错法。
      expect(compareVersions('0.19.10', '0.19.9'), greaterThan(0));
      expect(compareVersions('0.20.0', '0.19.99'), greaterThan(0));
      expect(compareVersions('1.0.0', '0.99.99'), greaterThan(0));
    });

    test('相同返回 0，更旧返回负数', () {
      expect(compareVersions('0.19.8', '0.19.8'), 0);
      expect(compareVersions('0.19.8', '0.19.9'), lessThan(0));
    });

    test('缺段按 0 补，v 前缀忽略', () {
      expect(compareVersions('0.19', '0.19.0'), 0);
      expect(compareVersions('v0.19.9', '0.19.8'), greaterThan(0));
      expect(compareVersions('V0.19.9', '0.19.9'), 0);
    });

    test('带后缀的段只取前面的数字', () {
      expect(compareVersions('0.19.9-beta', '0.19.9'), 0);
      expect(compareVersions('0.19.9+build.3', '0.19.9'), 0);
    });

    test('空串与非法内容不会崩', () {
      expect(compareVersions('', '0.0.1'), lessThan(0));
      expect(compareVersions('abc', '0.0.0'), 0);
    });
  });

  group('UpdateInfo.tryParse', () {
    test('完整字段', () {
      final info = UpdateInfo.tryParse({
        'version': '0.19.9',
        'url': 'https://example.com/zhaomu-todo-0.19.9.apk',
        'size': 47185920,
        'notes': ['修复暂停计时偶尔错乱', '首页横幅更窄了'],
        'page': 'https://example.com/releases/v0.19.9',
        'force': false,
        'publishedAt': '2026-12-06T00:00:00Z',
      });

      expect(info, isNotNull);
      expect(info!.version, '0.19.9');
      expect(info.size, 47185920);
      expect(info.notes, hasLength(2));
      expect(info.force, isFalse);
      expect(info.publishedAt, isNotNull);
    });

    test('缺版本号或下载地址就返回 null', () {
      expect(UpdateInfo.tryParse({'url': 'https://example.com/a.apk'}), isNull);
      expect(UpdateInfo.tryParse({'version': '0.19.9'}), isNull);
      expect(UpdateInfo.tryParse({'version': '  ', 'url': 'https://x/a.apk'}),
          isNull);
    });

    test('说明里的空项和错类型被跳过，不连累整体解析', () {
      final info = UpdateInfo.tryParse({
        'version': '0.19.9',
        'url': 'https://example.com/a.apk',
        'notes': ['', '  ', null, 42, '真的条目'],
        'size': 'not-a-number',
      });

      expect(info, isNotNull);
      expect(info!.notes, ['42', '真的条目']);
      expect(info.size, isNull);
    });

    test('缓存往返不丢关键字段', () {
      const original = UpdateInfo(
        version: '0.19.9',
        url: 'https://example.com/a.apk',
        size: 1024,
        notes: ['一条说明'],
        detail: [
          UpdateNoteBlock(UpdateNoteKind.section, '新功能'),
          UpdateNoteBlock(UpdateNoteKind.item, '一条具体改动'),
        ],
        page: 'https://example.com/releases/v0.19.9',
        force: true,
      );
      final restored = UpdateInfo.tryParse(original.toJson());

      expect(restored, isNotNull);
      expect(restored!.version, original.version);
      expect(restored.url, original.url);
      expect(restored.size, original.size);
      expect(restored.notes, original.notes);
      expect(restored.force, isTrue);
      // 离线时也要能弹出整篇说明：detail 必须一起缓存
      expect(restored.detail, hasLength(2));
      expect(restored.detail.first.kind, UpdateNoteKind.section);
      expect(restored.detail.last.text, '一条具体改动');
    });

    test('整篇说明缺字段、类型不认识都不该连累解析', () {
      final info = UpdateInfo.tryParse({
        'version': '0.19.9',
        'url': 'https://example.com/a.apk',
        'detail': [
          {'kind': 'section', 'text': '新功能'},
          // 服务端以后加了新类型：当普通段落读，别整条丢掉
          {'kind': 'future_kind', 'text': '以后才有的一种段落'},
          {'kind': 'item', 'text': '   '},
          {'kind': 'item'},
          'not-an-object',
          null,
        ],
      });

      expect(info, isNotNull);
      expect(info!.detail, hasLength(2));
      expect(info.detail.first.kind, UpdateNoteKind.section);
      expect(info.detail.last.kind, UpdateNoteKind.text);
      expect(info.detailItemCount, 0);
    });
  });

  group('formatUpdateSize', () {
    test('MB 与 KB', () {
      expect(formatUpdateSize(45 * 1024 * 1024), '45 MB');
      expect(formatUpdateSize(5 * 1024 * 1024 + 512 * 1024), '5.5 MB');
      expect(formatUpdateSize(400 * 1024), '400 KB');
    });

    test('未知大小不显示 0', () {
      expect(formatUpdateSize(null), '');
      expect(formatUpdateSize(0), '');
      expect(formatUpdateSize(-1), '');
    });
  });

  group('UpdateCheckState', () {
    const newer =
        UpdateInfo(version: '99.0.0', url: 'https://example.com/a.apk');

    test('比当前新才算有更新', () {
      expect(
        const UpdateCheckState(latest: newer).hasUpdate,
        isTrue,
      );
      // 与当前版本相同：不提示（用户可能装的就是最新版）
      expect(
        const UpdateCheckState(
          latest:
              UpdateInfo(version: '0.0.1', url: 'https://example.com/a.apk'),
        ).hasUpdate,
        isFalse,
      );
      expect(const UpdateCheckState().hasUpdate, isFalse);
    });

    test('关掉横幅后仍算有更新，只是不显示横幅', () {
      const state = UpdateCheckState(latest: newer, dismissed: true);
      expect(state.hasUpdate, isTrue);
      expect(state.showBanner, isFalse);
      // 关的只是横幅：自动弹窗照旧 —— 每天该提醒还是会提醒
      expect(state.shouldAutoPrompt, isTrue);

      const visible = UpdateCheckState(latest: newer);
      expect(visible.showBanner, isTrue);
    });

    test('error 为空才算成功', () {
      expect(const UpdateCheckState().failed, isFalse);
      expect(
        const UpdateCheckState(error: UpdateCheckError.network).failed,
        isTrue,
      );
    });

    test('copyWith 能清掉上次的失败原因', () {
      const failed =
          UpdateCheckState(error: UpdateCheckError.network, checking: false);
      // 传 null 清不掉（`??` 的语义），必须走 clearError
      expect(failed.copyWith().failed, isTrue);
      expect(failed.copyWith(clearError: true).failed, isFalse);
    });

    test('「今天不再提醒」只压住当天，横幅一起收起', () {
      final today = UpdateCheckState(
        latest: newer,
        mutedOn: dayKey(DateTime.now()),
      );
      expect(today.mutedToday, isTrue);
      // 用户说的是「今天别主动提醒我」，横幅紧接着又挂在页顶上等于没听他的
      expect(today.showBanner, isFalse);
      expect(today.shouldAutoPrompt, isFalse);
      // 但「有新版本」这件事本身没被否认
      expect(today.hasUpdate, isTrue);

      // 昨天点的不算：到第二天零点就该恢复提醒，不是「从此刻起 24 小时」
      final yesterday = UpdateCheckState(
        latest: newer,
        mutedOn: dayKey(DateTime.now().subtract(const Duration(days: 1))),
      );
      expect(yesterday.mutedToday, isFalse);
      expect(yesterday.showBanner, isTrue);
      expect(yesterday.shouldAutoPrompt, isTrue);
    });

    test('「稍后」只压住这一次，横幅照旧', () {
      const state = UpdateCheckState(latest: newer, snoozed: true);
      expect(state.shouldAutoPrompt, isFalse);
      // 推迟的是决策，不是提醒：横幅还在，用户随时能回来点
      expect(state.showBanner, isTrue);
      // 而且不落盘 —— 这个字段只活在本次进程里
      expect(state.copyWith(snoozed: true).snoozed, isTrue);
    });

    test('「忽略此版本」压住这一版所有主动提醒，新版一来就恢复', () {
      final state = UpdateCheckState(
        latest: newer,
        skippedVersion: newer.version,
      );
      expect(state.skipped, isTrue);
      // 弹窗、横幅、红点全停 —— 用户说的是「这一版别再催」，
      // 留个常亮的红点等于没听他的
      expect(state.shouldAutoPrompt, isFalse);
      expect(state.showBanner, isFalse);
      expect(state.showUpdateHint, isFalse);
      // 但事实不否认：手动「检查更新」仍查得到这一版
      expect(state.hasUpdate, isTrue);

      // 只认这一版：服务端发了更新的版本（忽略记录对不上），提醒全部恢复
      const next = UpdateInfo(
        version: '99.0.1',
        url: 'https://example.com/a.apk',
      );
      final upgraded = UpdateCheckState(
        latest: next,
        skippedVersion: newer.version,
      );
      expect(upgraded.skipped, isFalse);
      expect(upgraded.shouldAutoPrompt, isTrue);
      expect(upgraded.showBanner, isTrue);
      expect(upgraded.showUpdateHint, isTrue);
    });

    test('没有新版本时怎么点都不该弹', () {
      const state = UpdateCheckState(
        latest: UpdateInfo(version: '0.0.1', url: 'https://example.com/a.apk'),
      );
      expect(state.shouldAutoPrompt, isFalse);
      expect(const UpdateCheckState().shouldAutoPrompt, isFalse);
    });

    test('dayKey 按月日补零', () {
      expect(dayKey(DateTime(2026, 1, 5)), '2026-01-05');
      expect(dayKey(DateTime(2026, 12, 31)), '2026-12-31');
    });
  });

  group('classifyCheckFailure', () {
    test('超时与连接失败算没网', () {
      expect(
        classifyCheckFailure(TimeoutException('6s')),
        UpdateCheckError.network,
      );
      expect(
        classifyCheckFailure(SocketException('failed host lookup')),
        UpdateCheckError.network,
      );
      // http 会把底层 SocketException 包成这个，类型判断不能只认前两个
      expect(
        classifyCheckFailure(
          http.ClientException('Connection closed before full header'),
        ),
        UpdateCheckError.network,
      );
    });

    test('其余（状态码、解析失败）算服务器问题', () {
      expect(
        classifyCheckFailure(FormatException('status 503')),
        UpdateCheckError.server,
      );
    });
  });

  group('formatCheckedAgo', () {
    final now = DateTime(2026, 12, 6, 12);

    test('越近说得越具体', () {
      expect(
          formatCheckedAgo(now.subtract(const Duration(seconds: 20)), now: now),
          '刚刚');
      expect(
          formatCheckedAgo(now.subtract(const Duration(minutes: 3)), now: now),
          '3 分钟前');
      expect(formatCheckedAgo(now.subtract(const Duration(hours: 5)), now: now),
          '5 小时前');
      expect(formatCheckedAgo(DateTime(2026, 12, 5, 12), now: now), '昨天');
      expect(formatCheckedAgo(DateTime(2026, 12, 2, 12), now: now), '4 天前');
    });

    test('没有记录、时钟回跳都不出怪话', () {
      expect(formatCheckedAgo(null), '');
      expect(
        formatCheckedAgo(now.add(const Duration(minutes: 5)), now: now),
        '刚刚',
      );
    });

    test('超过一个月直接给日期', () {
      expect(formatCheckedAgo(DateTime(2026, 9, 8), now: now), '2026-09-08');
    });
  });
}
