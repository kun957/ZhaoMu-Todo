import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/bulk_move.dart';
import '../core/day.dart';
import '../core/recurrence_rule.dart';
import '../core/task_sort.dart';
import '../core/task_tag.dart';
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

  /// 监听所有标签，按首次使用（最早任务创建时间）排，新标签排后面。
  ///
  /// 回收站里的任务不算；标签完全从任务里归纳，不单独存一份。
  Stream<List<String>> watchTagOrder() =>
      _db.select(_db.tasks).watch().map(tagOrderFromTasks);

  /// 当前所有标签（一次性读取，标签选择器用）。
  Future<List<String>> allTags() async {
    final tasks = await _db.select(_db.tasks).get();
    return tagOrderFromTasks(tasks);
  }

  /// 标签改名：把带旧名字的任务全部改成新名字，返回最终写入的名字；
  /// 空名字或没有变化返回 null。
  ///
  /// 新名字和另一个已有标签重名（忽略大小写）时并到那个标签里。
  /// 任务只改 `tag` 和 `updatedAt`，其余字段不动。
  Future<String?> renameTag(String from, String to) async {
    final source = normalizeTag(from);
    final target = normalizeTag(to);
    if (source == null || target == null) return null;
    final existing = await allTags();
    var finalName = target;
    for (final tag in existing) {
      if (tag != source && sameTag(tag, target)) {
        finalName = tag;
        break;
      }
    }
    if (finalName == source) return null;
    final now = DateTime.now();
    await (_db.update(_db.tasks)..where((t) => t.tag.equals(source))).write(
      TasksCompanion(
        tag: Value(finalName),
        updatedAt: Value(now),
      ),
    );
    return finalName;
  }

  /// 删除标签：带这个标签的任务回到「未分类」，任务本身不删。
  ///
  /// 同时清掉旧的组内手动顺序（`tagRank`），否则回到未分类后还带着
  /// 旧标签组里的位置，会把未分类组的顺序搅乱。
  Future<void> deleteTag(String tag) async {
    final source = normalizeTag(tag);
    if (source == null) return;
    final now = DateTime.now();
    await (_db.update(_db.tasks)..where((t) => t.tag.equals(source))).write(
      TasksCompanion(
        tag: const Value<String?>(null),
        tagRank: const Value<double?>(null),
        updatedAt: Value(now),
      ),
    );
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

  /// 监听 [day] 之前（不含当天）还没完成的任务：昨天的、更早的逾期都算遗留。
  ///
  /// 首页每天第一眼的「要不要移到今天」读这一条流；按日期升序，
  /// 所以 `first` 就是拖得最久的那条。
  Stream<List<Task>> watchOverdueBefore(DateTime day) {
    final before = startOfDay(day);
    final query = _db.select(_db.tasks)
      ..where(
        (t) =>
            t.deleted.equals(false) &
            t.done.equals(false) &
            t.dueAt.isNotNull() &
            t.dueAt.isSmallerThanValue(before),
      )
      ..orderBy([
        (t) => OrderingTerm(expression: t.dueAt),
        (t) => OrderingTerm(expression: t.sortOrder),
      ]);
    return query.watch();
  }

  /// 监听单条任务。
  ///
  /// 笔记页和弹层里的「笔记」入口都读它：笔记保存后 drift 的 stream 会推一版
  /// 新的任务下来，弹层上「笔记 · N 张图」的计数就自己更新了，不用手动刷新。
  Stream<Task?> watchById(String id) {
    final query = _db.select(_db.tasks)..where((t) => t.id.equals(id));
    return query.watchSingleOrNull();
  }

  /// 把一批任务改到某一天，按传入顺序排到那天已有任务的末尾。
  ///
  /// 只改日期和顺序，标题、备注、优先级、重复规则都不动；已软删除的跳过，
  /// 所以返回值可能小于 [ids] 的长度。整批放在一个事务里，中途失败不会只挪一半。
  Future<int> moveToDay(Iterable<String> ids, DateTime day) async {
    final ordered = ids.toList();
    if (ordered.isEmpty) return 0;

    final target = startOfDay(day);
    final now = DateTime.now();
    var moved = 0;
    await _db.transaction(() async {
      var order = await _nextOrder(target);
      for (final id in ordered) {
        final rows = await (_db.update(_db.tasks)
              ..where((t) => t.id.equals(id) & t.deleted.equals(false)))
            .write(
          TasksCompanion(
            dueAt: Value(target),
            sortOrder: Value(order),
            updatedAt: Value(now),
          ),
        );
        if (rows > 0) {
          moved += rows;
          order += _orderStep;
        }
      }
    });
    return moved;
  }

  /// 监听指定若干天里的任务，按日期、手动顺序排。
  ///
  /// 批量移动面板靠它统计「选中的日期里各有多少条（未完成 / 已完成）」。
  /// 连续日期会先压成区间再查询，选一整月也只有一组条件。
  Stream<List<Task>> watchOnDays(Iterable<DateTime> days) {
    final spans = daySpans(days);
    if (spans.isEmpty) return Stream<List<Task>>.value(const <Task>[]);
    return _onSpansQuery(spans).watch();
  }

  /// 读出指定若干天里的任务（一次性），批量移动执行前核对用。
  Future<List<Task>> tasksOnDays(Iterable<DateTime> days) async {
    final spans = daySpans(days);
    if (spans.isEmpty) return const <Task>[];
    return _onSpansQuery(spans).get();
  }

  SimpleSelectStatement<$TasksTable, Task> _onSpansQuery(List<DaySpan> spans) {
    final query = _db.select(_db.tasks)
      ..orderBy([
        (t) => OrderingTerm(expression: t.dueAt),
        (t) => OrderingTerm(expression: t.sortOrder),
      ]);
    query.where((t) {
      final first = spans.first;
      var inSpans = t.dueAt.isBiggerOrEqualValue(first.start) &
          t.dueAt.isSmallerThanValue(first.end);
      for (final span in spans.skip(1)) {
        inSpans = inSpans |
            (t.dueAt.isBiggerOrEqualValue(span.start) &
                t.dueAt.isSmallerThanValue(span.end));
      }
      return t.deleted.equals(false) & inSpans;
    });
    return query;
  }

  /// 把选中日期里的任务批量移到 [to]，可按完成状态筛选。
  ///
  /// 目标日期本身不在移动范围内：如果用户把目标日期也选进「来源」，
  /// 那天的任务原地不动，不会被重新排到末尾。
  /// 返回值是实际移动的条数（已删除、状态不符、本来就在目标日期的都不算）。
  Future<int> moveDaysToDay({
    required Iterable<DateTime> fromDays,
    required DateTime to,
    bool includeOpen = true,
    bool includeDone = false,
  }) async {
    if (!includeOpen && !includeDone) return 0;

    final target = startOfDay(to);
    final source = fromDays.where((day) => !isSameDay(day, target));
    final tasks = await tasksOnDays(source);

    final ids = <String>[
      for (final task in tasks)
        if (task.done ? includeDone : includeOpen) task.id,
    ];
    if (ids.isEmpty) return 0;
    return moveToDay(ids, target);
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

  /// 监听某段日期内截止的任务（左闭右开），按 dueAt 升序。
  ///
  /// 首页的工作量曲线和热力图都靠这一条流：一次取回整段窗口，
  /// 在内存里按天聚合，省得一天一个查询。
  Stream<List<Task>> watchDueBetween(DateTime start, DateTime end) {
    final from = startOfDay(start);
    final to = startOfDay(end);
    final query = _db.select(_db.tasks)
      ..where(
        (t) =>
            t.deleted.equals(false) &
            t.dueAt.isNotNull() &
            t.dueAt.isBiggerOrEqualValue(from) &
            t.dueAt.isSmallerThanValue(to),
      )
      ..orderBy([(t) => OrderingTerm(expression: t.dueAt)]);
    return query.watch();
  }

  /// 新建任务。[dueAt] 为 null 时进入收件箱。
  ///
  /// 返回刚写进去的这条任务：新建面板是「边输入边保存」的，第一笔写库之后
  /// 后续改动都要拿它的 id 去 update，不能只有 void。
  Future<Task?> create({
    required String title,
    String notes = '',
    DateTime? dueAt,
    DateTime? remindAt,
    int? remindMode,
    int priority = 1,
    String recurrence = '',
    int? color,
    String? tag,
  }) async {
    final text = title.trim();
    if (text.isEmpty) return null;

    final now = DateTime.now();
    final order = await _nextOrder(dueAt);
    final day = dueAt == null ? null : startOfDay(dueAt);
    // 同优先级组里已经拖过顺序的话，新任务按时间插进那个序列；
    // 没拖过就留空，组内继续按时间排。
    final rank = await _priorityRankFor(priority, day, now);
    final normalizedTag = normalizeTag(tag);
    final tagRank = await _tagRankFor(normalizedTag);
    final task = Task(
      id: _uuid.v4(),
      title: text,
      notes: notes.trim(),
      dueAt: day,
      remindAt: remindAt,
      remindMode: remindMode,
      priority: priority,
      color: color,
      tag: normalizedTag,
      tagRank: tagRank,
      done: false,
      deleted: false,
      sortOrder: order,
      priorityRank: rank,
      createdAt: now,
      updatedAt: now,
      completedAt: null,
      recurrence: recurrence,
    );
    await _db.into(_db.tasks).insert(task);
    return task;
  }

  /// 丢弃一条「建出来但没被确认」的任务：连附件记录一起物理删除。
  ///
  /// 和 [softDelete] 的区别在于不留墓碑：新建面板里按「取消」意味着这件事
  /// 根本没发生过，不该在回收站里留一条让用户莫名其妙。
  /// 同步不受影响：`tasks` 上的 AFTER DELETE 触发器会留下墓碑，对端照样删。
  Future<void> discard(String id) async {
    await _db.transaction(() async {
      await (_db.delete(_db.attachments)..where((a) => a.taskId.equals(id)))
          .go();
      await (_db.delete(_db.tasks)..where((t) => t.id.equals(id))).go();
    });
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
      // 重复任务的提醒挪到下一次那天的同一时分，而不是沿用旧日期的
      // 旧时刻（那样会变成一个早已过期的通知）。提醒方式也一起沿用。
      remindAt: _reminderForNextOccurrence(task.remindAt, next),
      remindMode: task.remindMode,
      priority: task.priority,
      // 重复任务的下一次沿用标记色：不然「每周复盘」第一周是蓝的、
      // 之后全变回默认色，日历上的色块就断了。
      color: task.color,
      recurrence: task.recurrence,
      tag: task.tag,
    );
  }

  /// 把提醒时刻平移到重复任务的下一次日期，保留原来的时分。
  ///
  /// 没设提醒就返回 null。下一次日期来自 [next]（已经是当天 00:00），
  /// 只取它的年月日，时刻用原提醒的时分。
  static DateTime? _reminderForNextOccurrence(DateTime? remindAt, DateTime next) {
    if (remindAt == null) return null;
    return DateTime(
      next.year,
      next.month,
      next.day,
      remindAt.hour,
      remindAt.minute,
    );
  }

  /// 桌面小组件上勾选了「重复任务」之后，补生成下一次。
  ///
  /// 勾选动作是原生直接写库的（App 没启动也能勾），走不到 [toggle] 里那段
  /// 「按规则算出下一次并新建一条」的逻辑。所以 App 回到前台时，把原生记下的
  /// 回执 id 交给这里补齐，让每天/每周这类任务不会因为「在桌面上勾的」就断掉。
  ///
  /// 只处理确实已经完成、且设了重复规则的任务；下一天已经有同标题的未完成
  /// 实例时跳过，和 [toggle] 里的幂等判断保持一致。
  Future<void> spawnNextAfterCompletion(String id) async {
    final task = await (_db.select(_db.tasks)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (task == null || !task.done) return;

    final rule = RecurrenceRule.parse(task.recurrence);
    final next = rule.nextFrom(task.dueAt ?? DateTime.now());
    if (next == null) return;
    if (await _hasOpenInstance(task.title, next)) return;

    await create(
      title: task.title,
      notes: task.notes,
      dueAt: next,
      remindAt: _reminderForNextOccurrence(task.remindAt, next),
      remindMode: task.remindMode,
      priority: task.priority,
      // 重复任务的下一次沿用标记色：不然「每周复盘」第一周是蓝的、
      // 之后全变回默认色，日历上的色块就断了。
      color: task.color,
      recurrence: task.recurrence,
      tag: task.tag,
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
  ///
  /// 优先级改了就是换到另一个「紧急程度组」：新组里如果已经拖过顺序，
  /// 这条任务按时间重新插个位置；新组没拖过就留空，继续按时间排。
  /// 只改日期不动组内位置——用户手动排过的顺序优先。
  ///
  /// **不碰 `color` 列**：那一列是老版本遗留的自选标记色，现在颜色只按
  /// 优先级显示（见 `core/theme.dart` 的 `priorityColor`），没有任何入口
  /// 再写它；老用户已经存下的值留着，同步、备份不用迁就。
  ///
  /// 返回写完之后的任务快照：自动保存的面板要拿它当「上一次写进去的值」，
  /// 下次判断优先级、日期变没变时看最新的，而不是打开面板那一刻的旧数据。
  /// 标题为空时什么也不写，返回 null。
  Future<Task?> updateDetails(
    Task task, {
    required String title,
    required String notes,
    required DateTime? dueAt,
    DateTime? remindAt,
    int? remindMode,
    required int priority,
    required String recurrence,
    required String? tag,
  }) async {
    final text = title.trim();
    if (text.isEmpty) return null;
    final day = dueAt == null ? null : startOfDay(dueAt);
    final rank = priority == task.priority
        ? task.priorityRank
        : await _priorityRankFor(priority, day, task.createdAt);
    final normalizedTag = normalizeTag(tag);
    final oldTag = normalizeTag(task.tag);
    final tagRank = normalizedTag == oldTag
        ? task.tagRank
        : await _tagRankFor(normalizedTag);
    final now = DateTime.now();
    await (_db.update(_db.tasks)..where((t) => t.id.equals(task.id))).write(
      TasksCompanion(
        title: Value(text),
        notes: Value(notes.trim()),
        dueAt: Value(day),
        remindAt: Value(remindAt),
        remindMode: Value(remindMode),
        priority: Value(priority),
        priorityRank: Value(rank),
        recurrence: Value(recurrence),
        tag: Value(normalizedTag),
        tagRank: Value(tagRank),
        updatedAt: Value(now),
      ),
    );
    return task.copyWith(
      title: text,
      notes: notes.trim(),
      dueAt: Value(day),
      remindAt: Value(remindAt),
      remindMode: Value(remindMode),
      priority: priority,
      priorityRank: Value(rank),
      recurrence: recurrence,
      tag: Value(normalizedTag),
      tagRank: Value(tagRank),
      updatedAt: now,
    );
  }

  /// 保存 Markdown 笔记。
  ///
  /// 只动 `noteMarkdown` 和 updatedAt。标题、备注、日期是弹层的地盘，
  /// 笔记页不能顺手把它们写一遍——那会把用户在弹层里改了一半、还没点
  /// 保存的内容冲掉。
  ///
  /// 空内容写回 null，等于「这条没有笔记」；弹层据此决定显示「写笔记」
  /// 还是「笔记 · N 张图 · M 个待勾」。
  Future<void> saveNoteMarkdown(String taskId, String markdown) async {
    final text = markdown.trim();
    await (_db.update(_db.tasks)..where((t) => t.id.equals(taskId))).write(
      TasksCompanion(
        noteMarkdown: Value(text.isEmpty ? null : text),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// 这条任务名下的附件，按插入顺序。
  Future<List<Attachment>> attachmentsOf(String taskId) {
    final query = _db.select(_db.attachments)
      ..where((a) => a.taskId.equals(taskId))
      ..orderBy([(a) => OrderingTerm(expression: a.createdAt)]);
    return query.get();
  }

  /// 记录一张刚插入的附件。
  Future<void> addAttachment({
    required String id,
    required String taskId,
    required String fileName,
    required int byteSize,
    int? width,
    int? height,
  }) async {
    await _db.into(_db.attachments).insert(
          AttachmentsCompanion.insert(
            id: id,
            taskId: taskId,
            fileName: fileName,
            byteSize: byteSize,
            width: Value(width),
            height: Value(height),
            createdAt: DateTime.now(),
          ),
        );
  }

  /// 删掉若干附件记录。文件本体由调用方一起删。
  Future<void> removeAttachments(Iterable<String> ids) async {
    if (ids.isEmpty) return;
    await (_db.delete(_db.attachments)..where((a) => a.id.isIn(ids))).go();
  }

  /// 全部附件的总字节数（设置页展示占用用）。
  Future<int> totalAttachmentBytes() async {
    final rows = await _db.select(_db.attachments).get();
    return rows.fold<int>(0, (sum, a) => sum + a.byteSize);
  }

  /// 软删除：打墓碑并记下删除时间，任务随即进入回收站。
  ///
  /// 这里不做物理删除，也不动附件记录：从回收站恢复后，笔记里的图片还要能读。
  Future<void> softDelete(String id) async {
    final now = DateTime.now();
    await (_db.update(_db.tasks)
          ..where((t) => t.id.equals(id) & t.deleted.equals(false)))
        .write(
      TasksCompanion(
        deleted: Value(true),
        deletedAt: Value(now),
        updatedAt: Value(now),
      ),
    );
  }

  /// 回收站：已软删除的任务，最近删的排在最前。
  ///
  /// 旧数据可能没有 `deletedAt`（迁移前的墓碑），排序时退回 `updatedAt`；
  /// 界面上显示删除时间也按同样的规则回退。
  Stream<List<Task>> watchTrash() {
    final query = _db.select(_db.tasks)
      ..where((t) => t.deleted.equals(true))
      ..orderBy([
        (t) => OrderingTerm(
              expression: t.deletedAt,
              mode: OrderingMode.desc,
            ),
        (t) => OrderingTerm(
              expression: t.updatedAt,
              mode: OrderingMode.desc,
            ),
      ]);
    return query.watch();
  }

  /// 回收站里当前有多少条（设置页入口的副标题用）。
  Future<int> trashCount() async {
    final count = _db.tasks.id.count();
    final query = _db.selectOnly(_db.tasks)
      ..addColumns([count])
      ..where(_db.tasks.deleted.equals(true));
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  /// 从回收站恢复一条任务。
  ///
  /// 只清墓碑和删除时间，标题、备注、笔记、日期、排序、完成状态都是删除前的样子。
  /// 返回值表示是否真的恢复了（任务不存在或本来就没删时为 false）。
  Future<bool> restore(String id) async {
    final rows = await (_db.update(_db.tasks)
          ..where((t) => t.id.equals(id) & t.deleted.equals(true)))
        .write(
      TasksCompanion(
        deleted: const Value(false),
        deletedAt: const Value(null),
        updatedAt: Value(DateTime.now()),
      ),
    );
    return rows > 0;
  }

  /// 从回收站彻底删掉一条任务：连同它的附件记录。
  ///
  /// 只对已删除的任务生效，避免界面误调用把正常任务物理删掉。
  /// 附件文件由调用方删除（仓储不碰文件系统）。
  Future<bool> purge(String id) {
    return _db.transaction(() async {
      final task = await (_db.select(_db.tasks)
            ..where((t) => t.id.equals(id) & t.deleted.equals(true)))
          .getSingleOrNull();
      if (task == null) return false;
      await (_db.delete(_db.attachments)..where((a) => a.taskId.equals(id)))
          .go();
      await (_db.delete(_db.tasks)..where((t) => t.id.equals(id))).go();
      return true;
    });
  }

  /// 已删除任务名下的全部附件记录（清空回收站时连图片文件一起删）。
  Future<List<Attachment>> trashAttachments() async {
    final ids = [
      for (final task
          in await (_db.select(_db.tasks)
                ..where((t) => t.deleted.equals(true)))
              .get())
        task.id,
    ];
    if (ids.isEmpty) return const <Attachment>[];
    return (_db.select(_db.attachments)..where((a) => a.taskId.isIn(ids)))
        .get();
  }

  /// 清空回收站，返回物理删除的任务条数。
  ///
  /// 附件记录跟着任务一起清；图片文件和 [trashAttachments] 配合，由界面层删。
  Future<int> purgeTrash() {
    return _db.transaction(() async {
      final tasks = await (_db.select(_db.tasks)
            ..where((t) => t.deleted.equals(true)))
          .get();
      if (tasks.isEmpty) return 0;
      final ids = [for (final task in tasks) task.id];
      await (_db.delete(_db.attachments)..where((a) => a.taskId.isIn(ids)))
          .go();
      await (_db.delete(_db.tasks)..where((t) => t.deleted.equals(true))).go();
      return tasks.length;
    });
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

  /// 「按紧急程度」排序下，在某个优先级组里拖动之后重写组内顺序。
  ///
  /// 只动这一个组：别的优先级组、按天的手动顺序（sortOrder）都不碰，
  /// 所以首页、收件箱、全部待办看到的组内顺序始终是同一份。
  ///
  /// 组里可能有当前列表看不到的任务（比如别的日期的同优先级任务），
  /// 它们原来的位置（槽位）保持不变，只有 [orderedIds] 这几条按新顺序
  /// 填回原来的槽位——这样在首页拖出来的结果和收件箱里拖出来的结果
  /// 不会互相覆盖。
  Future<void> reorderPriorityGroup({
    required int priority,
    required List<String> orderedIds,
  }) async {
    if (orderedIds.isEmpty) return;

    final group = await (_db.select(_db.tasks)
          ..where(
            (t) => t.deleted.equals(false) & t.priority.equals(priority),
          ))
        .get();
    final moving = orderedIds.toSet();
    final current = sortedTasks(group, TaskSortMode.priority);
    final reordered = <String>[];
    var cursor = 0;
    for (final task in current) {
      if (moving.contains(task.id)) {
        reordered.add(orderedIds[cursor++]);
      } else {
        reordered.add(task.id);
      }
    }

    final now = DateTime.now();
    await _db.batch((batch) {
      for (var i = 0; i < reordered.length; i++) {
        batch.update(
          _db.tasks,
          TasksCompanion(
            priorityRank: Value((i + 1) * _orderStep),
            updatedAt: Value(now),
          ),
          where: (t) => t.id.equals(reordered[i]),
        );
      }
    });
  }

  /// 「按标签分组 + 组内自定义」时，在某个标签组里拖动之后重写组内顺序。
  ///
  /// 和 [reorderPriorityGroup] 同一套思路：只动这个标签组（含别的日期、
  /// 已完成的任务，它们的槽位保持不变），按新顺序填回原来的槽位并写成
  /// `tagRank`。别的标签组、按天和按优先级的手动顺序都不碰。
  Future<void> reorderTagGroup({
    required String? tag,
    required List<String> orderedIds,
  }) async {
    if (orderedIds.isEmpty) return;
    final target = normalizeTag(tag);
    final all = await (_db.select(_db.tasks)
          ..where((t) => t.deleted.equals(false)))
        .get();
    final group = <Task>[
      for (final task in all)
        if (normalizeTag(task.tag) == target) task,
    ];
    if (group.isEmpty) return;

    final moving = orderedIds.toSet();
    final current = sortedTasksInTagGroup(group, TaskSortMode.custom);
    final reordered = <String>[];
    var cursor = 0;
    for (final task in current) {
      if (moving.contains(task.id) && cursor < orderedIds.length) {
        reordered.add(orderedIds[cursor++]);
      } else {
        reordered.add(task.id);
      }
    }

    final now = DateTime.now();
    await _db.batch((batch) {
      for (var i = 0; i < reordered.length; i++) {
        batch.update(
          _db.tasks,
          TasksCompanion(
            tagRank: Value((i + 1) * _orderStep),
            updatedAt: Value(now),
          ),
          where: (t) => t.id.equals(reordered[i]),
        );
      }
    });
  }

  /// 新任务在某个标签组里的手动位置（只在组里拖过之后才有值）。
  ///
  /// 组里没人拖过（`tagRank` 全是 null）时返回 null，组内继续按时间排；
  /// 拖过之后新任务排到组尾。
  Future<double?> _tagRankFor(String? tag) async {
    if (tag == null) return null;
    final query = _db.select(_db.tasks)
      ..where(
        (t) =>
            t.deleted.equals(false) &
            t.tag.equals(tag) &
            t.tagRank.isNotNull(),
      )
      ..orderBy([
        (t) => OrderingTerm(expression: t.tagRank, mode: OrderingMode.desc),
      ])
      ..limit(1);
    final last = await query.getSingleOrNull();
    if (last == null) return null;
    return last.tagRank! + _orderStep;
  }

  /// 新任务在同优先级组里的手动位置。
  ///
  /// 组里没人拖过（`priorityRank` 全是 null）时返回 null，组内继续按时间排。
  /// 一旦组里有了手动顺序，就按时间找到插入点取前后 rank 的中值，
  /// 这样「默认按时间」和「拖过之后按手动」能共存。
  Future<double?> _priorityRankFor(
    int priority,
    DateTime? dueAt,
    DateTime createdAt,
  ) async {
    final ranked = await (_db.select(_db.tasks)
          ..where(
            (t) =>
                t.deleted.equals(false) &
                t.priority.equals(priority) &
                t.priorityRank.isNotNull(),
          )
          ..orderBy([(t) => OrderingTerm(expression: t.priorityRank)]))
        .get();
    if (ranked.isEmpty) return null;

    double? previous;
    for (final task in ranked) {
      if (_isLater(task, dueAt, createdAt)) {
        final next = task.priorityRank!;
        return previous == null ? next - _orderStep : (previous + next) / 2;
      }
      previous = task.priorityRank;
    }
    return previous! + _orderStep;
  }

  /// 已经排好序的 [task] 是不是应该排在这条「[dueAt] + [createdAt]」之后。
  ///
  /// 和组内默认排序保持一致：截止日期升序、没有日期的最后、同一天看创建时间。
  static bool _isLater(Task task, DateTime? dueAt, DateTime createdAt) {
    final existing = task.dueAt;
    if (existing == null) {
      return dueAt != null || task.createdAt.isAfter(createdAt);
    }
    if (dueAt == null) return false;
    if (!existing.isAtSameMomentAs(dueAt)) return existing.isAfter(dueAt);
    return task.createdAt.isAfter(createdAt);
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
