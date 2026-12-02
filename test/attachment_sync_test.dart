// 图片同步通道的回归测试。
//
// 用 MockClient 冒充服务端，覆盖三件最容易写错的事：
// 1. 能力探测：老服务端（没有 /blob）必须判定为「不支持」而不是报错；
// 2. 上传：入队 → drain → 上传成功 → 出队；
// 3. 下载：本地缺失 → 落盘 → 再问就说「已经有」。
//
// 不依赖真实 Cloudflare，也不碰网络。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/data/attachment_blob_client.dart';
import 'package:todo/data/attachment_sync.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/sync_store.dart';

/// 附件 id 必须符合 uuid 形状，服务端才认。
const String _imageId = '11111111-2222-4333-8444-555555555555';
const String _imageName = '$_imageId.jpg';

void main() {
  late AppDatabase db;
  late Directory dir;
  late List<String> uploaded;
  late List<String> downloaded;
  late List<String> scheduled;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'sync_base_url': 'https://sync.example.com',
      'sync_token': 'test-token',
    });
    db = AppDatabase.forTesting(NativeDatabase.memory());
    dir = await Directory.systemTemp.createTemp('todo_attach_sync_test');
    uploaded = <String>[];
    downloaded = <String>[];
    scheduled = <String>[];
  });

  tearDown(() async {
    await db.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  /// 造一个「支持图片」的假服务端。
  AttachmentSync buildSync({bool supportsBlobs = true}) {
    final mock = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path == '/blob') {
        if (!supportsBlobs) return http.Response('', 404);
        return http.Response(
          jsonEncode(<String, Object>{'blobs': true, 'version': 1}),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      }
      if (request.method == 'PUT' && path.startsWith('/blob/')) {
        final id = path.substring('/blob/'.length);
        uploaded.add(id);
        return http.Response(
          jsonEncode(<String, Object>{'id': id, 'size': request.bodyBytes.length}),
          201,
        );
      }
      if (request.method == 'GET' && path.startsWith('/blob/')) {
        final id = path.substring('/blob/'.length);
        downloaded.add(id);
        return http.Response.bytes(Uint8List.fromList(<int>[1, 2, 3, 4]), 200);
      }
      if (request.method == 'HEAD' && path.startsWith('/blob/')) {
        return http.Response(
          '',
          200,
          headers: <String, String>{'content-length': '4'},
        );
      }
      if (request.method == 'POST' && path == '/blob/gc') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        for (final id in (body['ids'] as List).cast<String>()) {
          scheduled.add(id);
        }
        return http.Response(jsonEncode(<String, Object>{'scheduled': 1}), 200);
      }
      return http.Response('', 404);
    });

    return AttachmentSync(
      db: db,
      store: SyncStore(prefs),
      clientFactory: (baseUrl, token) => AttachmentBlobClient(
        baseUrl: baseUrl,
        token: token,
        client: mock,
      ),
      attachmentsDir: () async => dir,
    );
  }

  // 第二个 setUp：拿到 mock 好的实例。按声明顺序在上面那个之后执行。
  setUp(() async {
    prefs = await SharedPreferences.getInstance();
  });

  test('老服务端没有 /blob：判定为不支持，上传不报错也不重试', () async {
    final sync = buildSync(supportsBlobs: false);
    addTearDown(sync.dispose);

    await sync.enqueue(id: _imageId, fileName: _imageName, byteSize: 12);
    final stats = await sync.drain();

    expect(stats.support, BlobSupport.unsupported);
    expect(uploaded, isEmpty, reason: '不支持时一张都不该发');
    expect(stats.pending, 1, reason: '队列要留着，等服务端升级后还能补传');
  });

  test('上传：入队 → drain → 传上去并出队', () async {
    final sync = buildSync();
    addTearDown(sync.dispose);

    await File('${dir.path}/$_imageName').writeAsBytes(<int>[1, 2, 3, 4, 5]);
    await sync.enqueue(id: _imageId, fileName: _imageName, byteSize: 5);

    final stats = await sync.drain();

    expect(stats.support, BlobSupport.supported);
    expect(uploaded, <String>[_imageId]);
    expect(stats.pending, 0, reason: '传成功要出队');
  });

  test('上传失败会退避：失败一次后不立刻重试，force 才忽略退避', () async {
    var failing = true;
    final mock = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/blob') {
        return http.Response(
          jsonEncode(<String, Object>{'blobs': true}),
          200,
        );
      }
      if (request.method == 'PUT') {
        return failing
            ? http.Response('', 500)
            : http.Response(jsonEncode(<String, Object>{'size': 1}), 201);
      }
      return http.Response('', 404);
    });

    final sync = AttachmentSync(
      db: db,
      store: SyncStore(prefs),
      clientFactory: (baseUrl, token) => AttachmentBlobClient(
        baseUrl: baseUrl,
        token: token,
        client: mock,
      ),
      attachmentsDir: () async => dir,
    );
    addTearDown(sync.dispose);

    await File('${dir.path}/$_imageName').writeAsBytes(<int>[1]);
    await sync.enqueue(id: _imageId, fileName: _imageName, byteSize: 1);

    final first = await sync.drain();
    expect(first.pending, 1, reason: '5xx 之后要留在队列里');
    expect(first.failed, 1, reason: '记一次失败，进入退避');

    // 退避还没到期：这一轮不该再打网络。
    final second = await sync.drain();
    expect(second.pending, 1);

    // 用户点「立即上传」：忽略退避，这次成功。
    failing = false;
    final third = await sync.drain(force: true);
    expect(third.pending, 0);
  });

  test('下载：本地缺失时从云端取回并落盘，第二次不再发请求', () async {
    final sync = buildSync();
    addTearDown(sync.dispose);

    final ok = await sync.ensureLocal(_imageName);
    expect(ok, isTrue);
    expect(downloaded, <String>[_imageId]);

    final file = File('${dir.path}/$_imageName');
    expect(await file.exists(), isTrue);
    expect(await file.length(), 4);

    downloaded.clear();
    final again = await sync.ensureLocal(_imageName);
    expect(again, isTrue);
    expect(downloaded, isEmpty, reason: '已经有文件就不该再请求');
  });

  test('ensureLocalAll 只拉正文引用着的、且本地缺的那些', () async {
    final sync = buildSync();
    addTearDown(sync.dispose);

    // 已存在的那张不该被重新下载。
    await File('${dir.path}/$_imageName').writeAsBytes(<int>[9, 9]);
    const other = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';
    const markdown = '''
笔记正文
![](attachments/$_imageName)
![](attachments/$other.jpg)
''';

    var progressed = 0;
    await sync.ensureLocalAll(markdown, onProgress: (_) => progressed++);

    expect(downloaded, <String>[other], reason: '只拉缺的那张');
    expect(progressed, 1);
  });

  test('scheduleDelete 只登记、不在本地删任何东西', () async {
    final sync = buildSync();
    addTearDown(sync.dispose);

    final file = File('${dir.path}/$_imageName');
    await file.writeAsBytes(<int>[1, 2, 3]);
    await sync.scheduleDelete(<String>[_imageId]);

    expect(scheduled, <String>[_imageId]);
    expect(await file.exists(), isTrue, reason: '本地删除由调用方自己决定');
  });
}
