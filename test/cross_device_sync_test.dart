// 跨设备同步的端到端测试。
//
// 用「两个独立数据库 + 两个独立图片目录 + 一个真实服务端」模拟两台设备：
// 设备 A 建一条带图片的笔记并上传，设备 B 同步后要把同一个任务和同一张图
// 都拉下来。这是图片同步真正要回答的问题。
//
// 默认跳过：需要一个跑着的同步服务端。本地验证时：
//   在 todo/worker 下 `npx wrangler dev --port 8787 --var REGISTRATION_OPEN:1`
//   然后 POST /space/create 换一个 token，最后：
//     $env:DSH_SYNC_BASE='http://127.0.0.1:8787'
//     $env:DSH_SYNC_TOKEN='<64 位 token>'
//     flutter test test/cross_device_sync_test.dart
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/data/attachment_sync.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/sync_service.dart';
import 'package:todo/data/sync_store.dart';

const String _imageId = 'f1f1f1f1-2222-4333-8444-555555555555';
const String _imageName = '$_imageId.jpg';

/// 一小段假的 JPEG（头几个字节是真的，后面随便填）。
final Uint8List _imageBytes = Uint8List.fromList(<int>[
  0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01,
  ...List<int>.generate(120, (i) => i % 256),
]);

void main() {
  final base = Platform.environment['DSH_SYNC_BASE'] ?? 'http://127.0.0.1:8787';
  final token = Platform.environment['DSH_SYNC_TOKEN'];
  final skipReason = token == null ? '未设置 DSH_SYNC_TOKEN，跳过跨设备测试' : null;

  late Directory tmp;
  late Directory dirA; // 手机上的图片目录
  late Directory dirB; // 电脑上的图片目录
  late File dbFileA;
  late File dbFileB;
  const taskId = 'task-cross-device-001';
  const noteMarkdown = '手机拍的图\n\n![图片](attachments/$_imageName)\n';

  setUpAll(() async {
    // flutter_test 默认把 HttpClient 换成永远返回 400 的假实现，
    // 这里要真的发请求，所以取消拦截。
    HttpOverrides.global = null;
  });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('todo_cross_device');
    dirA = Directory('${tmp.path}/phone/attachments')..createSync(recursive: true);
    dirB = Directory('${tmp.path}/pc/attachments')..createSync(recursive: true);
    dbFileA = File('${tmp.path}/phone.sqlite');
    dbFileB = File('${tmp.path}/pc.sqlite');
  });

  tearDown(() async {
    try {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    } catch (_) {
      // Windows 上 sqlite 文件偶尔还被占用；临时目录由系统回收，不必较真。
    }
  });

  /// 造一台「设备」：独立数据库 + 独立图片目录 + 同一个账号的不同 deviceId。
  Future<({AppDatabase db, AttachmentSync sync, SyncService service})> device({
    required String deviceId,
    required File dbFile,
    required Directory images,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'sync_base_url': base,
      'sync_token': token!,
      'sync_device_id': deviceId,
      'sync_device_name': deviceId,
    });
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase.forTesting(NativeDatabase(dbFile));
    final store = SyncStore(prefs);
    return (
      db: db,
      sync: AttachmentSync(
        db: db,
        store: store,
        attachmentsDir: () async => images,
      ),
      service: SyncService(db: db, store: store),
    );
  }

  test('手机上传图片笔记 → 电脑同步后能看到同一个任务和同一张图', () async {
    // ---------- 设备 A：手机 ----------
    final phone = await device(
      deviceId: 'device-phone',
      dbFile: dbFileA,
      images: dirA,
    );

    // 用户建了一条任务，写了带图片的笔记。
    await phone.db.into(phone.db.tasks).insert(
          Task(
            id: taskId,
            title: '带图片的笔记',
            notes: '',
            noteMarkdown: noteMarkdown,
            priority: 1,
            done: false,
            deleted: false,
            sortOrder: 0,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
            recurrence: '',
          ),
        );
    await File('${dirA.path}/$_imageName').writeAsBytes(_imageBytes);

    // 先把文字推上去。
    await phone.service.sync();

    // 再把图片传上去。
    await phone.sync.enqueue(
      id: _imageId,
      fileName: _imageName,
      byteSize: _imageBytes.length,
    );
    final uploaded = await phone.sync.drain();
    expect(
      uploaded.pending,
      0,
      reason: '图片应该已经全部传完（这会验证真实 HTTP + 服务端接收）',
    );

    // ---------- 设备 B：电脑 ----------
    final pc = await device(
      deviceId: 'device-pc',
      dbFile: dbFileB,
      images: dirB,
    );

    // 电脑这边一开始什么都没有。
    expect(await pc.db.select(pc.db.tasks).get(), isEmpty);

    // 同步：拉任务。
    await pc.service.sync();

    final tasks = await pc.db.select(pc.db.tasks).get();
    expect(tasks.map((t) => t.id), contains(taskId), reason: '任务要同步过来');
    expect(
      // SyncCodec 读的时候会对正文做 trim()（既有行为），所以比 trim 后的值。
      tasks.first.noteMarkdown?.trim(),
      noteMarkdown.trim(),
      reason: '笔记正文里的图片引用也要跟着来',
    );

    // 电脑本地还没有这张图。
    final pcImage = File('${dirB.path}/$_imageName');
    expect(await pcImage.exists(), isFalse);

    // 打开笔记 → 按需下载图片。
    await pc.sync.ensureLocalAll(noteMarkdown);

    expect(await pcImage.exists(), isTrue, reason: '图片应该从云端下载到本地');
    expect(
      await pcImage.readAsBytes(),
      _imageBytes,
      reason: '下载下来的字节必须和手机上的一模一样',
    );

    // 收尾：关数据库连接，否则删临时目录会失败。
    await phone.db.close();
    await pc.db.close();
  }, skip: skipReason);
}
