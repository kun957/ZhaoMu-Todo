import 'package:drift/drift.dart';

import '../core/hlc.dart';
import 'database.dart';
import 'sync_applier.dart';
import 'sync_client.dart';
import 'sync_store.dart';

/// 一次同步的结果，界面拿它拼提示。
class SyncOutcome {
  const SyncOutcome({
    required this.pulled,
    required this.pushed,
    required this.conflicts,
    required this.completedAt,
  });

  /// 从云端应用下来的行数。
  final int pulled;

  /// 推到云端的行数。
  final int pushed;

  /// 被云端更新版本覆盖掉的本地行数。
  final int conflicts;

  final DateTime completedAt;

  bool get changedAnything => pulled > 0 || pushed > 0;
}

/// 两种同步方式的公共接口。
///
/// 官方同步走 [SyncService]，网盘同步走 `WebDavSyncService`。调度器只依赖
/// 这个接口，不用到处写 `if (mode == webdav)`；新增第三种同步方式时，
/// 只要再实现一遍这三个方法。
abstract class SyncBackend {
  /// 完整同步：先拉后推。
  Future<SyncOutcome> sync();

  /// 只把本地改动推上去。
  Future<SyncOutcome> pushPending();

  /// 待上传的行数。
  Future<int> pendingCount();

  void dispose();
}

/// 云同步引擎。
///
/// 它不是「把本地库上传到云端」，而是**两个副本互相对账**：
/// * 本地每次写入都会进 `sync_queue`（SQLite 触发器负责，见 `database.dart`）；
/// * 同步时先拉云端增量、按 HLC 版本戳逐行裁决，再把本地脏行推上去。
///
/// 三条不变量，改动时别破坏：
/// 1. **本地永远是权威副本**。任何网络失败都只影响「这次没同步上」，
///    绝不会回滚或丢本地数据 —— 推送成功后才会清队列。
/// 2. **版本戳只在推送那一刻生成**。收集阶段只读，失败重试时重新生成，
///    所以不会出现「rev 已经写回、队列却清空」的半截状态。
/// 3. **应用云端数据必须同时清队列**。否则刚拉下来的行又被当成脏行推回去，
///    两台设备会来回弹皮球。
///
/// 落库那一层（第 2、3 条）现在在 [SyncApplier] 里，和网盘同步共用。
class SyncService implements SyncBackend {
  SyncService({
    required AppDatabase db,
    required SyncStore store,
    SyncClient Function(SyncConfig config)? clientFactory,
  })  : _db = db,
        _store = store,
        _clientFactory = clientFactory,
        _applier = SyncApplier(db: db);

  final AppDatabase _db;
  final SyncStore _store;

  /// 真正落库的那一层（合并、出队、写版本戳）。网盘同步共用同一份实现。
  final SyncApplier _applier;

  /// 测试用：替换 HTTP 客户端的构造方式。为空时走真实的 [SyncClient]。
  final SyncClient Function(SyncConfig config)? _clientFactory;

  SyncClient? _client;

  /// 当前连接对应的 key，地址或同步码一变就重建客户端。
  String _clientKey = '';

  /// 单批推送/拉取的行数。云端一次处理太多会超 CPU 限额，也更容易超时。
  static const int _batchSize = 100;

  /// pull 最多翻几页。防止服务端 hasMore 一直为真时死循环。
  static const int _maxPullPages = 20;

  /// 推送最多几轮。每轮 100 条，两万条封顶。
  static const int _maxPushRounds = 200;

  /// 把本地所有行标成「待推送」，让下一次同步全量重推一遍。
  ///
  /// 只在「刚开启数据加密」时用：服务端上还躺着明文旧行，必须让每一行都
  /// 带新版本戳重推，明文才会被彻底覆盖。
  Future<int> requeueAllRows() async {
    final config = await _store.load();
    if (!config.serverConfigured) {
      throw const SyncApiException('还没有填写服务地址和同步码');
    }
    _applier.cipher = _store.cipher;
    return _applier.markAllDirty();
  }

  /// 待上传的行数（设置页的「N 条待同步」）。
  @override
  Future<int> pendingCount() async {
    final count = _db.syncQueue.rowId.count();
    final query = _db.selectOnly(_db.syncQueue)..addColumns([count]);
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  /// 测试连接：验证地址和同步码，顺便拿云端规模。
  Future<SyncServerStatus> testConnection() async {
    final config = await _store.load();
    if (!config.serverConfigured) {
      throw const SyncApiException('还没有填写服务地址和同步码');
    }
    return _clientFor(config).status();
  }

  /// 生成一个一次性配对码，给另一台设备扫。
  Future<PairTicket> createPairTicket() async {
    final config = await _store.load();
    if (!config.serverConfigured) {
      throw const SyncApiException('还没有连接云同步');
    }
    return _clientFor(config).createPairTicket();
  }

  /// 执行一次完整同步：先拉、再推。
  ///
  /// 先拉后推是刻意的：多数冲突其实是「另一台设备已经改过、本机还没看到」，
  /// 先拉到本地就能少一批无谓的覆盖。
  @override
  Future<SyncOutcome> sync() async {
    final config = await _store.load();
    if (!config.serverConfigured) {
      throw const SyncApiException('还没有填写服务地址和同步码');
    }
    _applier.cipher = _store.cipher;

    // 让版本戳接着上次继续，重启后也不会比库里已有的旧。
    Hlc.instance.configure(
      node: config.node,
      lastSeen: _store.readLastRev(),
    );

    final client = _clientFor(config);

    // 顺手刷新专业版状态。放在最前面：即使后面 push 被 402 挡下，
    // 本地缓存也已经变成准确的「已到期」，界面不会还挂着「剩余 20 天」。
    // 刷新失败不抛：老部署的服务端不返回这个字段，订阅状态沿用缓存即可，
    // 连接问题留给后面的 pull / push 去报。
    try {
      final subscription = (await client.status()).subscription;
      if (subscription != null) {
        await _store.saveSubscription(
          state: subscription.state,
          expiresAt: subscription.expiresAt,
        );
      }
    } on SyncApiException {
      // 忽略：真正的错误由下面的拉取和推送来报。
    }

    var lastSeq = config.lastSeq;
    var pulled = 0;
    var pushed = 0;
    var conflicts = 0;

    // ---- ① 拉云端增量 ----
    for (var page = 0; page < _maxPullPages; page++) {
      final outcome = await client.pull(since: lastSeq, limit: 200);
      if (outcome.changes.isEmpty) break;
      pulled += await _applier.applyRemote(outcome.changes);
      lastSeq = outcome.nextSeq;
      if (!outcome.hasMore) break;
    }

    // ---- ② 推本地脏行 ----
    final pushedResult = await _pushLoop(config, client, lastSeq);
    pushed = pushedResult.pushed;
    conflicts = pushedResult.conflicts;

    final completedAt = DateTime.now();
    await _store.saveProgress(lastSeq: lastSeq, at: completedAt);
    await _store.saveLastRev(Hlc.instance.last);

    return SyncOutcome(
      pulled: pulled,
      pushed: pushed,
      conflicts: conflicts,
      completedAt: completedAt,
    );
  }

  /// 只把本地改动推上去，不拉云端。
  ///
  /// 「用户刚改完一条任务」这种场景用它：本地才是最新的，先拉一遍纯属浪费
  /// 一个来回。真正需要合并的动作（启动、回前台、手动）才走完整 [sync]。
  @override
  Future<SyncOutcome> pushPending() async {
    final config = await _store.load();
    if (!config.serverConfigured) {
      throw const SyncApiException('还没有填写服务地址和同步码');
    }
    _applier.cipher = _store.cipher;
    Hlc.instance.configure(
      node: config.node,
      lastSeen: _store.readLastRev(),
    );

    final client = _clientFor(config);
    final result = await _pushLoop(config, client, config.lastSeq);

    final completedAt = DateTime.now();
    await _store.saveProgress(lastSeq: config.lastSeq, at: completedAt);
    await _store.saveLastRev(Hlc.instance.last);
    return SyncOutcome(
      pulled: 0,
      pushed: result.pushed,
      conflicts: result.conflicts,
      completedAt: completedAt,
    );
  }

  /// 分批推送脏行，直到队列空。
  Future<({int pushed, int conflicts})> _pushLoop(
    SyncConfig config,
    SyncClient client,
    int lastSeq,
  ) async {
    var pushed = 0;
    var conflicts = 0;
    for (var round = 0; round < _maxPushRounds; round++) {
      final pending = await _collectLocalChanges(limit: _batchSize);
      if (pending.changes.isEmpty) break;

      final outcome = await client.push(
        deviceId: config.deviceId,
        lastSeq: lastSeq,
        changes: pending.changes,
      );

      // 只有服务端确认接受的行，才写回版本戳并出队。
      await _applier.commitAccepted(pending.changes, outcome.accepted);
      pushed += outcome.accepted.length;

      // 服务端已有更新版本：接受它，覆盖本地并出队。
      for (final conflict in outcome.conflicts) {
        await _applier.applyConflict(conflict);
        conflicts++;
      }

      // 一轮下来既没接受也没冲突，说明这批行有问题（例如永远被拒），
      // 直接停下，免得无限重试。
      if (outcome.accepted.isEmpty && outcome.conflicts.isEmpty) break;
      if (pending.changes.length < _batchSize) break;
    }
    return (pushed: pushed, conflicts: conflicts);
  }

  /// 收集脏行并就地生成版本戳（只读，不落库）。
  ///
  /// 「行 → 载荷」的转换在 [SyncApplier.buildRow] 里，和网盘同步共用一份：
  /// 一条待办在两种同步方式下必须是同一个 JSON，否则从服务器换到网盘时，
  /// 对端会把它当成另一条数据。
  Future<_PendingBatch> _collectLocalChanges({required int limit}) async {
    final queued = await (_db.select(_db.syncQueue)
          ..orderBy([(q) => OrderingTerm(expression: q.queuedAt)])
          ..limit(limit))
        .get();
    if (queued.isEmpty) return const _PendingBatch([]);

    final changes = <LocalChange>[];
    for (final item in queued) {
      final rev = Hlc.instance.next();
      final change = await _applier.buildRow(
        kind: item.kind,
        id: item.rowId,
        rev: rev,
      );
      // 未知 kind 直接跳过：可能是旧版本留下的脏数据，不该阻断整次同步。
      if (change != null) changes.add(change);
    }
    return _PendingBatch(changes);
  }

  SyncClient _clientFor(SyncConfig config) {
    final key = '${config.baseUrl}|${config.token}';
    if (_client == null || _clientKey != key) {
      _client?.close();
      _client = _clientFactory?.call(config) ??
          SyncClient(
            baseUrl: config.baseUrl,
            token: config.token,
          );
      _clientKey = key;
    }
    return _client!;
  }

  /// 用兑换码开通 / 续期专业版。
  ///
  /// 成功后把新到期时间写进本地缓存：界面立刻能显示新的剩余天数，
  /// 下次离线开机也不会退回旧值。
  Future<SyncSubscription> redeem(String code) async {
    final config = await _store.load();
    if (!config.serverConfigured) {
      throw const SyncApiException('还没有填写服务地址和同步码');
    }
    final subscription = await _clientFor(config).redeem(code);
    await _store.saveSubscription(
      state: subscription.state,
      expiresAt: subscription.expiresAt,
    );
    return subscription;
  }

  /// 只拉一次订阅状态写进本地缓存，不碰任务数据。
  ///
  /// 购买页进入、核销成功后用它：走完整 [sync] 要先拉一遍全部增量，太重，
  /// 而且这里只需要一个几十字节的订阅字段。拉不到就沿用缓存。
  Future<SyncSubscription?> refreshSubscription() async {
    final config = await _store.load();
    if (!config.serverConfigured) return null;
    final subscription = (await _clientFor(config).status()).subscription;
    if (subscription != null) {
      await _store.saveSubscription(
        state: subscription.state,
        expiresAt: subscription.expiresAt,
      );
    }
    return subscription;
  }

  /// 购买页的价格、收款码和提示语。
  Future<BillingConfig> billingConfig() async {
    final client = await _clientForConfig();
    return client.billingConfig();
  }

  /// 下一单。价格和天数由服务端定，这里只传档位。
  Future<BillingOrder> createOrder(int days) async {
    final client = await _clientForConfig();
    return client.createOrder(days);
  }

  /// 查订单状态（购买页轮询用）。
  Future<BillingOrder> getOrder(String id) async {
    final client = await _clientForConfig();
    return client.getOrder(id);
  }

  /// 用户点「我已付款」。
  Future<BillingOrder> submitOrder(String id) async {
    final client = await _clientForConfig();
    return client.submitOrder(id);
  }

  /// 用户点错了「我已付款」：撤回提交，回到待付款。
  Future<BillingOrder> reopenOrder(String id) async {
    final client = await _clientForConfig();
    return client.reopenOrder(id);
  }

  /// 查「我手上还有没有没结的单」，没有返回 null。
  Future<BillingOrder?> currentOrder() async {
    final client = await _clientForConfig();
    return client.currentOrder();
  }

  /// 拿一个已经读好配置的客户端；没配置就直接报人话。
  Future<SyncClient> _clientForConfig() async {
    final config = await _store.load();
    if (!config.serverConfigured) {
      throw const SyncApiException('还没有填写服务地址和同步码');
    }
    return _clientFor(config);
  }

  /// 应用退出时关掉连接池。
  @override
  void dispose() {
    _client?.close();
    _client = null;
    _clientKey = '';
  }
}

/// 内部用：一轮待推送的行。
class _PendingBatch {
  const _PendingBatch(this.changes);

  final List<LocalChange> changes;
}
