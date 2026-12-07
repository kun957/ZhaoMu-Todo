// 跨设备同步联调：在真机 / 模拟器 / Windows 桌面上跑同一份测试。
//
// 用法（先在本机起一个带 0011 迁移的 Worker）：
//
//   # 角色 A：注册一个加密账号、写一条任务、同步上去
//   flutter test integration_test/sync_e2ee_test.dart -d windows ^
//     --dart-define=ROLE=A --dart-define=SYNC_BASE=http://127.0.0.1:8787 ^
//     --dart-define=SYNC_USER=e2e_demo --dart-define=SYNC_PASS=demo-pass-1234 ^
//     --dart-define=SYNC_TASK=task-from-a
//
//   # 角色 B：在另一台设备登录同一账号，同步后必须能解开 A 写的任务，
//   # 并且服务端拉回来的载荷必须是密文。
//   flutter test integration_test/sync_e2ee_test.dart -d emulator-5554 ^
//     --dart-define=ROLE=B --dart-define=SYNC_BASE=http://10.0.2.2:8787 ...
//
// 模拟器是 x86_64，需要临时放开 ABI 排除：
//   $env:ORG_GRADLE_PROJECT_includeAllAbis = "true"
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/sync_client.dart';
import 'package:todo/data/sync_service.dart';
import 'package:todo/data/sync_store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const base = String.fromEnvironment('SYNC_BASE');
  const role = String.fromEnvironment('ROLE', defaultValue: 'A');
  const username = String.fromEnvironment('SYNC_USER');
  const password = String.fromEnvironment('SYNC_PASS');
  const taskId = String.fromEnvironment('SYNC_TASK');
  const title = '加密跨设备任务';

  testWidgets('角色 $role：跨设备同步与加密', (tester) async {
    // 测试绑定默认把 HttpClient 换成永远 400 的假实现，这里要真发请求。
    HttpOverrides.global = null;
    expect(base.isNotEmpty, isTrue, reason: '缺少 --dart-define=SYNC_BASE');
    expect(username.isNotEmpty, isTrue);
    expect(password.isNotEmpty, isTrue);
    expect(taskId.isNotEmpty, isTrue);

    final dir = await Directory.systemTemp.createTemp('todo_e2ee_$role');
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase.forTesting(NativeDatabase(File('${dir.path}/$role.sqlite')));
    final store = SyncStore(prefs);
    final service = SyncService(db: db, store: store);
    addTearDown(() async {
      service.dispose();
      await db.close();
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    final client = SyncClient(baseUrl: base, token: '');
    addTearDown(client.close);

    if (role == 'A') {
      final session = await client.register(
        username: username,
        password: password,
        deviceId: 'device-a',
        deviceName: '设备 A',
      );
      expect(session.e2ee, isTrue, reason: '新账号应默认开启加密');
      expect(session.dekBase64, isNotEmpty, reason: '注册应带回 DEK');

      await store.saveEndpoint(baseUrl: base, token: session.token);
      await store.saveCipher(
        dekBase64: session.dekBase64,
        kdfSalt: session.kdfSalt,
        kdfIterations: session.kdfIterations,
      );
      await store.saveRemoteE2ee(true);

      await db.into(db.tasks).insert(
            Task(
              id: taskId,
              title: title,
              notes: '',
              noteMarkdown: null,
              priority: 1,
              done: false,
              deleted: false,
              sortOrder: 0,
              createdAt: DateTime.now(),
              updatedAt: DateTime.now(),
              recurrence: '',
            ),
          );

      final outcome = await service.sync();
      expect(outcome.pushed, greaterThan(0), reason: '任务应该推上去');

      // 服务端返回的历史累积：载荷必须是封套，且不含明文标题。
      // 注意要用登录后的 token 新建一个客户端 —— register 那个是空 token。
      final authed = SyncClient(baseUrl: base, token: session.token);
      addTearDown(authed.close);
      final pulled = await authed.pull(since: 0, limit: 200);
      final mine = pulled.changes.where((c) => c.id == taskId).toList();
      expect(mine, isNotEmpty);
      final payload = mine.last.payload;
      expect(payload['v'], 2, reason: '服务端存的应该是密文封套');
      expect(jsonEncode(payload), isNot(contains(title)));
    } else if (role == 'M') {
      // 存量账号迁移：先用「明文口令」注册（模拟老服务端建出来的账号），
      // 走一遍「登录 → 明文同步 → 开启加密 → 全量重推 → 历史明文清洗」。
      final legacyResponse = await http.post(
        Uri.parse('$base/account/register'),
        headers: const <String, String>{
          'Content-Type': 'application/json; charset=utf-8',
        },
        body: jsonEncode(<String, String>{
          'username': username,
          'password': password,
          'deviceId': 'device-m',
          'deviceName': '老设备',
        }),
      );
      expect(legacyResponse.statusCode, 200, reason: legacyResponse.body);
      final legacy = AccountSession.fromJson(
        jsonDecode(legacyResponse.body) as Map<String, dynamic>,
      );
      expect(legacy.e2ee, isFalse, reason: '老账号应该是未加密的');

      // 新客户端用 verifier 登录老账号，验证兼容性。
      final session = await client.login(
        identifier: username,
        password: password,
        deviceId: 'device-m',
        deviceName: '老设备',
      );
      expect(session.e2ee, isFalse);

      await store.saveEndpoint(baseUrl: base, token: session.token);
      await db.into(db.tasks).insert(
            Task(
              id: taskId,
              title: title,
              notes: '',
              noteMarkdown: null,
              priority: 1,
              done: false,
              deleted: false,
              sortOrder: 0,
              createdAt: DateTime.now(),
              updatedAt: DateTime.now(),
              recurrence: '',
            ),
          );

      final authed = SyncClient(baseUrl: base, token: session.token);
      addTearDown(authed.close);

      final first = await service.sync();
      expect(first.pushed, greaterThan(0));

      // 迁移前：服务端应该能看到明文。
      final before = await authed.pull(since: 0, limit: 500);
      final beforeRow = before.changes.where((c) => c.id == taskId).last;
      expect(beforeRow.payload['v'], isNull, reason: '迁移前服务端应是明文');

      final material = await authed.enableEncryption(password: password);
      await store.saveCipher(
        dekBase64: material.dekBase64,
        kdfSalt: material.kdfSalt,
        kdfIterations: material.kdfIterations,
      );
      await store.saveRemoteE2ee(true);

      final requeued = await service.requeueAllRows();
      expect(requeued, greaterThan(0), reason: '应该把所有行标脏重推');

      await service.sync();

      // 迁移后：历史累积里不能还留着明文，最新一行必须是封套。
      final after = await authed.pull(since: 0, limit: 500);
      final dump = jsonEncode(<Object?>[
        for (final change in after.changes) change.payload,
      ]);
      expect(dump, isNot(contains(title)), reason: '历史明文必须被清洗掉');
      final latest = after.changes.where((c) => c.id == taskId).last;
      expect(latest.payload['v'], 2, reason: '重推后应该是密文封套');
    } else {
      final session = await client.login(
        identifier: username,
        password: password,
        deviceId: 'device-b',
        deviceName: '设备 B',
      );
      expect(session.e2ee, isTrue, reason: '账号应是加密的');
      expect(session.dekBase64, isNotEmpty, reason: '登录应该能解出 DEK');

      await store.saveEndpoint(baseUrl: base, token: session.token);
      await store.saveCipher(
        dekBase64: session.dekBase64,
        kdfSalt: session.kdfSalt,
        kdfIterations: session.kdfIterations,
      );
      await store.saveRemoteE2ee(true);

      final outcome = await service.sync();
      expect(outcome.pulled, greaterThan(0), reason: '应该拉到 A 的数据');

      final row = await (db.select(db.tasks)..where((t) => t.id.equals(taskId)))
          .getSingleOrNull();
      expect(row, isNotNull, reason: '跨设备应该能看到 A 的任务');
      expect(row!.title, title, reason: '密文应该在本机被正确解开');

      // 再做一次反向写入：B 改一条、推上去，证明确实是双向同步。
      await (db.update(db.tasks)..where((t) => t.id.equals(taskId))).write(
        TasksCompanion(title: Value('设备 B 改过的标题')),
      );
      final pushed = await service.pushPending();
      expect(pushed.pushed, greaterThan(0), reason: 'B 的改动应该能推上去');
    }
  });
}
