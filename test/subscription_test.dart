// 专业版订阅：解析、状态判断、离线剩余天数、缓存的存取。
//
// 这几条不变量的共同点是「宁可显示已到期，也不能显示成还能用」——
// 显示错的剩余天数会让用户以为同步还在跑，实际推送早就被服务端拦了。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/data/sync_client.dart';
import 'package:todo/data/sync_store.dart';

Future<SyncStore> _store() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  return SyncStore(prefs);
}

SyncSubscription _sub({
  String plan = 'official',
  String state = 'active',
  int daysLeft = 20,
  bool canPush = true,
}) {
  return SyncSubscription(
    plan: plan,
    state: state,
    expiresAt: DateTime.now().add(Duration(days: daysLeft)),
    daysLeft: daysLeft,
    canPush: canPush,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SyncSubscription.tryParse', () {
    test('正常响应能解析出全部字段', () {
      final sub = SyncSubscription.tryParse(<String, dynamic>{
        'plan': 'official',
        'state': 'trial',
        'expiresAt': 1798761600000,
        'daysLeft': 14,
        'canPush': true,
      });
      expect(sub, isNotNull);
      expect(sub!.plan, 'official');
      expect(sub.state, 'trial');
      expect(sub.daysLeft, 14);
      expect(sub.canPush, isTrue);
      expect(sub.expiresAt, isNotNull);
      expect(sub.isActive, isTrue);
    });

    test('缺 state 视为无效，宁可当成没有订阅信息', () {
      expect(SyncSubscription.tryParse(<String, dynamic>{'daysLeft': 3}), isNull);
    });

    test('非 Map 输入返回 null，不抛异常', () {
      expect(SyncSubscription.tryParse(null), isNull);
      expect(SyncSubscription.tryParse('active'), isNull);
      expect(SyncSubscription.tryParse(42), isNull);
    });

    test('expiresAt 为 0 或缺失时是 null，不当成 1970 年', () {
      final sub = SyncSubscription.tryParse(<String, dynamic>{
        'state': 'expired',
        'expiresAt': 0,
        'daysLeft': 0,
        'canPush': false,
      });
      expect(sub, isNotNull);
      expect(sub!.expiresAt, isNull);
      expect(sub.isExpired, isTrue);
    });
  });

  group('状态判断', () {
    test('7 天内到期才算快到期', () {
      expect(_sub(daysLeft: 8).expiringSoon, isFalse);
      expect(_sub(daysLeft: 7).expiringSoon, isTrue);
      expect(_sub(daysLeft: 1).expiringSoon, isTrue);
    });

    test('宽限期能拉不能推，且不算快到期', () {
      final grace = _sub(state: 'grace', daysLeft: 0, canPush: false);
      expect(grace.expiringSoon, isFalse);
      expect(grace.inGrace, isTrue);
      expect(grace.isActive, isFalse);
      expect(grace.isExpired, isFalse);
      // 宽限期只是「还没锁数据」，不是「还能写」——写进去的东西反正推不上去。
      expect(grace.canPush, isFalse);
    });

    test('expired 状态下 canPush 为 false', () {
      final expired = _sub(state: 'expired', daysLeft: 0, canPush: false);
      expect(expired.isExpired, isTrue);
      expect(expired.canPush, isFalse);
    });

    test('永久授权靠剩余天数识别，不会被当成普通订阅显示', () {
      // 服务端把永久写成 2100 年，剩余天数是万级的。
      expect(_sub(daysLeft: 27000).isPermanent, isTrue);
      expect(_sub(daysLeft: 365).isPermanent, isFalse);
      expect(_sub(daysLeft: 30).isPermanent, isFalse);
    });
  });

  group('到期日文案', () {
    test('按本地日期格式化成 yyyy-MM-dd', () {
      final sub = SyncSubscription(
        plan: 'official',
        state: 'active',
        expiresAt: DateTime(2027, 3, 3, 11, 47, 35),
        daysLeft: 90,
        canPush: true,
      );
      expect(sub.expiryDateText, '2027-03-03');
      expect(sub.expiryShortText, '03-03');
    });

    test('没有到期时间就没有文案，不显示 1970 年', () {
      final sub = SyncSubscription(
        plan: 'official',
        state: 'active',
        expiresAt: null,
        daysLeft: 0,
        canPush: true,
      );
      expect(sub.expiryDateText, isNull);
      expect(sub.expiryShortText, isNull);
    });
  });

  group('SyncConfig.cachedDaysLeft', () {
    test('按到期时间现算，不用缓存那一刻的天数', () {
      final config = SyncConfig(
        subscriptionState: 'active',
        subscriptionExpiresAt: DateTime.now().add(const Duration(days: 3)),
      );
      expect(config.cachedDaysLeft, 3);
    });

    test('已经过了缓存到期时间就返回 0，不显示负数', () {
      final config = SyncConfig(
        subscriptionState: 'active',
        subscriptionExpiresAt: DateTime.now().subtract(const Duration(days: 1)),
      );
      expect(config.cachedDaysLeft, 0);
    });

    test('没有缓存时间就是 0', () {
      expect(const SyncConfig().cachedDaysLeft, 0);
    });
  });

  group('订阅缓存存取', () {
    test('存进去能读回来', () async {
      final store = await _store();
      final expiresAt = DateTime.fromMillisecondsSinceEpoch(1798761600000);
      await store.saveSubscription(state: 'grace', expiresAt: expiresAt);

      final config = await store.load();
      expect(config.subscriptionState, 'grace');
      expect(config.subscriptionExpiresAt, expiresAt);
    });

    test('expiresAt 传 null 会把旧时间戳清掉', () async {
      final store = await _store();
      await store.saveSubscription(
        state: 'active',
        expiresAt: DateTime.now().add(const Duration(days: 5)),
      );
      await store.saveSubscription(state: 'expired', expiresAt: null);

      final config = await store.load();
      expect(config.subscriptionState, 'expired');
      // 留着旧时间会让界面继续显示一个早就不成立的到期日。
      expect(config.subscriptionExpiresAt, isNull);
    });

    test('断开连接要清掉订阅，换账号不会看到上一个的剩余天数', () async {
      final store = await _store();
      await store.saveEndpoint(baseUrl: 'https://sync.example.com', token: 't');
      await store.saveSubscription(
        state: 'active',
        expiresAt: DateTime.now().add(const Duration(days: 20)),
      );

      await store.clearEndpoint();
      final config = await store.load();
      expect(config.subscriptionState, isEmpty);
      expect(config.subscriptionExpiresAt, isNull);
    });

    test('copyWith(clearProgress) 也清订阅', () {
      final config = SyncConfig(
        subscriptionState: 'active',
        subscriptionExpiresAt: DateTime.now(),
      ).copyWith(clearProgress: true);
      expect(config.subscriptionState, isEmpty);
      expect(config.subscriptionExpiresAt, isNull);
    });
  });
}
