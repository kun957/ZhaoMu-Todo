import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/day.dart';
import '../core/recurrence_rule.dart';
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

  /// 监听所有未完成的任务，按日期升序、同一天按手动顺序。
  Stream<List<Task>> watchOpen() {
    final query = _db.select(_db.tasks)
      ..where((t) => t.deleted.equals(false) & t.done.equals(false))
      ..orderBy([
        (t) => OrderingTerm(expression: t.dueAt),
        (t) => OrderingTerm(expression: t.sortOrder),
      ]);
    return query.watch();
  }

  /// 监听一段时间内完成的任务（按 completedAt），统计页按天聚合。
  Stream<List<Task>> watchCompletedBetween(DateTime start, DateTime end) {
    final query = _db.select(_db.tasks)
      ..where(
        (t) =>
            t.deleted.equals(false) &
            t.completedAt.isNotNull() &
            t.completedAt.isBiggerOrEqualValue(start) &
            t.completedAt.isSmallerThanValue(end),
      )
      ..orderBy([(t) => OrderingTerm(expression: t.completedAt)]);
    return query.watch();
  }

  /// 新建任务。[dueAt] 为 null 时进入收件箱。
  Future<void> create({
    required String title,
    String notes = '',
    DateTime? dueAt,
    int priority = 1,
    String recurrence = '',
  }) async {
    final text = title.trim();
    if (text.isEmpty) return;

    final now = DateTime.now();
    final order = await _nextOrder(dueAt);
    await _db.into(_db.tasks).insert(
          Task(
            id: _uuid.v4(),
            title: text,
            notes: notes.trim(),
            dueAt: dueAt == null ? null : startOfDay(dueAt),
            priority: priority,
            done: false,
            deleted: false,
            sortOrder: order,
            createdAt: now,
            updatedAt: now,
            completedAt: null,
            recurrence: recurrence,
          ),
        );
  }

  /// 勾选 / 取消勾选。
  ///
  /// 勾上一个「重复任务」时，按规则算出下一次日期并生成新的一条，
  /// 这样列表里永远有下一次要做的事。
  Future<void> toggle(Task task) async {
    final now = DateTime.now();
    final completing = !task.done;

    await (_db.update(_db.tasks)..where((t) => t.id.equals(task.id))).write(
      TasksCompanion(
        done: Value(completing),
        completedAt: Value(completing ? now : null),
        updatedAt: Value(now),
      ),
    );

    if (!completing) return;

    final rule = RecurrenceRule.parse(task.recurrence);
    final next = rule.nextFrom(task.dueAt ?? now);
    if (next == null) return;

    // 防止「完成 → 取消 → 再完成」生成重复的下一次
    if (await _hasOpenInstance(task.title, next)) return;

    await create(
      title: task.title,
      notes: task.notes,
      dueAt: next,
      priority: task.priority,
      recurrence: task.recurrence,
    );
  }

  Future<bool> _hasOpenInstance(String title, DateTime day) async {
    final start = startOfDay(day);
    final end = addDays(start, 1);
    final query = _db.select(_db.tasks)
      ..where(
        (t) =>
            t.deleted.equals(false) &
            t.done.equals(false) &
            t.title.equals(title.trim()) &
            t.dueAt.isBiggerOrEqualValue(start) &
            t.dueAt.isSmallerThanValue(end),
      )
      ..limit(1);
    return (await query.getSingleOrNull()) != null;
  }

  /// 编辑标题、备注、日期、优先级与重复规则。
  Future<void> updateDetails(
    Task task, {
    required String title,
    required String notes,
    required DateTime? dueAt,
    required int priority,
    required String recurrence,
  }) async {
    final text = title.trim();
    if (text.isEmpty) return;
    await (_db.update(_db.tasks)..where((t) => t.id.equals(task.id))).write(
      TasksCompanion(
        title: Value(text),
        notes: Value(notes.trim()),
        dueAt: Value(dueAt == null ? null : startOfDay(dueAt)),
        priority: Value(priority),
        recurrence: Value(recurrence),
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
