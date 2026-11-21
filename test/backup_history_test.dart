// 「上次备份距今多久」的文案与记录。
//
// 这块逻辑直接决定设置页上的提示，文案错一个字都会误导用户，
// 所以把纯函数单拎出来覆盖各种边界。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/data/backup_history.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('describeLastBackup', () {
    final now = DateTime(2026, 11, 18, 9, 30);

    test('从未备份过就明确催一次', () {
      expect(describeLastBackup(null, now), '还没备份过，建议现在导出一份');
    });

    test('一分钟内算「刚刚」', () {
      expect(
        describeLastBackup(now.subtract(const Duration(seconds: 30)), now),
        '刚刚备份过',
      );
    });

    test('分钟级', () {
      expect(
        describeLastBackup(now.subtract(const Duration(minutes: 5)), now),
        '5 分钟前备份',
      );
    });

    test('小时级', () {
      expect(
        describeLastBackup(now.subtract(const Duration(hours: 3)), now),
        '3 小时前备份',
      );
    });

    test('天级', () {
      expect(
        describeLastBackup(now.subtract(const Duration(days: 3)), now),
        '3 天前备份',
      );
    });

    test('超过 30 天改为显示具体日期', () {
      expect(
        describeLastBackup(DateTime(2026, 9, 1, 8, 0), now),
        '上次备份 2026-09-01',
      );
    });

    test('时钟回拨（备份时间落在未来）不显示负数', () {
      expect(
        describeLastBackup(now.add(const Duration(hours: 2)), now),
        '刚刚备份过',
      );
    });
  });

  group('isBackupStale', () {
    final now = DateTime(2026, 11, 18, 9, 30);

    test('从没备份过算过期', () {
      expect(isBackupStale(null, now), isTrue);
    });

    test('6 天前还没到阈值', () {
      expect(
        isBackupStale(now.subtract(const Duration(days: 6)), now),
        isFalse,
      );
    });

    test('满 7 天算过期', () {
      expect(
        isBackupStale(now.subtract(const Duration(days: 7)), now),
        isTrue,
      );
    });
  });

  group('BackupHistory', () {
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    test('record 之后能读回时间与公共目录位置', () async {
      final prefs = await SharedPreferences.getInstance();
      final fixed = DateTime(2026, 11, 18, 9, 30);
      final history = BackupHistory(prefs, now: () => fixed);

      await history.record(publicLocation: 'Documents/朝暮Todo');

      expect(history.lastBackupAt, isNotNull);
      expect(history.lastBackupAt!.isAtSameMomentAs(fixed), isTrue);
      expect(history.lastPublicLocation, 'Documents/朝暮Todo');
    });

    test('只导出到私有目录时，不覆盖已知的公共位置', () async {
      final prefs = await SharedPreferences.getInstance();
      final history = BackupHistory(prefs, now: () => DateTime(2026, 11, 18));

      await history.record(publicLocation: 'Documents/朝暮Todo');
      await history.record();

      expect(history.lastPublicLocation, 'Documents/朝暮Todo');
    });

    test('空白位置不会被当成有效记录', () async {
      final prefs = await SharedPreferences.getInstance();
      final history = BackupHistory(prefs, now: () => DateTime(2026, 11, 18));

      await history.record(publicLocation: '   ');

      expect(history.lastPublicLocation, isNull);
    });
  });
}
