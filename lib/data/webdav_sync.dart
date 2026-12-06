import 'dart:convert';
import 'dart:io' show gzip;

import 'package:drift/drift.dart';

import '../core/hlc.dart';
import 'database.dart';
import 'sync_applier.dart';
import 'sync_client.dart';
import 'sync_codec.dart';
import 'sync_service.dart';
import 'sync_store.dart';
import 'webdav_client.dart';

/// 网盘概况，设置页用来显示「已连接，网盘上有 N 台设备」。
class WebDavStatus {
  const WebDavStatus({
    required this.deviceCount,
    required this.syncDir,
  });

  /// 网盘上已有的设备快照数量（含自己）。
  final int deviceCount;

  /// 给人看的目录名，例如 `zhaomu`。
  final String syncDir;
}

/// 当前空间的数据量，用来解释「为什么网盘里还是空的」。
class WebDavLocalStats {
  const WebDavLocalStats({
    required this.tasks,
    required this.sessions,
    required this.pending,
  });

  /// 待办条数（含回收站里的软删除）。
  final int tasks;

  /// 专注记录条数。
  final int sessions;

  /// 还没上传的行数。
  final int pending;

  /// 「这个空间里什么都没写」—— 网盘同步自然也传不出东西。
  bool get isEmpty => tasks == 0 && sessions == 0;

  String get summary => '$tasks 条待办 · $sessions 条专注记录';
}

/// 一台设备在网盘上的快照。
class _Snapshot {
  const _Snapshot({
    required this.deviceId,
    required this.deviceName,
    required this.space,
    required this.rows,
  });

  final String deviceId;
  final String deviceName;

  /// 这份快照属于哪个空间（`local` / `acct-xxx`）。
  ///
  /// 用来挡住「两个空间的同步目录填成了同一个」：各自只认自己的文件，
  /// 不然账号空间的数据会悄悄流进本机空间。
  final String space;

  final List<RemoteChange> rows;
}

/// 用用户自己的网盘（WebDAV）同步。
///
/// 和官方 [SyncService] 是**两套流程、一套落库逻辑**：
///
/// * 官方是「服务端裁决」：它维护变更流水和序号，客户端只管 push 脏行、
///   pull 增量；
/// * 网盘是「客户端自己裁决」：WebDAV 只会存文件，所以每台设备在
///   `<同步目录>/devices/<设备 id>.json.gz` 写一份**自己的全量快照**，同步时
///   把所有设备的快照读下来、逐行取版本戳最新的那份，再把合并结果写回自己
///   那份。
///
/// 为什么是「每设备一个文件」而不是「一份共享变更日志」：
/// * 各设备只写自己的文件，**不可能互相踩**，不需要乐观锁和重试；
/// * 一份共享日志要「读全文 → 追加 → 整份写回」，WebDAV 不支持 PATCH/Range
///   追加，并发下必丢数据，而且日志会无限增长还得自己压缩。
///
/// 代价是每台设备的快照里带着整库数据（gzip 后几千条待办约几十 KB），
/// 每次同步要下载其他设备的文件。用 ETag 缓存 + 内容指纹把重复传输挡掉，
/// 实际跑起来很轻。
class WebDavSyncService implements SyncBackend {
  WebDavSyncService({
    required AppDatabase db,
    required SyncStore store,
    WebDavClient Function(WebDavEndpoint endpoint)? clientFactory,
  })  : _db = db,
        _store = store,
        _clientFactory = clientFactory,
        _applier = SyncApplier(db: db);

  final AppDatabase _db;
  final SyncStore _store;

  /// 测试用：替换 WebDAV 客户端的构造方式。
  final WebDavClient Function(WebDavEndpoint endpoint)? _clientFactory;

  final SyncApplier _applier;

  /// 快照格式版本。以后改结构就 +1，旧版本的文件按「不认识」跳过，
  /// 不会把半懂的数据写进库里。
  static const int _format = 1;

  static const String _snapshotSuffix = '.json.gz';

  WebDavClient? _client;
  String _clientKey = '';

  /// 待上传的行数（设置页的「N 条待同步」）。
  @override
  Future<int> pendingCount() async {
    final count = _db.syncQueue.rowId.count();
    final query = _db.selectOnly(_db.syncQueue)..addColumns([count]);
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  /// 当前空间里有多少数据。
  ///
  /// 设置页用它解释「为什么网盘里是空的」：同步只传**当前空间**的数据，
  /// 用户如果平时登录账号用、网盘却配在本机空间，就会看到「同步成功」
  /// 但网盘里只有两个空文件夹 —— 光看界面猜不出来。
  Future<WebDavLocalStats> localStats() async {
    final taskCount = _db.tasks.id.count();
    final taskRow =
        await (_db.selectOnly(_db.tasks)..addColumns([taskCount])).getSingle();
    final sessionCount = _db.focusSessions.id.count();
    final sessionRow = await (_db.selectOnly(_db.focusSessions)
          ..addColumns([sessionCount]))
        .getSingle();
    return WebDavLocalStats(
      tasks: taskRow.read(taskCount) ?? 0,
      sessions: sessionRow.read(sessionCount) ?? 0,
      pending: await pendingCount(),
    );
  }

  /// 测试连接：分步验证「地址 → 认证 → 建目录 → 写文件 → 读列表」。
  ///
  /// 为什么不分一步做完：这四件事失败时用户要做的事完全不同 —— 地址错了
  /// 改地址，密码错了生成应用密码，目录不让写要改共享权限。混成一句
  /// 「没有权限」，用户只能对着网盘反复试。
  Future<WebDavStatus> testConnection() async {
    final config = await _store.load();
    final endpoint = config.webdavEndpoint;
    if (endpoint == null) {
      throw const SyncApiException('还没有填写网盘地址、账号和密码');
    }
    final client = _clientFor(config);

    var step = '连接地址';
    try {
      // ① 地址对不对、账号过不过：PROPFIND 根目录（depth 0，很轻）。
      final root = await client.stat('');
      if (root == null) {
        throw const SyncApiException(
          '这个地址不是 WebDAV 目录：确认它指向网盘的 WebDAV 入口'
          '（通常以 /dav/ 结尾），不是网页地址',
        );
      }

      step = '准备同步目录';
      await client.ensureDirectories();

      // ② 真的写一次：只有这一步能证明「有写权限」，光列目录看不出来。
      step = '写入测试文件';
      final probe = _join(endpoint.syncDir, '.zhaomu-probe');
      await client.putBytes(
        probe,
        utf8.encode('ok'),
        contentType: 'text/plain; charset=utf-8',
      );
      await client.delete(probe);

      step = '读取设备列表';
      final entries = await client.list(_devicesDir(endpoint));
      return WebDavStatus(
        deviceCount: entries
            .where((entry) =>
                !entry.isDirectory && entry.name.endsWith(_snapshotSuffix))
            .length,
        syncDir: endpoint.syncDir.isEmpty ? '（根目录）' : endpoint.syncDir,
      );
    } on SyncApiException catch (error) {
      // 第一步的文案本身就是结论，不用再套一层「连接地址失败」。
      if (step == '连接地址') rethrow;
      throw SyncApiException(
        '$step失败：${error.message}',
        statusCode: error.statusCode,
        retryable: error.retryable,
      );
    }
  }

  /// 完整同步：先下载合并别的设备，再上传自己的快照。
  ///
  /// 顺序和官方一致：先拉后推。先拉到别人的改动，本轮上传的就是合并后的
  /// 结果，不会把自己那份旧数据盖到别人的新数据上。
  @override
  Future<SyncOutcome> sync() async {
    final config = await _store.load();
    final endpoint = config.webdavEndpoint;
    if (endpoint == null) {
      throw const SyncApiException('还没有填写网盘地址、账号和密码');
    }
    _applier.cipher = _store.cipher;

    // 让版本戳接着上次继续，重启后也不会比库里已有的旧。
    Hlc.instance.configure(node: config.node, lastSeen: _store.readLastRev());

    final client = _clientFor(config);
    await client.ensureDirectories();

    // ---- ① 读网盘上其他设备的快照 ----
    final entries = await client.list(_devicesDir(endpoint));
    final files = <WebDavEntry>[
      for (final entry in entries)
        if (!entry.isDirectory && entry.name.endsWith(_snapshotSuffix)) entry,
    ];

    final selfName = _snapshotName(config);
    final pending = await _applier.pendingKeys();
    final cachedEtags = parseWebDavEtags(_store.readWebDavEtags());
    final nextEtags = <String, ({String etag, int size})>{};

    // 每个 (kind, id) 只留版本戳最新的那条。
    final remote = <String, RemoteChange>{};

    for (final file in files) {
      // 自己的文件不用下载：本地就是它的来源，拿自己的旧快照来合并毫无意义。
      if (file.name == selfName) continue;

      final cached = cachedEtags[file.name];
      final download = await client.getBytes(
        _join(_devicesDir(endpoint), file.name),
        etag: cached?.etag ?? '',
      );
      if (download.notModified && cached != null) {
        // 内容没变：上次已经合并过了，这次跳过。
        nextEtags[file.name] = cached;
        continue;
      }
      if (!download.hasBytes) continue; // 列目录之后被删了
      final size = download.bytes!.length;
      final snapshot = _decodeSnapshot(download.bytes!);
      if (snapshot == null) {
        // 坏文件（上传中断、用户手改过）：跳过。不能让一个坏文件把整次同步
        // 拖垮 —— 下次那台设备重新上传就会覆盖成好的。
        continue;
      }
      nextEtags[file.name] = (etag: download.etag, size: size);
      if (snapshot.space.isNotEmpty && snapshot.space != config.webdavSpaceId) {
        // 别的抽屉的快照（两个空间的同步目录填成了同一个），不合并。
        // 账号空间写 `acct:<用户名>`，本机空间写 `local`，见 SyncConfig。
        continue;
      }
      for (final change in snapshot.rows) {
        final key = '${change.kind}:${change.id}';
        final existing = remote[key];
        if (existing == null || Hlc.isNewer(change.rev, existing.rev)) {
          remote[key] = change;
        }
      }
    }

    await _store.saveWebDavEtags(encodeWebDavEtags(nextEtags));

    // ---- ② 挑出比本地新的行 ----
    final incoming = <RemoteChange>[];
    var conflicts = 0;
    for (final change in remote.values) {
      final key = '${change.kind}:${change.id}';
      final localRev = await _applier.revOf(change.kind, change.id);
      // 本地同版本或更新：留着让下面的上传把它推上去。
      if (localRev.isNotEmpty && Hlc.compare(localRev, change.rev) >= 0) {
        continue;
      }
      if (localRev.isEmpty && pending.contains(key)) {
        // 本地新建、还没推过的行，云端不该有同 id 的更新版本；
        // 真有（另一台设备用了同一个 uuid）就让本地赢，下一轮推上去。
        continue;
      }
      // 本地有未推送的改动、但云端版本更新 —— 这就是会被覆盖掉的那条。
      if (pending.contains(key)) conflicts++;
      incoming.add(change);
    }

    // ---- ③ 应用到本地 ----
    final pulled = await _applier.applyRemote(incoming);

    // ---- ④ 上传自己的快照 ----
    final pushed = await _uploadSnapshot(client, config, endpoint);

    final completedAt = DateTime.now();
    await _store.saveProgress(lastSeq: config.lastSeq, at: completedAt);
    await _store.saveLastRev(Hlc.instance.last);

    return SyncOutcome(
      pulled: pulled,
      pushed: pushed,
      conflicts: conflicts,
      completedAt: completedAt,
    );
  }

  /// 只上传自己的改动，不读别人的快照。
  ///
  /// 用户刚改完一条待办时用它：本地才是最新的，先下载一轮纯属浪费流量。
  @override
  Future<SyncOutcome> pushPending() async {
    final config = await _store.load();
    final endpoint = config.webdavEndpoint;
    if (endpoint == null) {
      throw const SyncApiException('还没有填写网盘地址、账号和密码');
    }
    _applier.cipher = _store.cipher;
    Hlc.instance.configure(node: config.node, lastSeen: _store.readLastRev());

    final client = _clientFor(config);
    await client.ensureDirectories();
    final pushed = await _uploadSnapshot(client, config, endpoint);

    final completedAt = DateTime.now();
    await _store.saveProgress(lastSeq: config.lastSeq, at: completedAt);
    await _store.saveLastRev(Hlc.instance.last);

    return SyncOutcome(
      pulled: 0,
      pushed: pushed,
      conflicts: 0,
      completedAt: completedAt,
    );
  }

  /// 生成本设备快照并上传。返回本轮「带着新版本戳」的行数。
  ///
  /// 只有脏行（和从没推过的行）才生成新版本戳：干净行沿用库里已有的那枚，
  /// 这样别的设备看到的还是「同一条」，不会每条都变成「刚改过」。
  Future<int> _uploadSnapshot(
    WebDavClient client,
    SyncConfig config,
    WebDavEndpoint endpoint,
  ) async {
    final dirty = await _applier.pendingKeys();
    final built = await _buildRows(dirty);
    final rows = built.rows;

    // 一条数据都没有也照样写一份**空快照**。
    //
    // 不写的话，网盘上永远看不到这台设备，界面还显示「已是最新」—— 用户
    // 只会觉得「同步说成功了，可网盘里什么都没有」。写一份空快照，至少
    // 「网盘上有几台设备」是对的，另一台设备也能认出这台设备存在。
    //
    // 内容指纹：任何一行的版本戳变了，就说明这份快照和上次不一样。
    // 没变就不上传 —— 每次同步都整份 PUT 会让网盘的历史版本迅速堆满。
    final fingerprint = _fingerprint(rows);
    final selfPath = _join(_devicesDir(endpoint), _snapshotName(config));

    // 光比指纹不够，还要确认网盘上真的还有我这份文件。
    //
    // 「换了一个网盘（或换了目录）、文件被手动删了」这些情况，本地记的
    // 指纹还在，只比指纹就会一直判定「内容没变」而不上传 —— 用户看到的
    // 就是「提示同步成功，网盘里却只有两个空文件夹」。每次多问一次
    // PROPFIND（一个很轻的请求），换来的是一定能自愈。
    final selfEntry = await client.stat(selfPath, directory: false);
    final unchanged =
        selfEntry != null && fingerprint == _store.readWebDavHash();

    if (!unchanged) {
      final payload = <String, Object>{
        'format': _format,
        'space': config.webdavSpaceId,
        'deviceId': config.deviceId,
        'deviceName': config.deviceName.trim().isEmpty
            ? defaultDeviceName()
            : config.deviceName.trim(),
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
        'rows': <Object>[for (final row in rows) row.toJson()],
      };
      // 快照全是文本（重复的字段名、日期、UUID），gzip 通常能压到三成以下。
      final compressed = gzip.encode(utf8.encode(jsonEncode(payload)));
      await client.putBytes(
        selfPath,
        compressed,
        contentType: 'application/gzip',
      );
      await _store.saveWebDavHash(fingerprint);
    }

    // 上传成功才写回版本戳、清队列：失败时 rev 不落库，下次重新生成一份
    // 再传，不会出现「rev 已经变了、数据却没传上去」的半截状态。
    await _applier.commitAccepted(built.changed, <String>[
      for (final row in built.changed) row.id,
    ]);
    return built.changed.length;
  }

  /// 把本地的全部行（含墓碑）读出来，打包成快照里的行。
  ///
  /// 墓碑必须带上：网盘上别的设备存着这条数据删除前的样子，如果本地彻底
  /// 删除之后快照里什么都不留，下次合并那台设备的旧数据就会把任务「复活」。
  /// 官方同步不用操心这个 —— 服务端自己留着变更流水。
  Future<({List<LocalChange> rows, List<LocalChange> changed})> _buildRows(
    Set<String> dirty,
  ) async {
    final rows = <LocalChange>[];
    final changed = <LocalChange>[];
    final revRows = await _db.select(_db.syncRevisions).get();
    final revs = <String, String>{
      for (final row in revRows) '${row.kind}:${row.rowId}': row.rev,
    };

    final tasks = await _db.select(_db.tasks).get();
    final taskIds = <String>{};
    for (final task in tasks) {
      taskIds.add(task.id);
      final key = 'task:${task.id}';
      final stored = revs[key] ?? '';
      // 脏行 / 从没推过的行 → 新版本戳；否则沿用。
      final rev =
          (dirty.contains(key) || stored.isEmpty) ? Hlc.instance.next() : stored;
      final row = LocalChange(
        kind: 'task',
        id: task.id,
        rev: rev,
        deleted: task.deleted,
        payload: await _sealPayload(SyncCodec.taskToJson(task, rev: rev)),
      );
      rows.add(row);
      if (rev != stored) changed.add(row);
    }

    final sessions = await _db.select(_db.focusSessions).get();
    final sessionIds = <String>{};
    for (final session in sessions) {
      sessionIds.add(session.id);
      final key = 'focus:${session.id}';
      final stored = revs[key] ?? '';
      final rev =
          (dirty.contains(key) || stored.isEmpty) ? Hlc.instance.next() : stored;
      final row = LocalChange(
        kind: 'focus',
        id: session.id,
        rev: rev,
        deleted: session.deleted,
        payload: await _sealPayload(SyncCodec.sessionToJson(session, rev: rev)),
      );
      rows.add(row);
      if (rev != stored) changed.add(row);
    }

    // 业务表里已经没有、但版本戳还留着的行 = 已经推送过的墓碑。
    for (final revRow in revRows) {
      final stillThere = revRow.kind == 'task'
          ? taskIds.contains(revRow.rowId)
          : sessionIds.contains(revRow.rowId);
      if (stillThere) continue;
      if (revRow.kind != 'task' && revRow.kind != 'focus') continue;
      final key = '${revRow.kind}:${revRow.rowId}';
      final rev =
          dirty.contains(key) ? Hlc.instance.next() : revRow.rev;
      if (rev.isEmpty) continue;
      final row = LocalChange(
        kind: revRow.kind,
        id: revRow.rowId,
        rev: rev,
        deleted: true,
        payload: await _sealPayload(<String, dynamic>{
          'id': revRow.rowId,
          'deleted': true,
          'rev': rev,
        }),
      );
      rows.add(row);
      if (rev != revRow.rev) changed.add(row);
    }

    return (rows: rows, changed: changed);
  }

  /// 推送前加密载荷；没开加密时原样返回。
  Future<Map<String, dynamic>> _sealPayload(
    Map<String, dynamic> payload,
  ) async {
    final cipher = _applier.cipher;
    if (cipher == null) return payload;
    return cipher.sealPayload(payload);
  }

  /// 内容指纹：行数 + 所有 `kind:id:rev` 的 32 位 FNV。
  ///
  /// 不用 `String.hashCode`：Dart 的字符串哈希每个进程都重新播种，跨启动
  /// 不可比。这里只用来判断「和上一次上传比变了没」，碰撞的最坏结果也只是
  /// 少传一次，下次任何改动都会带上完整数据，不会丢东西。
  static String _fingerprint(List<LocalChange> rows) {
    var hash = 0x811c9dc5;
    for (final row in rows) {
      for (final unit in utf8.encode('${row.kind}:${row.id}:${row.rev},')) {
        hash ^= unit;
        hash = (hash * 0x01000193) & 0xffffffff;
      }
    }
    return '${rows.length}-${hash.toRadixString(16)}';
  }

  /// 解析一份设备快照。坏数据返回 null，由调用方跳过。
  static _Snapshot? _decodeSnapshot(Uint8List bytes) {
    if (bytes.isEmpty) return null;
    String? text;
    try {
      text = utf8.decode(gzip.decode(bytes));
    } catch (_) {
      // 不是 gzip：可能是用户手改过、或者别的工具传了明文 JSON。
      try {
        text = utf8.decode(bytes);
      } catch (_) {
        return null;
      }
    }
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      // 格式版本不认识就当没有：宁可这次不同步，也不要把半懂的数据写进库。
      if (decoded['format'] != _format) return null;
      final rawRows = decoded['rows'];
      if (rawRows is! List) return null;
      final rows = <RemoteChange>[];
      for (final raw in rawRows) {
        final change = RemoteChange.tryParse(raw);
        // 版本戳是裁决的唯一依据，没有它这条就没法比较新旧，直接丢。
        if (change != null && change.rev.isNotEmpty) rows.add(change);
      }
      return _Snapshot(
        deviceId: '${decoded['deviceId'] ?? ''}',
        deviceName: '${decoded['deviceName'] ?? ''}',
        space: '${decoded['space'] ?? ''}',
        rows: rows,
      );
    } catch (_) {
      return null;
    }
  }

  static String _snapshotName(SyncConfig config) =>
      '${config.deviceId}$_snapshotSuffix';

  /// `devices/` 目录在同步目录下的相对路径。
  static String _devicesDir(WebDavEndpoint endpoint) =>
      _join(endpoint.syncDir, 'devices');

  /// 图片目录。`attachment_sync.dart` 里上传下载图片时用同一个路径。
  static String attachmentsDir(WebDavEndpoint endpoint) =>
      _join(endpoint.syncDir, 'attachments');

  static String _join(String a, String b) {
    if (a.isEmpty) return b;
    if (b.isEmpty) return a;
    return '$a/$b';
  }

  WebDavClient _clientFor(SyncConfig config) {
    final endpoint = config.webdavEndpoint;
    if (endpoint == null) {
      throw const SyncApiException('还没有填写网盘地址、账号和密码');
    }
    final key = '${endpoint.baseUrl}|${endpoint.username}|'
        '${endpoint.password}|${endpoint.rootPath}|${endpoint.insecureTls}';
    if (_client == null || _clientKey != key) {
      _client?.close();
      _client = _clientFactory?.call(endpoint) ?? WebDavClient(endpoint: endpoint);
      _clientKey = key;
    }
    return _client!;
  }

  /// 应用退出时关掉连接池。
  @override
  void dispose() {
    _client?.close();
    _client = null;
    _clientKey = '';
  }
}
