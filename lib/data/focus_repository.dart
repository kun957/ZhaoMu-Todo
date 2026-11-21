import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/day.dart';
import 'database.dart';

const Uuid _uuid = Uuid();

/// 某一天的专注汇总。
class FocusStats {
  const FocusStats({required this.sessions, required this.focused});

  /// 完成的番茄个数。
  final int sessions;

  /// 累计专注时长。
  final Duration focused;

  static const FocusStats empty =
      FocusStats(sessions: 0, focused: Duration.zero);
}

/// 专注记录的读写收口。
class FocusRepository {
  FocusRepository(this._db);

  final AppDatabase _db;

  /// 记录一轮完成的专注。
  ///
  /// [taskId] 是这一轮关联的任务（「轻触选择专注事件」选中的那件事），
  /// 可以为空 —— 没关联也不影响计一个番茄。
  Future<void> record({
    required DateTime startedAt,
    required Duration duration,
    String? taskId,
    bool completed = true,
  }) async {
    final now = DateTime.now();
    await _db.into(_db.focusSessions).insert(
          FocusSessionsCompanion.insert(
            id: _uuid.v4(),
            taskId: Value(taskId),
            startedAt: startedAt,
            endedAt: startedAt.add(duration),
            durationSeconds: duration.inSeconds,
            completed: Value(completed),
            updatedAt: now,
          ),
        );
  }

  /// 监听某一天的专注汇总（只统计完成的）。
  Stream<FocusStats> watchDay(DateTime day) {
    final start = startOfDay(day);
    final end = addDays(start, 1);
    final count = _db.focusSessions.id.count();
    final seconds = _db.focusSessions.durationSeconds.sum();

    final query = _db.selectOnly(_db.focusSessions)
      ..addColumns([count, seconds])
      ..where(
        _db.focusSessions.deleted.equals(false) &
            _db.focusSessions.completed.equals(true) &
            _db.focusSessions.startedAt.isBiggerOrEqualValue(start) &
            _db.focusSessions.startedAt.isSmallerThanValue(end),
      );

    return query.watchSingle().map(
          (row) => FocusStats(
            sessions: row.read(count) ?? 0,
            focused: Duration(seconds: row.read(seconds) ?? 0),
          ),
        );
  }

  /// 监听一段时间内完成的专注记录（按开始时间），统计页按天聚合。
  Stream<List<FocusSession>> watchRange(DateTime start, DateTime end) {
    final query = _db.select(_db.focusSessions)
      ..where(
        (f) =>
            f.deleted.equals(false) &
            f.completed.equals(true) &
            f.startedAt.isBiggerOrEqualValue(start) &
            f.startedAt.isSmallerThanValue(end),
      )
      ..orderBy([(f) => OrderingTerm(expression: f.startedAt)]);
    return query.watch();
  }
}
