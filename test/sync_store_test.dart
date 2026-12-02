// 云同步连接配置的存取：账号名、端点容错、断开时该留什么。
//
// 这几条不变量直接决定「退出登录会不会丢本地数据」：
// * 断开只清连接配置，不碰任务库（任务库根本不在这里）；
// * deviceId 和 HLC 的 lastRev 必须留着，否则重连后会被当成新设备 / 版本戳倒退。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/data/sync_store.dart';

Future<SyncStore> _store() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  return SyncStore(prefs);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('保存账号名后能读回，地址结尾的斜杠会被去掉', () async {
    final store = await _store();
    await store.saveEndpoint(baseUrl: 'https://sync.example.com/', token: ' abc ');
    await store.saveAccountName(' 张三 ');

    final config = await store.load();
    expect(config.baseUrl, 'https://sync.example.com');
    expect(config.token, 'abc');
    expect(config.accountName, '张三');
    expect(config.hasAccount, isTrue);
    expect(config.configured, isTrue);
  });

  test('断开只清连接配置，保留 deviceId 和 lastRev', () async {
    final store = await _store();
    await store.saveEndpoint(baseUrl: 'https://sync.example.com', token: 't');
    await store.saveAccountName('张三');
    await store.saveLastRev('000001900000000000000-00000-abcd');

    final before = await store.load();
    await store.clearEndpoint();
    final after = await store.load();

    expect(after.configured, isFalse);
    expect(after.accountName, isEmpty);
    expect(after.hasAccount, isFalse);
    // 设备 id 不能变：换了它，服务端会把这台设备当成新设备重新算进度。
    expect(after.deviceId, before.deviceId);
    // lastRev 是 HLC 重启后保持单调的依据，清掉会让版本戳可能倒退。
    expect(store.readLastRev(), isNotNull);
  });

  test('地址或同步码缺一个都算未配置', () async {
    final store = await _store();
    await store.saveEndpoint(baseUrl: 'https://sync.example.com', token: '');
    expect((await store.load()).configured, isFalse);

    await store.saveEndpoint(baseUrl: '', token: 't');
    expect((await store.load()).configured, isFalse);
  });

  test('没写协议的地址会补上 https://', () async {
    final store = await _store();
    await store.saveEndpoint(baseUrl: 'sync.example.com', token: 't');
    expect((await store.load()).baseUrl, 'https://sync.example.com');
  });
}
