// 「按紧急程度」排序下，同一优先级组内的手动顺序（priorityRank）：
// 组内怎么拖、新任务怎么插、别的组会不会被带乱，都在这里盯住。
//
// 关键约定：
// 1. 组里没人拖过 → rank 为空，组内继续按截止日期排；
// 2. 拖过一次 → 整组按 rank 排，rank 只在组内有意义；
// 3. 手动顺序和按天的手动顺序（sortOrder）是两套，互不覆盖。
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/task_sort.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/task_repository.dart';

void main() {
  late AppDatabase db;
  late TaskRepository repository;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = TaskRepository(db);
  });

  tearDown(() => db.close());

  final createdAt = DateTime(2026, 11, 20, 9);

  Future<void> addTask({
    required String id,
    required String title,
    int priority = 1,
    DateTime? due,
    double sortOrder = 1000,
    double? rank,
  }) async {
    await db.into(db.tasks).insert(
          Task(
            id: id,
            title: title,
            notes: '',
            dueAt: due,
            priority: priority,
            done: false,
            deleted: false,
            sortOrder: sortOrder,
            priorityRank: rank,
            createdAt: createdAt,
            updatedAt: createdAt,
            completedAt: null,
            recurrence: '',
          ),
        );
  }

  Future<Task> get(String id) =>
      (db.select(db.tasks)..where((t) => t.id.equals(id))).getSingle();

  Future<List<Task>> all() => db.select(db.tasks).get();

  test('组里没拖过时，新建任务不写 rank，继续按时间排', () async {
    await repository.create(
      title: 'A',
      dueAt: DateTime(2026, 11, 21),
      priority: 2,
    );
    await repository.create(
      title: 'B',
      dueAt: DateTime(2026, 11, 22),
      priority: 2,
    );

    final tasks = await all();
    expect(tasks.every((task) => task.priorityRank == null), isTrue);

    final sorted = sortedTasks(tasks, TaskSortMode.priority);
    expect([for (final task in sorted) task.title], ['A', 'B']);
  });

  test('拖动后组内按 rank 排，别的优先级和按天顺序都不动', () async {
    await addTask(
        id: 'a', title: 'A', priority: 2, due: DateTime(2026, 11, 21));
    await addTask(
        id: 'b', title: 'B', priority: 2, due: DateTime(2026, 11, 22));
    await addTask(
        id: 'c', title: 'C', priority: 1, due: DateTime(2026, 11, 21));

    // 把 B 拖到 A 前面
    await repository.reorderPriorityGroup(
      priority: 2,
      orderedIds: ['b', 'a'],
    );

    expect((await get('b')).priorityRank, 1000);
    expect((await get('a')).priorityRank, 2000);
    expect((await get('c')).priorityRank, isNull, reason: '别的优先级组不动');

    expect((await get('a')).sortOrder, 1000, reason: '按天的手动顺序不动');
    expect((await get('b')).sortOrder, 1000, reason: '按天的手动顺序不动');

    final sorted = sortedTasks(await all(), TaskSortMode.priority);
    expect([for (final task in sorted) task.id], ['b', 'a', 'c']);
  });

  test('组里没显示出来的任务保持原来的槽位', () async {
    // 同一天只有 A 和 C 显示（比如首页），B 在别的日期
    await addTask(
        id: 'a', title: 'A', priority: 2, due: DateTime(2026, 11, 21));
    await addTask(
        id: 'b', title: 'B', priority: 2, due: DateTime(2026, 11, 22));
    await addTask(
        id: 'c', title: 'C', priority: 2, due: DateTime(2026, 11, 23));

    // 只把 C 拖到 A 前面：A、C 占第 1、3 个槽位，B 留在中间不动
    await repository.reorderPriorityGroup(
      priority: 2,
      orderedIds: ['c', 'a'],
    );

    expect((await get('c')).priorityRank, 1000);
    expect((await get('b')).priorityRank, 2000);
    expect((await get('a')).priorityRank, 3000);

    final sorted = sortedTasks(await all(), TaskSortMode.priority);
    expect([for (final task in sorted) task.id], ['c', 'b', 'a']);
  });

  test('组里拖过之后再新建，按时间插进正确位置', () async {
    await addTask(
      id: 'a',
      title: 'A',
      priority: 2,
      due: DateTime(2026, 11, 21),
      rank: 1000,
    );
    await addTask(
      id: 'c',
      title: 'C',
      priority: 2,
      due: DateTime(2026, 11, 25),
      rank: 2000,
    );

    await repository.create(
      title: 'B',
      dueAt: DateTime(2026, 11, 23),
      priority: 2,
    );

    final created = (await all()).firstWhere((task) => task.title == 'B');
    expect(created.priorityRank, 1500);

    final sorted = sortedTasks(await all(), TaskSortMode.priority);
    expect([for (final task in sorted) task.title], ['A', 'B', 'C']);
  });

  test('改优先级时按时间插进新组，新组没拖过就留空', () async {
    await addTask(
      id: 'a',
      title: 'A',
      priority: 2,
      due: DateTime(2026, 11, 21),
      rank: 1000,
    );
    await addTask(
      id: 'c',
      title: 'C',
      priority: 2,
      due: DateTime(2026, 11, 25),
      rank: 2000,
    );
    await addTask(
        id: 'x', title: 'X', priority: 1, due: DateTime(2026, 11, 23));
    await addTask(
        id: 'y', title: 'Y', priority: 1, due: DateTime(2026, 11, 25));

    await repository.updateDetails(
      await get('x'),
      title: 'X',
      notes: '',
      dueAt: DateTime(2026, 11, 23),
      priority: 2,
      recurrence: '',
      tag: null,
    );
    expect((await get('x')).priorityRank, 1500);

    // Y 从「中」改到「高」，但「高」这组里其实已经拖过了——
    // 按时间（11/25 最晚）应该排到组尾
    await repository.updateDetails(
      await get('y'),
      title: 'Y',
      notes: '',
      dueAt: DateTime(2026, 11, 26),
      priority: 2,
      recurrence: '',
      tag: null,
    );
    expect((await get('y')).priorityRank, greaterThan(2000));
  });
}
