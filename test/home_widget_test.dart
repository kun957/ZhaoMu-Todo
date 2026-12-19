// 桌面小组件里「Dart 负责的那一半」：数据一变刷新桌面、回前台补生成重复
// 任务的「下一次」、从桌面点进来时跳到对应日期。
//
// 原生那半（TodoWidgetProvider.kt）没法在单元测试里跑，所以这里用
// _FakeBridge 替掉 MethodChannel，只验证 Dart 侧的判断逻辑。
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/task_sort.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/home_widget.dart';
import 'package:todo/data/space.dart';
import 'package:todo/data/task_repository.dart';

/// 记录调用、按需返回回执的假桥。
class _FakeBridge extends HomeWidgetBridge {
  _FakeBridge();

  int refreshCount = 0;
  String? lastDatabase;
  List<String> completedTaskIds = const <String>[];
  bool edited = false;
  String? receiptDatabase;
  String? launchTaskId;
  String? lastSortMode;
  String? lastGroupMode;
  List<String>? lastTagOrder;

  /// 模拟「在桌面上点了排序按钮」：取一次就清空，和原生一致。
  String? pendingSortMode;

  @override
  Future<void> setDatabase(String name) async {
    lastDatabase = name;
  }

  @override
  Future<void> refresh() async {
    refreshCount++;
  }

  @override
  Future<void> setSortMode(String mode) async {
    lastSortMode = mode;
  }

  @override
  Future<void> setGroupMode(String mode) async {
    lastGroupMode = mode;
  }

  @override
  Future<void> setTagOrder(List<String> order) async {
    lastTagOrder = List<String>.from(order);
  }

  @override
  Future<TaskSortMode?> takeSortMode() async {
    final raw = pendingSortMode;
    pendingSortMode = null;
    if (raw == null) return null;
    for (final mode in TaskSortMode.values) {
      if (mode.name == raw) return mode;
    }
    return null;
  }

  @override
  Future<({bool changed, List<String> completed})> takeChanges(
    String database,
  ) async {
    receiptDatabase = database;
    final ids = completedTaskIds;
    final changed = edited || ids.isNotEmpty;
    edited = false;
    completedTaskIds = const <String>[];
    return (changed: changed, completed: ids);
  }

  @override
  Future<String?> takeLaunchTaskId() async {
    final id = launchTaskId;
    launchTaskId = null;
    return id;
  }

  /// 模拟「在桌面上点了齿轮」：取一次就清空，和原生一致。
  bool launchSettings = false;

  @override
  Future<bool> takeLaunchSettings() async {
    final wanted = launchSettings;
    launchSettings = false;
    return wanted;
  }
}

void main() {
  late AppDatabase db;
  late TaskRepository repository;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = TaskRepository(db);
  });

  tearDown(() => db.close());

  /// 模拟原生在桌面上勾选：只改 done / completedAt / updatedAt 三列。
  Future<void> completeLikeNative(String id) async {
    await (db.update(db.tasks)..where((t) => t.id.equals(id))).write(
      TasksCompanion(
        done: const Value(true),
        completedAt: Value(DateTime.now()),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<List<Task>> openTasks() async =>
      (await db.select(db.tasks).get()).where((task) => !task.done).toList();

  group('在桌面上勾完重复任务之后', () {
    test('补生成下一次，日期按规则往后推一天', () async {
      final task = await repository.create(
        title: '喝水',
        dueAt: DateTime(2026, 12, 5),
        recurrence: 'daily',
      );
      await completeLikeNative(task!.id);

      await repository.spawnNextAfterCompletion(task.id);

      final open = await openTasks();
      expect(open, hasLength(1), reason: '应该只补出一条「下一次」');
      expect(open.single.title, '喝水');
      expect(open.single.recurrence, 'daily');
      expect(open.single.dueAt, DateTime(2026, 12, 6));
    });

    test('已经有过同一天的实例时不会重复补', () async {
      final task = await repository.create(
        title: '喝水',
        dueAt: DateTime(2026, 12, 5),
        recurrence: 'daily',
      );
      await completeLikeNative(task!.id);

      await repository.spawnNextAfterCompletion(task.id);
      await repository.spawnNextAfterCompletion(task.id);

      expect(await openTasks(), hasLength(1));
    });

    test('不重复的任务不会凭空多出一条', () async {
      final task = await repository.create(
        title: '交房租',
        dueAt: DateTime(2026, 12, 5),
      );
      await completeLikeNative(task!.id);

      await repository.spawnNextAfterCompletion(task.id);

      expect(await openTasks(), isEmpty);
    });

    test('还是未完成时不处理（回执脏了也不会多写一行）', () async {
      final task = await repository.create(
        title: '喝水',
        dueAt: DateTime(2026, 12, 5),
        recurrence: 'daily',
      );

      await repository.spawnNextAfterCompletion(task!.id);

      expect(await openTasks(), hasLength(1));
      expect((await openTasks()).single.dueAt, DateTime(2026, 12, 5));
    });
  });

  group('桌面小组件的协调者', () {
    late _FakeBridge bridge;
    late HomeWidgetController controller;
    late List<DateTime> openedDays;
    late List<TaskSortMode> appliedSortModes;

    setUp(() {
      bridge = _FakeBridge();
      openedDays = <DateTime>[];
      appliedSortModes = <TaskSortMode>[];
      controller = HomeWidgetController(
        db: db,
        space: Space.local,
        repository: repository,
        bridge: bridge,
        debounce: const Duration(milliseconds: 10),
        enabled: true,
        sortMode: TaskSortMode.custom,
        applySortMode: appliedSortModes.add,
        openDay: openedDays.add,
      );
    });

    tearDown(() => controller.dispose());

    test('启动时把当前库名和排序方式告诉原生，并先画一次', () async {
      controller.start();
      await Future<void>.delayed(Duration.zero);

      expect(bridge.lastDatabase, Space.local.dbName);
      expect(bridge.refreshCount, 1);
      expect(bridge.lastSortMode, 'custom', reason: '默认和 App 列表一样是自定义');
      expect(bridge.lastGroupMode, 'none');
      expect(bridge.lastTagOrder, isEmpty);
    });

    test('App 里改了排序方式：推给原生并让桌面重排一次', () async {
      controller.start();
      await Future<void>.delayed(Duration.zero);
      final before = bridge.refreshCount;

      await controller.updateSortMode(TaskSortMode.priority);

      expect(bridge.lastSortMode, 'priority');
      expect(bridge.refreshCount, before + 1, reason: '顺序变了就得重画');
    });

    test('App 里改分组方式和标签顺序：推给原生并让桌面重排一次', () async {
      controller.start();
      await Future<void>.delayed(Duration.zero);
      final before = bridge.refreshCount;

      await controller.updateGrouping(TaskGrouping.tag);
      expect(bridge.lastGroupMode, 'tag');
      expect(bridge.refreshCount, before + 1);

      await controller.updateTagOrder(['日常', '工作']);
      expect(bridge.lastTagOrder, ['日常', '工作']);
      expect(bridge.refreshCount, before + 2);

      await controller.updateGrouping(TaskGrouping.tag);
      await controller.updateTagOrder(['日常', '工作']);
      expect(bridge.refreshCount, before + 2, reason: '没变化不重画');
    });

    test('排序方式没变就不推，也不重画（别把列表弹回顶部）', () async {
      controller.start();
      await Future<void>.delayed(Duration.zero);
      final before = bridge.refreshCount;

      await controller.updateSortMode(TaskSortMode.custom);

      expect(bridge.refreshCount, before);
    });

    test('回前台时采纳桌面上选的排序方式，并交给 App', () async {
      bridge.pendingSortMode = 'priority';

      controller.start();
      await controller.onAppResumed();

      expect(appliedSortModes, <TaskSortMode>[TaskSortMode.priority]);
      expect(bridge.lastSortMode, 'priority', reason: '关键是要回到同一个值上');
    });

    test('桌面上没点过排序按钮时不动 App 的排序', () async {
      controller.start();
      await controller.onAppResumed();

      expect(appliedSortModes, isEmpty);
      expect(bridge.lastSortMode, 'custom');
    });

    test('连续写库只触发一次刷新（防抖合并）', () async {
      controller.start();
      await Future<void>.delayed(Duration.zero);
      final before = bridge.refreshCount;

      await repository.create(title: 'A', dueAt: DateTime(2026, 12, 5));
      await repository.create(title: 'B', dueAt: DateTime(2026, 12, 5));
      await repository.create(title: 'C', dueAt: DateTime(2026, 12, 5));
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(bridge.refreshCount, before + 1);
    });

    test('回前台时把桌面勾掉的重复任务补齐', () async {
      final task = await repository.create(
        title: '喝水',
        dueAt: DateTime(2026, 12, 5),
        recurrence: 'daily',
      );
      await completeLikeNative(task!.id);
      bridge.completedTaskIds = <String>[task.id];

      controller.start();
      await controller.onAppResumed();

      final open = await openTasks();
      expect(open, hasLength(1));
      expect(open.single.dueAt, DateTime(2026, 12, 6));
    });

    test('回前台处理桌面勾掉的任务时，会通知 drift 这些行变了', () async {
      // 原生是另一个数据库连接，drift 不会自己知道。不通知的话，用户回到
      // App 看到的还是勾选前的状态（首页列表、自动备份都停在旧数据）。
      final task = await repository.create(
        title: '交房租',
        dueAt: DateTime(2026, 12, 5),
      );
      await completeLikeNative(task!.id);
      bridge.completedTaskIds = <String>[task.id];

      var notified = 0;
      final subscription = db.tableUpdates().listen((_) => notified++);
      addTearDown(subscription.cancel);

      controller.start();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await controller.onAppResumed();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(notified, greaterThan(0), reason: '应该发一次表变更通知');
    });

    test('桌面新建或改期只通知当前空间重读，回执只消费一次', () async {
      controller.start();
      bridge.edited = true;
      var notified = 0;
      final subscription = db.tableUpdates().listen((_) => notified++);
      addTearDown(subscription.cancel);
      await controller.onAppResumed();
      await Future<void>.delayed(Duration.zero);
      expect(bridge.receiptDatabase, Space.local.dbName);
      expect(notified, 1);
      await controller.onAppResumed();
      await Future<void>.delayed(Duration.zero);
      expect(notified, 1);
    });

    test('桌面完成后又撤销，回到前台不补第二条重复任务', () async {
      final task = await repository.create(
        title: '喝水',
        dueAt: DateTime(2026, 12, 5),
        recurrence: 'daily',
      );
      await completeLikeNative(task!.id);
      bridge.completedTaskIds = [task.id];
      await (db.update(db.tasks)..where((t) => t.id.equals(task.id))).write(
        const TasksCompanion(done: Value(false), completedAt: Value(null)),
      );
      controller.start();
      await controller.onAppResumed();
      expect((await openTasks()).single.id, task.id);
    });

    test('从收件箱卡片打开详情时传递准确任务，重复回前台不会再弹', () async {
      final task = await repository.create(title: '稍后安排');
      bridge.launchTaskId = task!.id;
      final details = <Task>[];
      controller.start();
      await controller.onAppResumed(openDetails: details.add);
      await controller.onAppResumed(openDetails: details.add);
      expect(details.single.id, task.id);
      expect(details.single.dueAt, isNull);
    });

    test('从桌面点某条任务时跳到它所在的那一天', () async {
      final task = await repository.create(
        title: '开会',
        dueAt: DateTime(2026, 12, 8),
      );
      bridge.launchTaskId = task!.id;

      controller.start();
      await controller.onAppResumed();

      expect(openedDays.single, DateTime(2026, 12, 8));
    });

    test('任务被删掉之后再点它，不会跳去错误的日期', () async {      final task = await repository.create(
        title: '开会',
        dueAt: DateTime(2026, 12, 8),
      );
      await repository.softDelete(task!.id);
      bridge.launchTaskId = task.id;

      controller.start();
      await controller.onAppResumed();

      expect(openedDays, isEmpty);
    });

    test('桌面上点了齿轮：回前台打开外观设置，而不是跳某条任务', () async {
      bridge.launchSettings = true;
      var opened = 0;

      controller.start();
      await controller.onAppResumed(openWidgetSettings: () => opened++);

      expect(opened, 1);
      expect(openedDays, isEmpty, reason: '齿轮不该顺带跳到哪一天');

      await controller.onAppResumed(openWidgetSettings: () => opened++);
      expect(opened, 1, reason: '原生取一次就清，切回前台不该反复弹设置页');
    });

    test('没点齿轮时不会打开外观设置', () async {
      var opened = 0;

      controller.start();
      await controller.onAppResumed(openWidgetSettings: () => opened++);

      expect(opened, 0);
    });
  });
}
