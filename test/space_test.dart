// 「空间」的隔离规则：本机一份、每个账号一份，互不串数据。
//
// 这几条是这次改动的核心承诺：
// * 老用户升级后数据还在（老库原地当账号空间，本机另起空库）；
// * 每个账号的同步配置、备份目录、图片目录各用各的；
// * 本机数据搬进账号时按 id 去重，同一条不会变成两条。
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/space.dart';
import 'package:todo/data/space_store.dart';
import 'package:todo/data/space_transfer.dart';
import 'package:todo/data/sync_store.dart';

Future<SharedPreferences> _prefs([Map<String, Object> values = const {}]) async {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

Task _task(String id, String title, DateTime at) => Task(
      id: id,
      title: title,
      notes: '',
      dueAt: null,
      priority: 1,
      done: false,
      deleted: false,
      sortOrder: 1000,
      createdAt: at,
      updatedAt: at,
      completedAt: null,
      recurrence: '',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('首次启动', () {
    test('从没登录过：老库原地当本机空间', () async {
      final prefs = await _prefs();
      final store = SpaceStore(prefs);
      await store.bootstrap();

      final spaces = store.loadAll();
      expect(spaces, hasLength(1));
      expect(spaces.single.id, Space.localId);
      expect(spaces.single.isLocal, isTrue);
      // 老版本唯一的库名，升级后必须继续用，否则用户升级即丢数据。
      expect(spaces.single.dbName, 'qingdan');
      expect(store.loadActive().id, Space.localId);
    });

    test('老用户已登录：老库归账号，本机另起空库', () async {
      final prefs = await _prefs({
        'sync_base_url': 'https://sync.example.com',
        'sync_token': 'token-a',
        'sync_account_name': '张三',
        'sync_last_seq': 42,
        'sync_device_id': 'device-1',
      });
      final store = SpaceStore(prefs);
      await store.bootstrap();

      final active = store.loadActive();
      expect(active.isLocal, isFalse);
      expect(active.accountName, '张三');
      expect(active.dbName, 'qingdan', reason: '老库原地不动');
      expect(active.backupSubdir, isEmpty, reason: '老备份在根目录，继续读写根目录');

      final local = store.loadAll().firstWhere((space) => space.isLocal);
      expect(local.dbName, 'qingdan_local');
      expect(local.backupSubdir, '本机');

      // 老的同步配置整体搬给了账号空间，本机空间是干净的未登录状态。
      expect(prefs.getString('sync_token'), isNull);
      expect(prefs.getString('sync_${active.id}_token'), 'token-a');
      expect(prefs.getInt('sync_${active.id}_last_seq'), 42);
      final localStore = SyncStore(prefs, space: local);
      expect((await localStore.load()).configured, isFalse);
    });
  });

  group('账号空间', () {
    test('同一个账号第二次登录拿到同一个空间', () async {
      final prefs = await _prefs();
      final store = SpaceStore(prefs);
      await store.bootstrap();

      final first = await store.ensureAccount('张三');
      final second = await store.ensureAccount(' 张三 ');
      expect(second.id, first.id);
      expect(first.dbName, startsWith('qingdan_s_'));
      expect(first.backupSubdir, '张三');
      expect(first.attachmentsSubdir, startsWith('spaces/'));
    });

    test('两个账号的目录名撞车时自动加序号', () async {
      final prefs = await _prefs();
      final store = SpaceStore(prefs);
      await store.bootstrap();

      final first = await store.ensureAccount('张三');
      final second = await store.ensureAccount('张三_2');
      expect(second.backupSubdir, isNot(first.backupSubdir));
    });
  });

  group('目录名清洗', () {
    test('去掉文件系统不认的字符', () {
      expect(Space.sanitizeLabel('a/b\\c:d'), 'a_b_c_d');
      expect(Space.sanitizeLabel('   '), '账号');
    });

    test('避开会和备份结构撞名的保留字', () {
      expect(Space.sanitizeLabel('attachments'), 'attachments_账号');
      expect(Space.sanitizeLabel('本机'), '本机_账号');
    });
  });

  group('同步配置按空间隔离', () {
    test('账号空间写 token 不影响本机空间', () async {
      final prefs = await _prefs();
      final local = Space.local;
      const account = Space(
        id: 'acct-12345678',
        label: '张三',
        kind: SpaceKind.account,
        accountName: '张三',
        dbName: 'qingdan_s_12345678',
        backupSubdir: '张三',
        attachmentsSubdir: 'spaces/acct-12345678',
      );

      await SyncStore(prefs, space: account)
          .saveEndpoint(baseUrl: 'https://sync.example.com', token: 't');
      await SyncStore(prefs, space: account).saveAccountName('张三');

      expect((await SyncStore(prefs, space: account).load()).token, 't');
      expect((await SyncStore(prefs, space: local).load()).configured, isFalse);
    });
  });

  group('搬家去重', () {
    test('同 id 只留一份：本机较新就覆盖，较旧就跳过', () async {
      final sourceDb = AppDatabase.forTesting(NativeDatabase.memory());
      final targetDb = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() async {
        await sourceDb.close();
        await targetDb.close();
      });

      final older = DateTime(2026, 12, 1, 9);
      final newer = DateTime(2026, 12, 2, 9);
      await sourceDb.into(sourceDb.tasks).insert(_task('a', '本机较新', newer));
      await sourceDb.into(sourceDb.tasks).insert(_task('b', '账号没有', newer));
      await targetDb.into(targetDb.tasks).insert(_task('a', '账号较旧', older));
      await targetDb.into(targetDb.tasks).insert(_task('c', '账号独有', older));

      final transfer = SpaceTransfer(
        source: Space.local,
        sourceDb: sourceDb,
        target: const Space(
          id: 'acct-12345678',
          label: '张三',
          kind: SpaceKind.account,
          accountName: '张三',
          dbName: 'qingdan_s_12345678',
          backupSubdir: '张三',
        ),
        targetDb: targetDb,
      );

      final preview = await transfer.preview();
      expect(preview.taskCount, 2);
      expect(preview.existingTaskCount, 1, reason: '只有 a 是两边都有的');

      final result = await transfer.run();
      expect(result.addedTasks, 1);
      expect(result.updatedTasks, 1);
      expect(result.skippedTasks, 0);

      final rows = await targetDb.select(targetDb.tasks).get();
      expect(rows, hasLength(3));
      expect(
        rows.firstWhere((row) => row.id == 'a').title,
        '本机较新',
        reason: '同一条记录取较新的那份',
      );
      expect(
        rows.firstWhere((row) => row.id == 'c').title,
        '账号独有',
        reason: '账号里本来有的数据不能被动',
      );
    });

    test('重复搬不会翻倍', () async {
      final sourceDb = AppDatabase.forTesting(NativeDatabase.memory());
      final targetDb = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() async {
        await sourceDb.close();
        await targetDb.close();
      });

      final at = DateTime(2026, 12, 1, 9);
      await sourceDb.into(sourceDb.tasks).insert(_task('a', '写周报', at));

      final transfer = SpaceTransfer(
        source: Space.local,
        sourceDb: sourceDb,
        target: const Space(
          id: 'acct-12345678',
          label: '张三',
          kind: SpaceKind.account,
          accountName: '张三',
          dbName: 'qingdan_s_12345678',
          backupSubdir: '张三',
        ),
        targetDb: targetDb,
      );

      await transfer.run();
      final second = await transfer.run();
      expect(second.skippedTasks, 1, reason: '第二次搬应该按 id 跳过');
      expect(await targetDb.select(targetDb.tasks).get(), hasLength(1));
    });
  });
}
