// 网盘（WebDAV）同步的回归测试。
//
// 用一个内存版的假网盘（MockClient + 几个 Map）跑完整流程，覆盖：
// 1. 本地改动 → 上传成自己的设备快照，脏行出队、版本戳落库；
// 2. 网盘上另一台设备的快照 → 下载合并进本地；
// 3. 彻底删除之后，另一台设备文件里的旧版本**不能**把任务复活（墓碑）；
// 4. 同一行两边都改过：版本戳更新的赢（LWW）；
// 5. ETag 没变时不再重复下载别人的快照；
// 6. 图片走网盘：上传落成 attachments/<id>.jpg，缺图能拉回来。
//
// 不连真实网盘，也不依赖网络。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/data/attachment_blob_client.dart';
import 'package:todo/data/attachment_sync.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/space.dart';
import 'package:todo/data/sync_store.dart';
import 'package:todo/data/webdav_client.dart';
import 'package:todo/data/webdav_sync.dart';

/// 假网盘：文件、目录、ETag 都放在内存里。
class FakeWebDav {
  FakeWebDav({this.basePath = '/dav'}) {
    dirs.add(basePath);
  }

  final String basePath;

  /// 路径（不带末尾斜杠）→ 内容。
  final Map<String, Uint8List> files = <String, Uint8List>{};
  final Map<String, String> etags = <String, String>{};
  final Set<String> dirs = <String>{};

  /// 对「已经存在的目录」再 MKCOL 时返回什么。
  ///
  /// 默认 201（宽松）。坚果云这类网盘可能返回 403，把它设成 403 就能验证
  /// 我们不会因为「重复建自己已经建好的目录」而误报没权限。
  int existingDirMkcolStatus = 201;

  /// 统计，用来断言「该省的网络请求真的省了」。
  int getCount = 0;

  /// 真正返回了字节的 GET 次数（304 不算）。用来验证「没变就不重下」。
  int fullGetCount = 0;
  int putCount = 0;

  late final MockClient client = MockClient(_handle);

  /// 预置一份别的设备写好的快照。
  void seedSnapshot(String deviceId, List<Map<String, dynamic>> rows, {
    String space = 'local',
  }) {
    final path = '$basePath/zhaomu/devices/$deviceId.json.gz';
    files[path] = _snapshotBytes(deviceId: deviceId, rows: rows, space: space);
    etags[path] = '"${files.length}"';
  }

  List<String> get filePaths => files.keys.toList(growable: false);

  Uint8List? snapshotOf(String deviceId) =>
      files['$basePath/zhaomu/devices/$deviceId.json.gz'];

  Future<http.Response> _handle(http.Request request) async {
    final path = _trim(request.url.path);
    switch (request.method) {
      case 'MKCOL':
        if (dirs.contains(path)) {
          return http.Response('', existingDirMkcolStatus);
        }
        dirs.add(path);
        return http.Response('', 201);
      case 'PROPFIND':
        return _propfind(path, request.headers['Depth'] ?? '1');
      case 'PUT':
        putCount++;
        files[path] = Uint8List.fromList(request.bodyBytes);
        etags[path] = '"put-$putCount"';
        return http.Response('', 201, headers: <String, String>{
          'etag': etags[path]!,
        });
      case 'GET':
        getCount++;
        final bytes = files[path];
        if (bytes == null) return http.Response('', 404);
        final etag = etags[path] ?? '';
        if (request.headers['If-None-Match'] == etag) {
          return http.Response('', 304, headers: <String, String>{'etag': etag});
        }
        fullGetCount++;
        return http.Response.bytes(bytes, 200, headers: <String, String>{
          'etag': etag,
        });
      case 'DELETE':
        files.remove(path);
        etags.remove(path);
        return http.Response('', 204);
      default:
        return http.Response('', 405);
    }
  }

  http.Response _propfind(String path, String depth) {
    final buffer = StringBuffer(
      '<?xml version="1.0" encoding="utf-8"?>'
      '<d:multistatus xmlns:d="DAV:">',
    );
    void entry(String href, {bool isDir = false, int size = 0, String etag = ''}) {
      buffer.write('<d:response><d:href>$href</d:href><d:propstat><d:prop>');
      if (isDir) {
        buffer.write('<d:resourcetype><d:collection/></d:resourcetype>');
      } else {
        buffer.write('<d:resourcetype/>');
        buffer.write('<d:getcontentlength>$size</d:getcontentlength>');
        if (etag.isNotEmpty) buffer.write('<d:getetag>$etag</d:getetag>');
      }
      buffer.write(
        '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
      );
    }

    // depth 0 查单个文件：真实网盘会返回那一条，用来判断「我的快照还在不在」。
    if (files.containsKey(path)) {
      entry(
        path,
        size: files[path]!.length,
        etag: etags[path] ?? '',
      );
      buffer.write('</d:multistatus>');
      return http.Response(
        buffer.toString(),
        207,
        headers: <String, String>{
          'content-type': 'application/xml; charset=utf-8',
        },
      );
    }

    if (!dirs.contains(path)) {
      return http.Response('', 404);
    }
    entry('$path/', isDir: true);
    if (depth != '0') {
      for (final dir in dirs) {
        if (dir == path) continue;
        if (_parentOf(dir) == path) {
          entry('$dir/', isDir: true);
        }
      }
      for (final entryPath in files.keys) {
        if (_parentOf(entryPath) == path) {
          entry(
            entryPath,
            size: files[entryPath]!.length,
            etag: etags[entryPath] ?? '',
          );
        }
      }
    }
    buffer.write('</d:multistatus>');
    return http.Response(
      buffer.toString(),
      207,
      headers: <String, String>{
        'content-type': 'application/xml; charset=utf-8',
      },
    );
  }

  static String _trim(String path) =>
      path.length > 1 && path.endsWith('/')
          ? path.substring(0, path.length - 1)
          : path;

  static String _parentOf(String path) {
    final index = path.lastIndexOf('/');
    return index <= 0 ? '/' : path.substring(0, index);
  }
}

Uint8List _snapshotBytes({
  required String deviceId,
  required List<Map<String, dynamic>> rows,
  String space = 'local',
}) {
  final payload = <String, Object>{
    'format': 1,
    'space': space,
    'deviceId': deviceId,
    'deviceName': '另一台设备',
    'updatedAt': 1,
    'rows': rows,
  };
  return Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(payload))));
}

Map<String, dynamic> _taskRow({
  required String id,
  required String title,
  required String rev,
  bool deleted = false,
}) =>
    <String, dynamic>{
      'kind': 'task',
      'id': id,
      'rev': rev,
      'deleted': deleted,
      'payload': <String, dynamic>{
        'id': id,
        'title': title,
        'notes': '',
        'noteMarkdown': null,
        'dueAt': '2026-12-05T00:00:00.000',
        'priority': 1,
        'done': false,
        'deleted': deleted,
        'deletedAt': null,
        'sortOrder': 100.0,
        'priorityRank': null,
        'createdAt': '2026-12-01T00:00:00.000',
        'updatedAt': '2026-12-05T00:00:00.000',
        'completedAt': null,
        'recurrence': '',
        'rev': rev,
      },
    };

Task _task(String id, String title) => Task(
      id: id,
      title: title,
      notes: '',
      noteMarkdown: null,
      dueAt: DateTime(2026, 12, 5),
      priority: 1,
      done: false,
      deleted: false,
      deletedAt: null,
      sortOrder: 100,
      priorityRank: null,
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 5),
      completedAt: null,
      recurrence: '',
    );

const String _deviceId = 'device-a';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late FakeWebDav dav;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'sync_mode': 'webdav',
      'sync_webdav_url': 'https://dav.test/dav/',
      'sync_webdav_user': 'me',
      'sync_webdav_password': 'secret',
      'sync_webdav_dir': 'zhaomu',
      'sync_device_id': _deviceId,
    });
    prefs = await SharedPreferences.getInstance();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    dav = FakeWebDav();
  });

  tearDown(() async {
    await db.close();
  });

  WebDavSyncService buildService() {
    return WebDavSyncService(
      db: db,
      store: SyncStore(prefs),
      clientFactory: (endpoint) =>
          WebDavClient(endpoint: endpoint, client: dav.client),
    );
  }

  test('本地新建的任务：同步后写进自己的设备快照，脏行出队', () async {
    final service = buildService();
    addTearDown(service.dispose);

    await db.into(db.tasks).insert(_task('task-1', '本地新建'));
    expect(await db.select(db.syncQueue).get(), hasLength(1));

    final outcome = await service.sync();

    expect(outcome.pushed, 1);
    expect(await db.select(db.syncQueue).get(), isEmpty);
    // 版本戳已经写回：下次同步不会又当成新改动推一遍。
    final rev = await (db.select(db.syncRevisions)
          ..where((r) => r.rowId.equals('task-1')))
        .getSingle();
    expect(rev.rev, isNotEmpty);

    final snapshot = dav.snapshotOf(_deviceId);
    expect(snapshot, isNotNull, reason: '自己的快照要出现在网盘上');
    final decoded = jsonDecode(utf8.decode(gzip.decode(snapshot!))) as Map;
    final rows = (decoded['rows'] as List).cast<Map>();
    expect(rows, hasLength(1));
    expect(rows.first['id'], 'task-1');
    expect(decoded['space'], 'local');
  });

  test('网盘上另一台设备的新任务：拉下来写进本地库', () async {
    const remoteRev = '20261205000000000-00000-deviceb';
    dav.seedSnapshot('device-b', <Map<String, dynamic>>[
      _taskRow(id: 'task-b', title: 'B 设备写的', rev: remoteRev),
    ]);

    final service = buildService();
    addTearDown(service.dispose);

    final outcome = await service.sync();

    expect(outcome.pulled, 1);
    final row = await (db.select(db.tasks)
          ..where((t) => t.id.equals('task-b')))
        .getSingle();
    expect(row.title, 'B 设备写的');
    expect(await db.select(db.syncQueue).get(), isEmpty,
        reason: '刚拉下来的行不能被当成脏行再推回去');
  });

  test('同一条两边都改过：版本戳更新的那份赢', () async {
    const localRev = '20261201000000000-00000-devicea';
    const remoteRev = '20261206000000000-00000-deviceb';

    // 本地那份已经同步过（干净），网盘上的那份更新。
    await db.into(db.tasks).insert(
          _task('task-x', '本地的旧标题'),
        );
    await db.into(db.syncRevisions).insertOnConflictUpdate(
          SyncRevisionsCompanion.insert(
            kind: 'task',
            rowId: 'task-x',
            rev: localRev,
            updatedAt: DateTime(2026, 12, 1),
          ),
        );
    await db.delete(db.syncQueue).go();

    dav.seedSnapshot('device-b', <Map<String, dynamic>>[
      _taskRow(id: 'task-x', title: '云端的新标题', rev: remoteRev),
    ]);

    final service = buildService();
    addTearDown(service.dispose);
    await service.sync();

    final row = await (db.select(db.tasks)
          ..where((t) => t.id.equals('task-x')))
        .getSingle();
    expect(row.title, '云端的新标题');
  });

  test('彻底删除之后，别的设备文件里的旧版本不会把任务复活', () async {
    const rev = '20261201000000000-00000-devicea';

    // 先造一条「已经同步过」的任务。
    await db.into(db.tasks).insert(_task('task-gone', '会被删掉'));
    await db.into(db.syncRevisions).insertOnConflictUpdate(
          SyncRevisionsCompanion.insert(
            kind: 'task',
            rowId: 'task-gone',
            rev: rev,
            updatedAt: DateTime(2026, 12, 1),
          ),
        );
    await db.delete(db.syncQueue).go();

    // 用户彻底删除：业务行没了，触发器留下墓碑。
    await (db.delete(db.tasks)..where((t) => t.id.equals('task-gone'))).go();
    expect(await db.select(db.syncQueue).get(), hasLength(1));

    // 另一台设备还存着删除前的版本（版本戳更旧）。
    dav.seedSnapshot('device-b', <Map<String, dynamic>>[
      _taskRow(id: 'task-gone', title: '删除前的样子', rev: rev),
    ]);

    final service = buildService();
    addTearDown(service.dispose);

    // 第一轮：把墓碑推上去。
    await service.sync();
    expect(await db.select(db.tasks).get(), isEmpty);

    // 第二轮：再拉一次，网盘上那份旧版本依然不该把它插回来。
    await service.sync();
    expect(
      await db.select(db.tasks).get(),
      isEmpty,
      reason: '已经彻底删除的任务不能因为别的设备还留着旧版本就复活',
    );
  });

  test('对方快照没变（ETag 命中 304）时不再重复下载', () async {
    dav.seedSnapshot('device-b', <Map<String, dynamic>>[
      _taskRow(
        id: 'task-b',
        title: 'B 的任务',
        rev: '20261205000000000-00000-deviceb',
      ),
    ]);

    final service = buildService();
    addTearDown(service.dispose);

    await service.sync();
    final firstGets = dav.fullGetCount;
    expect(firstGets, greaterThan(0));

    await service.sync();
    expect(
      dav.fullGetCount,
      firstGets,
      reason: '内容没变时只该发一个 304，不该重新下载整份快照',
    );
  });

  test('内容没变化的第二次同步不会重复上传快照', () async {
    final service = buildService();
    addTearDown(service.dispose);

    await db.into(db.tasks).insert(_task('task-1', '本地新建'));
    await service.sync();
    final firstPuts = dav.putCount;
    expect(firstPuts, 1);

    await service.sync();
    expect(dav.putCount, firstPuts, reason: '什么都没变就不该再 PUT 一次');
  });

  test('别的空间的文件不会被合并进来', () async {
    dav.seedSnapshot(
      'device-b',
      <Map<String, dynamic>>[
        _taskRow(
          id: 'task-other',
          title: '别的空间',
          rev: '20261205000000000-00000-deviceb',
        ),
      ],
      space: 'acct:alice',
    );

    final service = buildService();
    addTearDown(service.dispose);
    await service.sync();

    expect(await db.select(db.tasks).get(), isEmpty);
  });

  // ---------------------------------------------------------------- 配置

  test('配置：网盘字段读写、切回官方时网盘配置单独清掉', () async {
    final store = SyncStore(prefs);
    var config = await store.load();
    expect(config.mode, SyncMode.webdav);
    expect(config.webdavConfigured, isTrue);
    expect(config.webdavUrl, 'https://dav.test/dav/');
    expect(config.webdavEndpoint!.syncDir, 'zhaomu');

    await store.clearWebDav();
    config = await store.load();
    expect(config.mode, SyncMode.server, reason: '断开网盘要切回官方方式');
    expect(config.webdavConfigured, isFalse);
  });

  // ---------------------------------------------------------------- 图片

  test('图片：上传到网盘的 attachments/，缺图时能拉回来', () async {
    const imageId = '11111111-2222-4333-8444-555555555555';
    const imageName = '$imageId.jpg';
    final dir = await Directory.systemTemp.createTemp('todo_webdav_image');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    final sync = AttachmentSync(
      db: db,
      store: SyncStore(prefs),
      webdavClientFactory: (endpoint) =>
          WebDavClient(endpoint: endpoint, client: dav.client),
      attachmentsDir: () async => dir,
    );
    addTearDown(sync.dispose);

    await File('${dir.path}/$imageName').writeAsBytes(<int>[1, 2, 3, 4]);
    await sync.enqueue(id: imageId, fileName: imageName, byteSize: 4);

    final stats = await sync.drain();
    expect(stats.support, BlobSupport.supported);
    expect(stats.pending, 0);
    expect(
      dav.files.containsKey('/dav/zhaomu/attachments/$imageName'),
      isTrue,
      reason: '图片要落成网盘上的一个 JPEG 文件',
    );

    // 换一台设备：本地没有这张图，按文件名把正文引用的图拉回来。
    await File('${dir.path}/$imageName').delete();
    final pulled = await sync.ensureLocal(imageName);
    expect(pulled, isTrue);
    expect(await File('${dir.path}/$imageName').length(), 4);
  });

  test('图片：本地已有同名文件时不再访问网盘', () async {
    const imageId = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';
    const imageName = '$imageId.jpg';
    final dir = await Directory.systemTemp.createTemp('todo_webdav_image2');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    await File('${dir.path}/$imageName').writeAsBytes(<int>[9, 9]);

    final sync = AttachmentSync(
      db: db,
      store: SyncStore(prefs),
      webdavClientFactory: (endpoint) =>
          WebDavClient(endpoint: endpoint, client: dav.client),
      attachmentsDir: () async => dir,
    );
    addTearDown(sync.dispose);

    final before = dav.getCount;
    expect(await sync.ensureLocal(imageName), isTrue);
    expect(dav.getCount, before, reason: '本地已有就不该发请求');
  });

  test('任务行的软删除能通过快照传到另一台设备', () async {
    const rev = '20261201000000000-00000-devicea';
    await db.into(db.tasks).insert(_task('task-d', '要删掉的'));
    await db.into(db.syncRevisions).insertOnConflictUpdate(
          SyncRevisionsCompanion.insert(
            kind: 'task',
            rowId: 'task-d',
            rev: rev,
            updatedAt: DateTime(2026, 12, 1),
          ),
        );
    await db.delete(db.syncQueue).go();

    // 本地软删除（只改业务表，版本戳仍是旧的）。
    await (db.update(db.tasks)..where((t) => t.id.equals('task-d'))).write(
      const TasksCompanion(deleted: Value(true)),
    );

    final service = buildService();
    addTearDown(service.dispose);
    await service.sync();

    final snapshot = dav.snapshotOf(_deviceId);
    final decoded = jsonDecode(utf8.decode(gzip.decode(snapshot!))) as Map;
    final rows = (decoded['rows'] as List).cast<Map>();
    expect(rows.first['deleted'], isTrue);
  });

  // ------------------------------------------------- 权限与诊断

  test('同步目录已经在网盘里建好时，不会重复 MKCOL（也就不会被 403 挡住）', () async {
    // 用户在坚果云网页端自己建好了 zhaomu 和两个子目录。
    dav.dirs.addAll(<String>[
      '/dav/zhaomu',
      '/dav/zhaomu/devices',
      '/dav/zhaomu/attachments',
    ]);
    // 万一还发 MKCOL，服务器会回 403 —— 测试就会失败。
    dav.existingDirMkcolStatus = 403;

    final service = buildService();
    addTearDown(service.dispose);

    final status = await service.testConnection();
    expect(status.deviceCount, 0);
  });

  test('账号密码错（401）和目录不让写（403）给出的提示不一样', () async {
    WebDavClient clientWithStatus(int status) => WebDavClient(
          endpoint: const WebDavEndpoint(
            baseUrl: 'https://dav.test/dav/',
            username: 'me',
            password: 'wrong',
            rootPath: 'zhaomu',
          ),
          client: MockClient((request) async => http.Response('', status)),
        );

    await expectLater(
      () => clientWithStatus(401).list('zhaomu/devices'),
      throwsA(
        predicate<Object?>(
          (error) => '$error'.contains('应用密码'),
          '401 要提示用应用密码，而不是笼统说没权限',
        ),
      ),
    );
    await expectLater(
      () => clientWithStatus(403).list('zhaomu/devices'),
      throwsA(
        predicate<Object?>(
          (error) => '$error'.contains('没有权限'),
          '403 要说明是目录写权限问题',
        ),
      ),
    );
  });

  test('测试连接会真的写一个探针文件，验完删掉', () async {
    final service = buildService();
    addTearDown(service.dispose);

    await service.testConnection();

    expect(
      dav.filePaths.where((path) => path.contains('.zhaomu-probe')),
      isEmpty,
      reason: '探针文件不能留在网盘上',
    );
    expect(dav.putCount, 1, reason: '只该传一次探针');
  });

  test('本机没有数据时也会写一份空快照，网盘上能看到这台设备', () async {
    final service = buildService();
    addTearDown(service.dispose);

    await service.sync();

    final snapshot = dav.snapshotOf(_deviceId);
    expect(
      snapshot,
      isNotNull,
      reason: '「什么都没有」也要留下一个文件，否则用户以为同步没生效',
    );
    final decoded = jsonDecode(utf8.decode(gzip.decode(snapshot!))) as Map;
    expect(decoded['rows'], isEmpty);
    expect(decoded['space'], 'local');
  });

  test('换到新网盘（本地还留着上次的指纹）时，照样会把数据传上去', () async {
    final service = buildService();
    addTearDown(service.dispose);

    await db.into(db.tasks).insert(_task('task-1', '本地新建'));
    await service.sync();
    expect(dav.putCount, 1);

    // 模拟「用户换了一个全新的网盘」：网盘上的文件都没了，但本地记录还在。
    dav.files.clear();
    dav.etags.clear();

    await service.sync();

    expect(
      dav.snapshotOf(_deviceId),
      isNotNull,
      reason: '换了网盘就该重新传，不能因为本地指纹没变就跳过',
    );
    expect(dav.putCount, 2);
  });

  test('换了网盘地址后，上次上传的指纹会被清掉', () async {
    final store = SyncStore(prefs);
    await store.saveWebDav(
      url: 'https://a.test/dav/',
      user: 'me',
      password: 'p',
      dir: 'zhaomu',
    );
    await store.saveWebDavHash('stale-fingerprint');
    expect(store.readWebDavHash(), 'stale-fingerprint');

    await store.saveWebDav(
      url: 'https://b.test/dav/',
      user: 'me',
      password: 'p',
      dir: 'zhaomu',
    );

    expect(store.readWebDavHash(), isEmpty, reason: '旧网盘的指纹不能带到新网盘');
  });

  // ------------------------------------------------- PROPFIND 解析健壮性
  group('PROPFIND 解析', () {
    /// 造一个只回固定 XML 的客户端，验证解析器认得各家网盘的写法。
    WebDavClient clientWith(String xml, {void Function(String)? onPath}) {
      final mock = MockClient((request) async {
        onPath?.call(request.url.toString());
        if (request.method == 'MKCOL') return http.Response('', 201);
        return http.Response(
          xml,
          207,
          headers: <String, String>{
            'content-type': 'application/xml; charset=utf-8',
          },
        );
      });
      return WebDavClient(
        endpoint: const WebDavEndpoint(
          baseUrl: 'https://dav.test/dav/',
          username: 'me',
          password: 'secret',
          rootPath: 'zhaomu',
        ),
        client: mock,
      );
    }

    test('大写 D: 前缀、自闭合标签、HTML 实体都能认', () async {
      const xml = '''<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
    <D:href>/dav/zhaomu/devices/</D:href>
    <D:propstat><D:prop>
      <D:resourcetype><D:collection/></D:resourcetype>
    </D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/zhaomu/devices/a&amp;b.json.gz</D:href>
    <D:propstat><D:prop>
      <D:resourcetype/>
      <D:getcontentlength>1234</D:getcontentlength>
      <D:getetag>"abc-1"</D:getetag>
    </D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
  </D:response>
</D:multistatus>''';

      final client = clientWith(xml);
      final entries = await client.list('zhaomu/devices');

      expect(entries, hasLength(1), reason: '目录自身要被剔除');
      expect(entries.first.name, 'a&b.json.gz');
      expect(entries.first.isDirectory, isFalse);
      expect(entries.first.size, 1234);
      expect(entries.first.etag, '"abc-1"');
    });

    test('无前缀的默认命名空间也能认', () async {
      const xml = '''<?xml version="1.0"?>
<multistatus xmlns="DAV:">
  <response>
    <href>/dav/zhaomu/devices/</href>
    <propstat><prop><resourcetype><collection/></resourcetype></prop></propstat>
  </response>
  <response>
    <href>/dav/zhaomu/devices/b.json.gz</href>
    <propstat><prop>
      <getcontentlength>42</getcontentlength>
      <getetag>"x"</getetag>
    </prop></propstat>
  </response>
</multistatus>''';

      final client = clientWith(xml);
      final entries = await client.list('zhaomu/devices');

      expect(entries, hasLength(1));
      expect(entries.first.name, 'b.json.gz');
      expect(entries.first.size, 42);
    });

    test('中文目录名会被正确编码进请求地址', () async {
      String? lastUrl;
      final client = clientWith(
        '''<?xml version="1.0"?><multistatus xmlns="DAV:"></multistatus>''',
        onPath: (url) => lastUrl = url,
      );
      await client.list('朝暮/devices');

      expect(lastUrl, isNotNull);
      expect(
        lastUrl,
        contains('%E6%9C%9D%E6%9A%AE'),
        reason: '目录名要按 UTF-8 百分号编码，不能把中文直接塞进 URL',
      );
    });
  });

  // ------------------------------------------------- 账号空间的网盘抽屉

  group('账号空间的网盘抽屉', () {
    const alice = Space(
      id: 'acct-12345678',
      label: 'alice',
      kind: SpaceKind.account,
      accountName: 'alice',
      dbName: 'qingdan_s_12345678',
      backupSubdir: 'alice',
      attachmentsSubdir: 'spaces/acct-12345678',
    );

    test('账号空间的同步目录自动多一层 acct-<用户名>', () async {
      final store = SyncStore(prefs, space: alice);
      await store.saveAccountName('alice');
      final config = await store.load();
      expect(config.webdavEndpoint!.syncDir, 'zhaomu/acct-alice');
      expect(config.webdavSpaceId, 'acct:alice');
    });

    test('本机空间还是老路径，升级后网盘里的数据不用搬家', () async {
      final config = await SyncStore(prefs).load();
      expect(config.webdavEndpoint!.syncDir, 'zhaomu');
      expect(config.webdavSpaceId, 'local');
    });

    test('同一账号在两台设备上算出的抽屉标识一致', () async {
      // 两台设备各自的本地空间 id 不同 —— 以前就是它导致同账号设备互相跳过。
      const other = Space(
        id: 'acct-87654321',
        label: 'alice',
        kind: SpaceKind.account,
        accountName: 'alice',
        dbName: 'qingdan_s_87654321',
        backupSubdir: 'alice',
        attachmentsSubdir: 'spaces/acct-87654321',
      );
      final a = SyncStore(prefs, space: alice);
      final b = SyncStore(prefs, space: other);
      await a.saveAccountName('alice');
      await b.saveAccountName('alice');
      final ca = await a.load();
      final cb = await b.load();
      expect(ca.webdavSpaceId, cb.webdavSpaceId);
      expect(ca.webdavEndpoint!.syncDir, cb.webdavEndpoint!.syncDir);
    });

    test('网盘凭据全局共享：本机填过，账号空间直接能用', () async {
      await SyncStore(prefs).saveWebDav(
        url: 'https://dav.test/dav/',
        user: 'me',
        password: 'secret',
        dir: 'zhaomu',
      );
      final config = await SyncStore(prefs, space: alice).load();
      expect(config.webdavConfigured, isTrue);
      expect(config.webdavEndpoint!.syncDir, 'zhaomu/acct-alice');
    });

    test('老版本存在账号空间里的网盘凭据会被搬到全局', () async {
      // 旧版本把网盘参数也按空间存，账号空间那份用的是旧 key。
      for (final suffix in <String>[
        'url',
        'user',
        'password',
        'dir',
        'insecure',
      ]) {
        await prefs.remove('sync_webdav_$suffix');
      }
      await prefs.setString(
        'sync_acct-12345678_webdav_url',
        'https://old.test/dav/',
      );
      await prefs.setString('sync_acct-12345678_webdav_user', 'old-user');
      await prefs.setString('sync_acct-12345678_webdav_password', 'old-pass');
      await prefs.setString('sync_acct-12345678_webdav_dir', 'todo');

      final config = await SyncStore(prefs, space: alice).load();
      expect(config.webdavUrl, 'https://old.test/dav/');
      expect(config.webdavUser, 'old-user');
      expect(config.webdavEndpoint!.syncDir, 'todo/acct-alice');
    });
  });
}
