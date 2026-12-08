import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/tasks/task_providers.dart';
import 'attachment_blob_client.dart';
import 'attachment_transport.dart';
import 'database.dart';
import 'note_attachments.dart';
import 'sync_client.dart' show SyncApiException;
import 'sync_controller.dart';
import 'sync_store.dart';
import 'webdav_client.dart';

/// 队列概况，设置页拿它拼「N 张待上传 · M 张失败」。
class UploadStats {
  const UploadStats({
    this.pending = 0,
    this.failed = 0,
    this.bytes = 0,
    this.support = BlobSupport.unknown,
  });

  /// 还没传上去的张数。
  final int pending;

  /// 连续失败、正在退避的张数。
  final int failed;

  /// 队列里的总字节数。
  final int bytes;

  /// 服务端是否支持图片通道。unknown 表示还没探测。
  final BlobSupport support;

  bool get supported => support == BlobSupport.supported;

  bool get isBusy => pending > 0;
}

/// 笔记图片的云同步。
///
/// 和 `SyncService` 是**两套独立通道**，刻意不共用。
///
/// * 文字（任务/专注）走原来的 LWW 行同步，图片一行代码都不进那个协议；
/// * 图片靠「笔记正文就是清单」这一点：正文里写着 `attachments/<id>.jpg`，
///   需要哪些图直接从正文推出来，不需要额外同步元数据；
/// * 文件名是客户端生成的 uuid、写入后永不改名，所以图片天然内容不可变，
///   重传重下都幂等，**不需要版本裁决**。
///
/// 详细推导见 `docs/attachment-sync-design.md`。
class AttachmentSync {
  AttachmentSync({
    required AppDatabase db,
    required SyncStore store,
    AttachmentBlobClient Function(String baseUrl, String token)? clientFactory,
    WebDavClient Function(WebDavEndpoint endpoint)? webdavClientFactory,
    Future<Directory> Function()? attachmentsDir,
  })  : _db = db,
        _store = store,
        _clientFactory = clientFactory,
        _webdavClientFactory = webdavClientFactory,
        _attachmentsDir = attachmentsDir ?? NoteAttachments.root;

  final AppDatabase _db;
  final SyncStore _store;

  /// 测试用：替换官方图片通道的 HTTP 客户端的构造方式。
  final AttachmentBlobClient Function(String baseUrl, String token)?
      _clientFactory;

  /// 测试用：替换网盘通道的客户端构造方式。
  final WebDavClient Function(WebDavEndpoint endpoint)? _webdavClientFactory;

  /// 图片目录的获取方式。测试里换成临时目录。
  final Future<Directory> Function() _attachmentsDir;

  /// 单张图的上限。和服务端 §5.5 的校验保持一致，两边都挡。
  static const int maxBytes = 8 * 1024 * 1024;

  /// 一轮最多传几张。别一次把几十张塞进内存。
  static const int _batchSize = 20;

  /// 下载并发数。移动网络 + 低端机上，2 个刚好。
  static const int _downloadWorkers = 2;

  AttachmentTransport? _transport;
  String _transportKey = '';

  BlobSupport _support = BlobSupport.unknown;
  String _supportKey = '';

  /// 本次运行里已经确认「云端没有」的图，避免反复打 404。
  final Set<String> _missing = <String>{};

  // ---------------------------------------------------------------- 上传

  /// 把一张刚插入的图放进上传队列。
  ///
  /// 和「保存笔记」解耦：图落盘就入队，不等用户保存正文。这样即使用户改完
  /// 又取消，图也已经在云上了 —— 多一个无害的孤儿对象，比丢图好。
  Future<void> enqueue({
    required String id,
    required String fileName,
    required int byteSize,
  }) async {
    final now = DateTime.now();
    await _db.into(_db.attachmentUploads).insertOnConflictUpdate(
          AttachmentUploadsCompanion.insert(
            id: id,
            fileName: fileName,
            byteSize: byteSize,
            nextTryAt: now,
            queuedAt: now,
          ),
        );
  }

  /// 把本地已有的图全部重新排进上传队列。
  ///
  /// 用在「刚开启加密」时：云端那些图还是明文，必须重传一遍换成密文。
  /// 图片文件名是 uuid、内容不可变，重传是幂等的。
  Future<int> requeueAll() async {
    final dir = await _attachmentsDir();
    if (!await dir.exists()) return 0;
    var count = 0;
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = entity.path.split(Platform.pathSeparator).last;
      final id = _idOf(name);
      if (id == null) continue;
      final size = await entity.length();
      if (size <= 0) continue;
      await enqueue(id: id, fileName: name, byteSize: size);
      count++;
    }
    return count;
  }

  /// 把「本机有、云端没有」的图补传上去。
  ///
  /// 为什么要单独有这一个：正常路径是「插图时入队 → drain 上传」，可一旦队列
  /// 行被清掉（老版本目录写错时就是这么丢的），图就永远躺在本地、另一端永远
  /// 「图片缺失」，而且再也不会有人来传它。这里直接以**本地目录**为准，逐张
  /// 问一次云端（HEAD），缺的才传 —— 云端本来就有的话只有一次探测，不会重复
  /// 上传，也就不会白白消耗流量。
  ///
  /// 只处理当前空间，并且跳过队列里已经排着的（那些交给 [drain]）。
  Future<int> backfill() async {
    final config = await _store.load();
    if (!config.configured) return 0;
    if (await probe(config) != BlobSupport.supported) return 0;

    final dir = await _attachmentsDir();
    if (!await dir.exists()) return 0;

    final transport = _transportFor(config);
    final encrypted = _store.e2eeEnabled;
    var uploaded = 0;
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = entity.path.split(Platform.pathSeparator).last;
      final id = _idOf(name);
      if (id == null) continue;
      if (_missing.contains(id)) continue;
      if (await _isQueued(id)) continue;
      try {
        if (await transport.sizeOf(id) != null) continue;
        final bytes = await entity.readAsBytes();
        if (bytes.isEmpty || bytes.length > maxBytes) continue;
        await transport.upload(
          id,
          await _sealAttachment(id, bytes),
          encrypted: encrypted,
        );
        uploaded++;
      } catch (error) {
        // 单张失败不拖累其它张：下次启动还会再来一遍。
        if (error is BlobException &&
            (error.statusCode == 401 || error.statusCode == 403)) {
          rethrow;
        }
      }
    }
    return uploaded;
  }

  /// 这张图是否已经排在上传队列里。
  Future<bool> _isQueued(String id) async {
    final row = await (_db.select(_db.attachmentUploads)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    return row != null;
  }

  /// 消费上传队列。
  ///
  /// [force] 为 true 时忽略退避（用户点「立即上传」）。网络类型不做判断：
  /// 正文同步本来也不限网络，图片跟着一致更可预期；在意流量可以暂停。
  Future<UploadStats> drain({bool force = false}) async {
    final config = await _store.load();
    if (!config.configured) return stats();

    final support = await probe(config);
    if (support != BlobSupport.supported) return stats();

    final transport = _transportFor(config);
    final now = DateTime.now();
    final query = _db.select(_db.attachmentUploads)
      ..orderBy([(t) => OrderingTerm(expression: t.queuedAt)])
      ..limit(_batchSize);
    if (!force) {
      query.where((t) => t.nextTryAt.isSmallerOrEqualValue(now));
    }

    var uploaded = 0;
    for (final row in await query.get()) {
      final file = File('${(await _attachmentsDir()).path}/${row.fileName}');
      try {
        if (!await file.exists()) {
          // 文件不在就传不上去。**不能直接出队**：曾经有一版把图片目录写死成
          // 根目录，账号空间的图在 `spaces/<id>` 下，drain 找不到文件就把队列
          // 行静默删掉 —— 图永远上不了云，另一端满屏「图片缺失」，而且队列里
          // 连痕迹都不剩。留几次机会；真的没了（用户清理过）才放弃。
          if (row.attempts >= 4) {
            await _dequeue(row.id);
          } else {
            await _recordFailure(row, '本地文件暂时找不到');
          }
          continue;
        }
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) {
          await _dequeue(row.id);
          continue;
        }
        if (bytes.length > maxBytes) {
          await _recordFailure(row, '图片超过 ${maxBytes ~/ 1024 ~/ 1024}MB');
          continue;
        }
        await transport.upload(
          row.id,
          await _sealAttachment(row.id, bytes),
          encrypted: _store.e2eeEnabled,
        );
        await _dequeue(row.id);
        uploaded++;
      } on BlobException catch (error) {
        if (error.statusCode == 401 || error.statusCode == 403) {
          // 认证问题不该被记成「这张图有问题」，整体停下来等重新登录。
          rethrow;
        }
        if (error.statusCode == 400 || error.statusCode == 413) {
          // 永久失败：这张图本身就不合法，别让它无限重试。
          await _recordFailure(row, error.message, permanent: true);
          continue;
        }
        await _recordFailure(row, error.message);
      } catch (error) {
        await _recordFailure(row, '$error');
      }
    }

    if (uploaded > 0) _missing.clear();
    return stats();
  }

  /// 退避表：连续失败后等多久再试。
  static Duration _backoff(int attempts) {
    if (attempts <= 0) return Duration.zero;
    return switch (attempts) {
      1 => const Duration(seconds: 30),
      2 => const Duration(minutes: 2),
      3 => const Duration(minutes: 10),
      4 => const Duration(hours: 1),
      _ => const Duration(hours: 6),
    };
  }

  Future<void> _recordFailure(
    AttachmentUpload row,
    String message, {
    bool permanent = false,
  }) async {
    final attempts = row.attempts + 1;
    final wait = permanent ? const Duration(hours: 24) : _backoff(attempts);
    await (_db.update(_db.attachmentUploads)
          ..where((t) => t.id.equals(row.id)))
        .write(
      AttachmentUploadsCompanion(
        attempts: Value(attempts),
        nextTryAt: Value(DateTime.now().add(wait)),
        lastError: Value(message),
      ),
    );
  }

  Future<void> _dequeue(String id) async {
    await (_db.delete(_db.attachmentUploads)
          ..where((t) => t.id.equals(id)))
        .go();
  }

  /// 登记「这几张图不要了」，由服务端延迟清理。
  ///
  /// 只登记、不立即删：删除这个动作本身也要传播，立刻删会让还没同步到的
  /// 设备看到空图。服务端默认再等 7 天才真删（见设计文档 §9.3）。
  ///
  /// 只用于「用户明确表达了不要了」的入口（彻底删除任务、清空回收站）。
  /// **不要**在 `_collectOrphans` 里调：那条路径只是「正文删了一行引用」，
  /// 用户很可能过两天又想加回来 —— 留着云端那份，加回引用时能自动拉回来。
  Future<void> scheduleDelete(Iterable<String> attachmentIds) async {
    final ids = attachmentIds.toList(growable: false);
    if (ids.isEmpty) return;
    try {
      final config = await _store.load();
      if (!config.configured) return;
      if (await probe(config) != BlobSupport.supported) return;
      await _transportFor(config).scheduleDelete(ids);
    } catch (_) {
      // 云端清理是尽力而为：失败不该阻断「彻底删除」这个动作本身，
      // 云端最多多留一段时间的孤儿对象。
    }
  }

  // ---------------------------------------------------------------- 下载

  /// 确保这张图在本地。返回 true 表示可以直接渲染。
  ///
  /// 已经存在 → 立即 true，不发任何请求（绝大多数情况走这条）。
  /// 云端没有 → false，本次运行不再重试这张。
  /// 网络错 → false，下次打开笔记再试。
  Future<bool> ensureLocal(String fileName) async {
    final dir = await _attachmentsDir();
    final file = File('${dir.path}/$fileName');
    if (await file.exists() && await file.length() > 0) return true;

    final id = _idOf(fileName);
    if (id == null || _missing.contains(id)) return false;

    final config = await _store.load();
    if (!config.configured) return false;
    if (await probe(config) != BlobSupport.supported) return false;

    try {
      final bytes = await _transportFor(config).download(id);
      if (bytes == null || bytes.isEmpty) {
        _missing.add(id);
        return false;
      }
      // 加密空间的图是密文；没有魔数的是加密开启前上传的老明文图，
      // 原样落盘（迁移期必须能继续看旧图）。
      final clear = await _openAttachment(id, bytes);
      await file.writeAsBytes(clear ?? bytes, flush: true);
      return true;
    } on BlobException catch (error) {
      if (error.statusCode == 401 || error.statusCode == 403) rethrow;
      return false;
    }
  }

  /// 按正文引用把所有缺失的图拉下来。
  ///
  /// 每张成功就回调一次 [onProgress]，页面据此 `setState` 让图片逐张出现。
  /// 单张失败不影响其他张：一张 404 不该拖垮整页。
  ///
  /// 返回**没取到**的文件名。页面靠它决定占位要从「正在取回」换成
  /// 「图片缺失」—— 这两种状态对用户来说完全不是一回事，不能混用。
  Future<Set<String>> ensureLocalAll(
    String markdown, {
    void Function(String fileName)? onProgress,
  }) async {
    final names = NoteAttachments.referencedFiles(markdown);
    if (names.isEmpty) return const <String>{};

    // 每打开一次笔记算一轮新的尝试：上一轮「云端没有」的结论现在可能已经
    // 不成立了 —— 另一台设备刚把图补传上去。不清这一下的话，这台设备要
    // 一直等到重启 App 才会再去取，用户眼里就是「图传上去了，这边还是缺失」。
    // 代价只是每轮每张图多一次请求，一轮之内仍不会重复打。
    _missing.clear();

    final dir = await _attachmentsDir();
    final missing = <String>[];
    for (final name in names) {
      final file = File('${dir.path}/$name');
      if (!await file.exists() || await file.length() == 0) {
        missing.add(name);
      }
    }
    if (missing.isEmpty) return const <String>{};

    final failed = <String>{};
    final queue = Queue<String>.of(missing);
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final name = queue.removeFirst();
        try {
          if (await ensureLocal(name)) {
            onProgress?.call(name);
          } else {
            failed.add(name);
          }
        } catch (_) {
          // 单张失败已经在上层区分过，这里记下来继续下一张。
          failed.add(name);
        }
      }
    }

    await Future.wait(<Future<void>>[
      for (var i = 0; i < _downloadWorkers; i++) worker(),
    ]);
    return failed;
  }

  /// 文件名 → 附件 id。只认 `<uuid>.jpg`。
  static String? _idOf(String fileName) {
    if (!fileName.toLowerCase().endsWith('.jpg')) return null;
    final id = fileName.substring(0, fileName.length - 4);
    return id.isEmpty ? null : id;
  }

  /// 上传前加密；没开加密时原样返回。图片本体在本地始终是明文，
  /// 只有过网那一刻是密文。
  Future<Uint8List> _sealAttachment(String id, Uint8List bytes) async {
    final cipher = _store.cipher;
    if (cipher == null) return bytes;
    return cipher.sealAttachment(id, bytes);
  }

  /// 下载后解密；返回 null 表示这是加密开启前的老明文图。
  Future<Uint8List?> _openAttachment(String id, Uint8List bytes) async {
    final cipher = _store.cipher;
    if (cipher == null) return null;
    return cipher.openAttachment(id, bytes);
  }

  // ---------------------------------------------------------------- 状态

  /// 队列概况。
  Future<UploadStats> stats() async {
    final rows = await _db.select(_db.attachmentUploads).get();
    final now = DateTime.now();
    var pending = 0;
    var failed = 0;
    var bytes = 0;
    for (final row in rows) {
      pending++;
      bytes += row.byteSize;
      if (row.attempts > 0 || row.nextTryAt.isAfter(now)) failed++;
    }
    return UploadStats(
      pending: pending,
      failed: failed,
      bytes: bytes,
      support: _support,
    );
  }

  /// 探测后端是否支持图片通道，结果按连接缓存。
  ///
  /// 官方通道：老版本 Worker 没有 `/blob` 路由，会得到 unsupported，界面据此
  /// 把图片功能整块藏起来 —— 不报错、不重试。
  /// 网盘通道：只要目录建得出来就算支持。
  Future<BlobSupport> probe(SyncConfig config) async {
    final key = _transportKeyFor(config);
    if (_support != BlobSupport.unknown && _supportKey == key) return _support;
    try {
      _support = await _transportFor(config).probe();
    } catch (error) {
      // 探测失败（网络/超时）不当成「不支持」，下次再试。
      _support = BlobSupport.unknown;
      rethrow;
    }
    _supportKey = key;
    return _support;
  }

  /// 设置页手动「立即上传」用：先探测再清一轮。
  Future<UploadStats> uploadNow() async {
    final config = await _store.load();
    if (!config.configured) return stats();
    // 探测失败不该让按钮看起来「没反应」，直接按未知处理。
    try {
      await probe(config);
    } catch (_) {
      return stats();
    }
    // 先把「本机有、云端没有」的图补上：队列可能已经被清空，图却还在本地
    // （老版本读错目录的那个 bug 就是这样），只清队列等于什么都没做。
    try {
      await backfill();
    } catch (_) {
      // 补传失败不挡住队列里的那批，能传多少算多少。
    }
    return drain(force: true);
  }

  /// 按当前同步方式拿一个图片后端。
  ///
  /// 两种方式各自持有一个连接池，切回来的时候要重建 —— 官方通道的 token 和
  /// 网盘的账号密码完全不同，不能复用。
  AttachmentTransport _transportFor(SyncConfig config) {
    final key = _transportKeyFor(config);
    if (_transport == null || _transportKey != key) {
      _transport?.close();
      if (config.isWebDav) {
        final endpoint = config.webdavEndpoint;
        if (endpoint == null) {
          throw const SyncApiException('还没有填写网盘地址、账号和密码');
        }
        final client = _webdavClientFactory?.call(endpoint) ??
            WebDavClient(endpoint: endpoint);
        final dir = endpoint.syncDir.isEmpty
            ? 'attachments'
            : '${endpoint.syncDir}/attachments';
        _transport = WebDavAttachmentTransport(client: client, dir: dir);
      } else {
        final client = _clientFactory?.call(config.baseUrl, config.token) ??
            AttachmentBlobClient(
              baseUrl: config.baseUrl,
              token: config.token,
            );
        _transport = BlobAttachmentTransport(client);
      }
      _transportKey = key;
    }
    return _transport!;
  }

  /// 后端标识：连接参数一变就重建 transport。
  static String _transportKeyFor(SyncConfig config) {
    if (config.isWebDav) {
      return 'dav|${config.webdavUrl}|${config.webdavUser}|'
          '${config.webdavPassword}|${config.webdavDir}|${config.webdavInsecure}';
    }
    return 'blob|${config.baseUrl}|${config.token}';
  }

  void dispose() {
    _transport?.close();
    _transport = null;
    _transportKey = '';
    _support = BlobSupport.unknown;
    _supportKey = '';
  }
}

/// 图片同步引擎。
///
/// **目录必须跟着空间走**：账号空间的图在 `attachments/spaces/<id>`，本机空间
/// 在 `attachments/`。这里曾经写死成默认的根目录，结果账号空间里插图时文件写
/// 在子目录、上传时去根目录找 —— 找不到就出队，图永远上不了云；下载也往根目录
/// 落，笔记页从子目录读，永远是「图片缺失」。
final attachmentSyncProvider = Provider<AttachmentSync>((ref) {
  final space = ref.watch(activeSpaceProvider);
  final sync = AttachmentSync(
    db: ref.watch(databaseProvider),
    store: ref.watch(syncStoreProvider),
    attachmentsDir: () => NoteAttachments.root(subdir: space.attachmentsSubdir),
  );
  ref.onDispose(sync.dispose);
  return sync;
});

/// 上传队列的实时视图。设置页和同步页读它来显示进度。
final attachmentQueueProvider =
    StreamProvider<List<AttachmentUpload>>((ref) {
  final db = ref.watch(databaseProvider);
  return (db.select(db.attachmentUploads)
        ..orderBy([(t) => OrderingTerm(expression: t.queuedAt)]))
      .watch();
});
