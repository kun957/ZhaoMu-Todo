import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/day.dart';
import 'database.dart';

const Uuid _uuid = Uuid();

/// 排序步长：新增任务时排在最后，步长给「中值插入」留出空间。
const double _orderStep = 1000;

/// 任务仓储：所有写操作都在这里收口，界面层不直接碰数据库。
class TaskRepository {
  TaskRepository(this._db);

  final AppDatabase _db;

  /// 监听某一天（自然日）的任务：未完成在前，再按手动顺序，已完成沉底。
  Stream<List<Task>> watchDay(DateTime day) {
    final start = startOfDay(day);
    final end = addDays(start, 1);
    final query = _db.select(_db.tasks)
      ..where(
        (t) =>
            t.deleted.equals(false) &
            t.dueAt.isBiggerOrEqualValue(start) &
            t.dueAt.isSmallerThanValue(end),
      )
      ..orderBy([
        (t) => OrderingTerm(expression: t.done),
        (t) => OrderingTerm(expression: t.sortOrder),
      ]);
    return query.watch();
  }

  /// 监听全部任务，按「未完成 → 日期 → 手动顺序」排列。
  Stream<List<Task>> watchAll() {
    final query = _db.select(_db.tasks)
      ..where((t) => t.deleted.equals(false))
      ..orderBy([
        (t) => OrderingTerm(expression: t.done),
        (t) => OrderingTerm(expression: t.dueAt),
        (t) => OrderingTerm(expression: t.sortOrder),
      ]);
    return query.watch();
  }

  /// 监听某个月的任务（日历页用），按日期与手动顺序排。
  Stream<List<Task>> watchMonth(DateTime month) {
    final start = startOfMonth(month);
    final end = addMonths(start, 1);
    final query = _db.select(_db.tasks)
      ..where(
        (t) =>
            t.deleted.equals(false) &
            t.dueAt.isBiggerOrEqualValue(start) &
            t.dueAt.isSmallerThanValue(end),
      )
      ..orderBy([
        (t) => OrderingTerm(expression: t.done),
        (t) => OrderingTerm(expression: t.dueAt),
        (t) => OrderingTerm(expression: t.sortOrder),
      ]);
    return query.watch();
  }

  /// 监听收件箱：还没有安排日期的任务。
  Stream<List<Task>> watchInbox() {
    final query = _db.select(_db.tasks)
      ..where((t) => t.deleted.equals(false) & t.dueAt.isNull())
      ..orderBy([
        (t) => OrderingTerm(expression: t.done),
        (t) => OrderingTerm(expression: t.sortOrder),
      ]);
    return query.watch();
  }

  /// 新建任务。[dueAt] 为 null 时进入收件箱。
  Future<void> create({
    required String title,
    DateTime? dueAt,
    int priority = 1,
  }) async {
    final text = title.trim();
    if (text.isEmpty) return;

    final now = DateTime.now();
    final order = await _nextOrder(dueAt);
    await _db.into(_db.tasks).insert(
          Task(
            id: _uuid.v4(),
            title: text,
            notes: '',
            dueAt: dueAt == null ? null : startOfDay(dueAt),
            priority: priority,
            done: false,
            deleted: false,
            sortOrder: order,
            createdAt: now,
            updatedAt: now,
            completedAt: null,
          ),
        );
  }

  /// 勾选 / 取消勾选。
  Future<void> toggle(Task task) async {
    final now = DateTime.now();
    await (_db.update(_db.tasks)..where((t) => t.id.equals(task.id))).write(
      TasksCompanion(
        done: Value(!task.done),
        completedAt: Value(task.done ? null : now),
        updatedAt: Value(now),
      ),
    );
  }

  /// 编辑标题、备注、日期与优先级。
  Future<void> updateDetails(
    Task task, {
    required String title,
    required String notes,
    required DateTime? dueAt,
    required int priority,
  }) async {
    final text = title.trim();
    if (text.isEmpty) return;
    await (_db.update(_db.tasks)..where((t) => t.id.equals(task.id))).write(
      TasksCompanion(
        title: Value(text),
        notes: Value(notes.trim()),
        dueAt: Value(dueAt == null ? null : startOfDay(dueAt)),
        priority: Value(priority),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// 软删除：只打墓碑，等同步完成后再做物理清理。
  Future<void> softDelete(String id) async {
    await (_db.update(_db.tasks)..where((t) => t.id.equals(id))).write(
      TasksCompanion(
        deleted: Value(true),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// 按界面拖拽后的顺序重写 sortOrder。
  Future<void> reorder(List<String> orderedIds) async {
    if (orderedIds.isEmpty) return;
    final now = DateTime.now();
    await _db.batch((batch) {
      for (var i = 0; i < orderedIds.length; i++) {
        batch.update(
          _db.tasks,
          TasksCompanion(
            sortOrder: Value((i + 1) * _orderStep),
            updatedAt: Value(now),
          ),
          where: (t) => t.id.equals(orderedIds[i]),
        );
      }
    });
  }

  /// 取同一个「日期分组」里最大的 sortOrder，再往后排。
  Future<double> _nextOrder(DateTime? dueAt) async {
    final start = dueAt == null ? null : startOfDay(dueAt);
    final end = start == null ? null : addDays(start, 1);
    final query = _db.select(_db.tasks)
      ..where((t) {
        final live = t.deleted.equals(false);
        if (start == null) return live & t.dueAt.isNull();
        return live &
            t.dueAt.isBiggerOrEqualValue(start) &
            t.dueAt.isSmallerThanValue(end!);
      })
      ..orderBy([
        (t) => OrderingTerm(expression: t.sortOrder, mode: OrderingMode.desc),
      ])
      ..limit(1);
    final last = await query.getSingleOrNull();
    return (last?.sortOrder ?? 0) + _orderStep;
  }
}
