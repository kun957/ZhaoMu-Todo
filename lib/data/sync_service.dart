import 'package:drift/drift.dart';

import '../core/hlc.dart';
import 'database.dart';
import 'sync_client.dart';
import 'sync_codec.dart';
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
class SyncService {
  SyncService({
    required AppDatabase db,
    required SyncStore store,
    SyncClient Function(SyncConfig config)? clientFactory,
  })  : _db = db,
        _store = store,
        _clientFactory = clientFactory;

  final AppDatabase _db;
  final SyncStore _store;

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

  /// 待上传的行数（设置页的「N 条待同步」）。
  Future<int> pendingCount() async {
    final count = _db.syncQueue.rowId.count();
    final query = _db.selectOnly(_db.syncQueue)..addColumns([count]);
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  /// 测试连接：验证地址和同步码，顺便拿云端规模。
  Future<SyncServerStatus> testConnection() async {
    final config = await _store.load();
    if (!config.configured) {
      throw const SyncApiException('还没有填写服务地址和同步码');
    }
    return _clientFor(config).status();
  }

  /// 生成一个一次性配对码，给另一台设备扫。
  Future<PairTicket> createPairTicket() async {
    final config = await _store.load();
    if (!config.configured) {
      throw const SyncApiException('还没有连接云同步');
    }
    return _clientFor(config).createPairTicket();
  }

  /// 执行一次完整同步：先拉、再推。
  ///
  /// 先拉后推是刻意的：多数冲突其实是「另一台设备已经改过、本机还没看到」，
  /// 先拉到本地就能少一批无谓的覆盖。
  Future<SyncOutcome> sync() async {
    final config = await _store.load();
    if (!config.configured) {
      throw const SyncApiException('还没有填写服务地址和同步码');
    }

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
      pulled += await _applyRemote(outcome.changes);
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
  Future<SyncOutcome> pushPending() async {
    final config = await _store.load();
    if (!config.configured) {
      throw const SyncApiException('还没有填写服务地址和同步码');
    }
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
      final pending = await _collectLocalChanges(config, limit: _batchSize);
      if (pending.changes.isEmpty) break;

      final outcome = await client.push(
        deviceId: config.deviceId,
        lastSeq: lastSeq,
        changes: pending.changes,
      );

      // 只有服务端确认接受的行，才写回版本戳并出队。
      await _commitAccepted(pending.changes, outcome.accepted);
      pushed += outcome.accepted.length;

      // 服务端已有更新版本：接受它，覆盖本地并出队。
      for (final conflict in outcome.conflicts) {
        await _applyConflict(conflict);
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
  Future<_PendingBatch> _collectLocalChanges(
    SyncConfig config, {
    required int limit,
  }) async {
    final queued = await (_db.select(_db.syncQueue)
          ..orderBy([(q) => OrderingTerm(expression: q.queuedAt)])
          ..limit(limit))
        .get();
    if (queued.isEmpty) return const _PendingBatch([]);

    final changes = <LocalChange>[];
    for (final item in queued) {
      final rev = Hlc.instance.next();
      if (item.kind == 'task') {
        final row = await (_db.select(_db.tasks)
              ..where((t) => t.id.equals(item.rowId)))
            .getSingleOrNull();
        if (row == null) {
          // 已经被彻底删除：推一个只带 id 的墓碑，让对端也删掉。
          changes.add(
            LocalChange(
              kind: 'task',
              id: item.rowId,
              rev: rev,
              deleted: true,
              payload: <String, dynamic>{
                'id': item.rowId,
                'deleted': true,
                'rev': rev,
              },
            ),
          );
        } else {
          changes.add(
            LocalChange(
              kind: 'task',
              id: row.id,
              rev: rev,
              deleted: row.deleted,
              payload: SyncCodec.taskToJson(row, rev: rev),
            ),
          );
        }
      } else if (item.kind == 'focus') {
        final row = await (_db.select(_db.focusSessions)
              ..where((f) => f.id.equals(item.rowId)))
            .getSingleOrNull();
        if (row == null) {
          changes.add(
            LocalChange(
              kind: 'focus',
              id: item.rowId,
              rev: rev,
              deleted: true,
              payload: <String, dynamic>{
                'id': item.rowId,
                'deleted': true,
                'rev': rev,
              },
            ),
          );
        } else {
          changes.add(
            LocalChange(
              kind: 'focus',
              id: row.id,
              rev: rev,
              deleted: row.deleted,
              payload: SyncCodec.sessionToJson(row, rev: rev),
            ),
          );
        }
      }
      // 未知 kind 直接跳过：可能是旧版本留下的脏数据，不该阻断整次同步。
    }
    return _PendingBatch(changes);
  }

  /// 服务端已接受：写回版本戳并出队。
  ///
  /// 写回 rev 会再次触发 UPDATE 触发器把自己塞进队列，所以「写 rev」和
  /// 「删队列」必须在同一个事务里，顺序也不能反。
  Future<void> _commitAccepted(
    List<LocalChange> changes,
    List<String> accepted,
  ) async {
    if (accepted.isEmpty) return;
    final acceptedSet = accepted.toSet();
    await _db.transaction(() async {
      for (final change in changes) {
        if (!acceptedSet.contains(change.id)) continue;
        await _putRev(change.kind, change.id, change.rev);
        await _dequeue(change.kind, change.id);
      }
    });
  }

  /// 把云端数据写进本地。
  ///
  /// 返回真正应用的行数。规则是逐行 LWW：
  /// * 本地没有 → 插入；
  /// * 本地更旧（或从没同步过）→ 覆盖；
  /// * 本地同版本或更新 → **跳过**，留着让 push 把它推上去。
  ///
  /// 「同版本也跳过」是刻意的，也是这段代码最容易被改坏的一处：
  /// 本地一次性改动（软删除、勾选完成、改标题）只写业务表，**不动
  /// `sync_revisions.rev`** —— rev 只在推送成功那一刻才生成并写回。所以
  /// 「删了一条待办、还没推上去」时，本地 rev 仍是上一次推送的那一枚，
  /// 和云端一模一样。若把相等当成「云端不旧」而覆盖，就会用删除前的
  /// 旧内容把删除抹掉，用户看到的就是「删掉的待办，一下拉同步又回来了」。
  ///
  /// 墓碑特殊处理：本地压根没有这一行、云端又只带了 id 时，不建一条
  /// 「(无标题)」的空壳任务 —— 那会凭空冒出一条删掉的待办。
  /// 反过来，本地已彻底删除（物理删除，墓碑还在队列里等推送）时，云端
  /// 历史变更里依然留着它的旧版本，也不能插回来，否则已删的任务会复活。
  Future<int> _applyRemote(List<RemoteChange> changes) async {
    var applied = 0;
    final pending = await _pendingKeys();
    await _db.transaction(() async {
      for (final change in changes) {
        Hlc.instance.observe(change.rev);
        if (change.kind == 'task') {
          final local = await (_db.select(_db.tasks)
                ..where((t) => t.id.equals(change.id)))
              .getSingleOrNull();
          if (local != null) {
            final localRev = await _revOf('task', change.id);
            // 空串表示这一行从没推过，云端的版本优先。
            if (localRev.isNotEmpty &&
                Hlc.compare(localRev, change.rev) >= 0) {
              continue;
            }
          } else if (pending.contains('task:${change.id}')) {
            // 本地已物理删除，墓碑还在队列里等推送，别让它复活。
            continue;
          }

          if (change.deleted) {
            if (local == null) {
              await _dequeue('task', change.id);
              continue;
            }
            // 写之前先清队列：本地这一行如果还没推上去，sync_queue 里
            // 就有一条 (kind, id)。SQLite 在 UPSERT 的 DO UPDATE 分支里
            // 执行 AFTER UPDATE 触发器时，触发器内的 INSERT OR IGNORE
            // 撞上主键并不会被忽略，而是直接抛 1555（sync_queue.kind,
            // sync_queue.row_id）。写之前删掉，触发器入队就不会冲突；
            // 写完再删一次，清掉这次写入刚产生的那条。
            await _dequeue('task', change.id);
            await (_db.update(_db.tasks)
                  ..where((t) => t.id.equals(change.id)))
                .write(
              TasksCompanion(
                deleted: const Value(true),
                deletedAt: Value(local.deletedAt ?? DateTime.now()),
                updatedAt: Value(DateTime.now()),
              ),
            );
            await _putRev('task', change.id, change.rev);
            await _dequeue('task', change.id);
            applied++;
            continue;
          }

          final row = SyncCodec.taskFromJson(change.payload);
          // 同上：先清队列再 UPSERT，避免触发器里的 INSERT OR IGNORE
          // 在 ON CONFLICT DO UPDATE 分支中撞上主键。
          await _dequeue('task', change.id);
          await _db
              .into(_db.tasks)
              .insertOnConflictUpdate(row.copyWith(id: change.id));
          await _putRev('task', change.id, change.rev);
          await _dequeue('task', change.id);
          applied++;
        } else if (change.kind == 'focus') {
          final local = await (_db.select(_db.focusSessions)
                ..where((f) => f.id.equals(change.id)))
              .getSingleOrNull();
          if (local != null) {
            final localRev = await _revOf('focus', change.id);
            // 同任务分支：同版本也要跳过，否则本地刚删掉的那条专注记录
            // 会被云端的旧版本写回来。
            if (localRev.isNotEmpty &&
                Hlc.compare(localRev, change.rev) >= 0) {
              continue;
            }
          } else if (pending.contains('focus:${change.id}')) {
            continue;
          }

          if (change.deleted) {
            if (local == null) {
              await _dequeue('focus', change.id);
              continue;
            }
            // 先清队列再写，理由与任务分支相同：UPSERT 的 DO UPDATE
            // 分支里，触发器内的 INSERT OR IGNORE 撞主键会抛 1555。
            await _dequeue('focus', change.id);
            await (_db.update(_db.focusSessions)
                  ..where((f) => f.id.equals(change.id)))
                .write(
              const FocusSessionsCompanion(deleted: Value(true)),
            );
            await _putRev('focus', change.id, change.rev);
            await _dequeue('focus', change.id);
            applied++;
            continue;
          }

          final row = SyncCodec.sessionFromJson(change.payload);
          await _dequeue('focus', change.id);
          await _db
              .into(_db.focusSessions)
              .insertOnConflictUpdate(row.copyWith(id: change.id));
          await _putRev('focus', change.id, change.rev);
          await _dequeue('focus', change.id);
          applied++;
        }
      }
    });
    return applied;
  }

  /// 服务端回了冲突：按同一套规则合并云端那份。
  ///
  /// 云端 rev 更新就覆盖本地；同版本则跳过（本地那份还没推上去，
  /// 下一轮 push 会带着新 rev 再试一次）。
  Future<void> _applyConflict(RemoteChange conflict) async {
    await _applyRemote(<RemoteChange>[conflict]);
  }

  /// 本地还有待推送改动的行，键是 `kind:rowId`。
  ///
  /// 用来区分「云端在更新本地已有行」和「本地已经删了、只是墓碑还没推上去」：
  /// 后者若照云端插回来，用户彻底删掉的任务会凭空复活。
  Future<Set<String>> _pendingKeys() async {
    final rows = await _db.select(_db.syncQueue).get();
    return <String>{for (final row in rows) '${row.kind}:${row.rowId}'};
  }

  Future<void> _dequeue(String kind, String id) async {
    await (_db.delete(_db.syncQueue)
          ..where((q) => q.kind.equals(kind) & q.rowId.equals(id)))
        .go();
  }

  /// 读某一行的版本戳；从没同步过就是空串。
  Future<String> _revOf(String kind, String id) async {
    final row = await (_db.select(_db.syncRevisions)
          ..where((r) => r.kind.equals(kind) & r.rowId.equals(id)))
        .getSingleOrNull();
    return row?.rev ?? '';
  }

  /// 写入某一行的版本戳。
  Future<void> _putRev(String kind, String id, String rev) async {
    await _db.into(_db.syncRevisions).insertOnConflictUpdate(
          SyncRevisionsCompanion.insert(
            kind: kind,
            rowId: id,
            rev: rev,
            updatedAt: DateTime.now(),
          ),
        );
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
    if (!config.configured) {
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
    if (!config.configured) return null;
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

  /// 查「我手上还有没有没结的单」，没有返回 null。
  Future<BillingOrder?> currentOrder() async {
    final client = await _clientForConfig();
    return client.currentOrder();
  }

  /// 拿一个已经读好配置的客户端；没配置就直接报人话。
  Future<SyncClient> _clientForConfig() async {
    final config = await _store.load();
    if (!config.configured) {
      throw const SyncApiException('还没有填写服务地址和同步码');
    }
    return _clientFor(config);
  }

  /// 应用退出时关掉连接池。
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
