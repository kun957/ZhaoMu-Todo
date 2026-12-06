import 'package:drift/drift.dart';

import '../core/hlc.dart';
import 'database.dart';
import 'sync_client.dart';
import 'sync_codec.dart';
import 'sync_crypto.dart';

/// 同步的「对账层」：把行读成载荷、把云端的行合并进本地、维护版本戳和脏行队列。
///
/// 抽出来的原因：官方同步是「服务端裁决」，网盘同步是「客户端自己裁决」，
/// 传输和流程完全不同，但**落到本地库上的动作一模一样** —— 都是逐行 LWW、
/// 都要先清队列再 UPSERT、都要在推送成功后写回 rev。两套各写一遍迟早写得
/// 不一样，然后出现「走服务器删掉的任务，换网盘同步又回来了」这种鬼故事。
///
/// 三条不变量（和原来 `SyncService` 里那段一脉相承，改之前先读一遍）：
/// 1. 本地永远是权威副本：应用云端数据只在「云端确实更新」时发生。
/// 2. 应用云端数据必须同时清队列，否则刚拉下来的行又被当成脏行推回去。
/// 3. 写业务表之前先清队列：SQLite 在 UPSERT 的 DO UPDATE 分支里执行
///    AFTER UPDATE 触发器时，触发器内的 `INSERT ... WHERE NOT EXISTS` 撞上
///    主键会抛 1555（v8 之前的版本是真崩过的）。
class SyncApplier {
  SyncApplier({required AppDatabase db}) : _db = db;

  final AppDatabase _db;

  /// 当前空间的加解密器。为空表示这个空间还没开加密（明文照旧）。
  ///
  /// 两个同步后端共用同一份 [SyncApplier]，所以在这里挂一次，官方同步和
  /// 网盘同步就都自动跟着加密/解密，不用各写一遍。
  SyncCrypto? cipher;

  /// 读一行业务数据，转成要同步的载荷。
  ///
  /// [rev] 由调用方决定（官方同步每次推送现生成、网盘同步优先沿用上次的）。
  /// 业务行已经被物理删除时返回一个只带 id 的墓碑，让对端也删掉。
  ///
  /// 返回 null 表示 kind 不认识（旧版本留下的脏数据），调用方跳过即可。
  Future<LocalChange?> buildRow({
    required String kind,
    required String id,
    required String rev,
  }) async {
    if (kind == 'task') {
      final row = await (_db.select(_db.tasks)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (row == null) {
        return LocalChange(
          kind: 'task',
          id: id,
          rev: rev,
          deleted: true,
          payload: await _sealPayload(
            <String, dynamic>{'id': id, 'deleted': true, 'rev': rev},
          ),
        );
      }
      return LocalChange(
        kind: 'task',
        id: row.id,
        rev: rev,
        deleted: row.deleted,
        payload: await _sealPayload(SyncCodec.taskToJson(row, rev: rev)),
      );
    }
    if (kind == 'focus') {
      final row = await (_db.select(_db.focusSessions)
            ..where((f) => f.id.equals(id)))
          .getSingleOrNull();
      if (row == null) {
        return LocalChange(
          kind: 'focus',
          id: id,
          rev: rev,
          deleted: true,
          payload: await _sealPayload(
            <String, dynamic>{'id': id, 'deleted': true, 'rev': rev},
          ),
        );
      }
      return LocalChange(
        kind: 'focus',
        id: row.id,
        rev: rev,
        deleted: row.deleted,
        payload: await _sealPayload(SyncCodec.sessionToJson(row, rev: rev)),
      );
    }
    return null;
  }

  /// 把云端数据写进本地。
  ///
  /// 返回真正应用的行数。规则是逐行 LWW：
  /// * 本地没有 → 插入；
  /// * 本地更旧（或从没同步过）→ 覆盖；
  /// * 本地同版本或更新 → **跳过**，留着让推送把它推上去。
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
  Future<int> applyRemote(List<RemoteChange> changes) async {
    var applied = 0;
    final pending = await pendingKeys();
    await _db.transaction(() async {
      for (final change in changes) {
        Hlc.instance.observe(change.rev);
        if (change.kind == 'task') {
          final local = await (_db.select(_db.tasks)
                ..where((t) => t.id.equals(change.id)))
              .getSingleOrNull();
          if (local != null) {
            final localRev = await revOf('task', change.id);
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
              await dequeue('task', change.id);
              continue;
            }
            // 写之前先清队列：本地这一行如果还没推上去，sync_queue 里
            // 就有一条 (kind, id)。SQLite 在 UPSERT 的 DO UPDATE 分支里
            // 执行 AFTER UPDATE 触发器时，触发器内的 INSERT ... WHERE
            // NOT EXISTS 撞上主键并不会被忽略，而是直接抛 1555。写之前
            // 删掉，触发器入队就不会冲突；写完再删一次，清掉这次写入
            // 刚产生的那条。
            await dequeue('task', change.id);
            await (_db.update(_db.tasks)
                  ..where((t) => t.id.equals(change.id)))
                .write(
              TasksCompanion(
                deleted: const Value(true),
                deletedAt: Value(local.deletedAt ?? DateTime.now()),
                updatedAt: Value(DateTime.now()),
              ),
            );
            await putRev('task', change.id, change.rev);
            await dequeue('task', change.id);
            applied++;
            continue;
          }

          final row = SyncCodec.taskFromJson(
            await _openPayload(change.payload),
          );
          // 同上：先清队列再 UPSERT，避免触发器在 ON CONFLICT DO UPDATE
          // 分支里撞上主键。
          await dequeue('task', change.id);
          await _db
              .into(_db.tasks)
              .insertOnConflictUpdate(row.copyWith(id: change.id));
          await putRev('task', change.id, change.rev);
          await dequeue('task', change.id);
          applied++;
        } else if (change.kind == 'focus') {
          final local = await (_db.select(_db.focusSessions)
                ..where((f) => f.id.equals(change.id)))
              .getSingleOrNull();
          if (local != null) {
            final localRev = await revOf('focus', change.id);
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
              await dequeue('focus', change.id);
              continue;
            }
            // 先清队列再写，理由与任务分支相同：UPSERT 的 DO UPDATE
            // 分支里，触发器内的 INSERT 撞主键会抛 1555。
            await dequeue('focus', change.id);
            await (_db.update(_db.focusSessions)
                  ..where((f) => f.id.equals(change.id)))
                .write(
              const FocusSessionsCompanion(deleted: Value(true)),
            );
            await putRev('focus', change.id, change.rev);
            await dequeue('focus', change.id);
            applied++;
            continue;
          }

          final row = SyncCodec.sessionFromJson(
            await _openPayload(change.payload),
          );
          await dequeue('focus', change.id);
          await _db
              .into(_db.focusSessions)
              .insertOnConflictUpdate(row.copyWith(id: change.id));
          await putRev('focus', change.id, change.rev);
          await dequeue('focus', change.id);
          applied++;
        }
      }
    });
    return applied;
  }

  /// 服务端回了冲突：按同一套规则合并云端那份。
  Future<void> applyConflict(RemoteChange conflict) =>
      applyRemote(<RemoteChange>[conflict]);

  /// 本地还有待推送改动的行，键是 `kind:rowId`。
  ///
  /// 用来区分「云端在更新本地已有行」和「本地已经删了、只是墓碑还没推上去」：
  /// 后者若照云端插回来，用户彻底删掉的任务会凭空复活。
  Future<Set<String>> pendingKeys() async {
    final rows = await _db.select(_db.syncQueue).get();
    return <String>{for (final row in rows) '${row.kind}:${row.rowId}'};
  }

  /// 服务端/网盘已接受：写回版本戳并出队。
  ///
  /// 写回 rev 之后，本地这一行不再算「脏」，队列里的那条也要一起删掉；
  /// 两件事必须在同一个事务里，顺序是「先写 rev 再出队」。
  Future<void> commitAccepted(
    List<LocalChange> rows,
    List<String> accepted,
  ) async {
    if (accepted.isEmpty) return;
    final acceptedSet = accepted.toSet();
    await _db.transaction(() async {
      for (final row in rows) {
        if (!acceptedSet.contains(row.id)) continue;
        await putRev(row.kind, row.id, row.rev);
        await dequeue(row.kind, row.id);
      }
    });
  }

  /// 把本地所有业务行标成脏，触发一次「全量重推」。
  ///
  /// 用在「刚开启加密」这个动作上：服务端上的旧行还是明文，必须让本地每
  /// 一行都带着新版本戳重推一遍，才能把明文彻底换掉。不这么做的话，只有
  /// 之后被改到的行才会变密文，服务端里永远留着一份明文底。
  Future<int> markAllDirty() async {
    final now = DateTime.now();
    final tasks = await _db.select(_db.tasks).get();
    final sessions = await _db.select(_db.focusSessions).get();
    var count = 0;
    await _db.transaction(() async {
      for (final task in tasks) {
        await _db.into(_db.syncQueue).insertOnConflictUpdate(
              SyncQueueCompanion.insert(
                kind: 'task',
                rowId: task.id,
                queuedAt: now,
              ),
            );
        count++;
      }
      for (final session in sessions) {
        await _db.into(_db.syncQueue).insertOnConflictUpdate(
              SyncQueueCompanion.insert(
                kind: 'focus',
                rowId: session.id,
                queuedAt: now,
              ),
            );
        count++;
      }
    });
    return count;
  }

  /// 推送前加密载荷。没开加密时原样返回，老用户的同步行为一个字节都不变。
  Future<Map<String, dynamic>> _sealPayload(
    Map<String, dynamic> payload,
  ) async {
    final c = cipher;
    if (c == null) return payload;
    return c.sealPayload(payload);
  }

  /// 应用云端载荷前解密。老明文行（没有 `v` 字段）原样放行 —— 迁移期
  /// 两端可能同时存在「服务端还没被重推的明文行」和「新加密行」。
  Future<Map<String, dynamic>> _openPayload(
    Map<String, dynamic> payload,
  ) async {
    if (!SyncCrypto.isSealedPayload(payload)) return payload;
    final c = cipher;
    if (c == null) {
      // 有密文但本机没钥匙：不能静默跳过（那等于丢数据），也不能瞎猜。
      throw const SyncLockedException();
    }
    return c.openPayload(payload);
  }

  Future<void> dequeue(String kind, String id) async {
    await (_db.delete(_db.syncQueue)
          ..where((q) => q.kind.equals(kind) & q.rowId.equals(id)))
        .go();
  }

  /// 读某一行的版本戳；从没同步过就是空串。
  Future<String> revOf(String kind, String id) async {
    final row = await (_db.select(_db.syncRevisions)
          ..where((r) => r.kind.equals(kind) & r.rowId.equals(id)))
        .getSingleOrNull();
    return row?.rev ?? '';
  }

  /// 写入某一行的版本戳。
  Future<void> putRev(String kind, String id, String rev) async {
    await _db.into(_db.syncRevisions).insertOnConflictUpdate(
          SyncRevisionsCompanion.insert(
            kind: kind,
            rowId: id,
            rev: rev,
            updatedAt: DateTime.now(),
          ),
        );
  }
}
