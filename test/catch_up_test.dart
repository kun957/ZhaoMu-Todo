// 「新的一天，把没做完的挪到今天」的回归测试。
//
// 三块分开测：
// 1. 纯规则（该不该弹、文案怎么说、什么算「真的看得见」）——不碰界面；
// 2. 仓储层（哪些算遗留、挪动只动该动的）——内存数据库；
// 3. 卡片交互（一键挪 / 逐条勾选 / 今日不再提醒 / 已提醒过就不再弹）。
import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/catch_up.dart';
import 'package:todo/core/day.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/task_repository.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/catch_up_prompt.dart';

final DateTime _today = DateTime(2026, 11, 19);
final DateTime _yesterday = DateTime(2026, 11, 18);

void main() {
  late AppDatabase db;
  late TaskRepository repository;
  late SharedPreferences prefs;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = TaskRepository(db);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  tearDown(() => db.close());

  Future<void> addTask({
    required String id,
    required String title,
    DateTime? due,
    bool done = false,
    bool deleted = false,
    double sortOrder = 1000,
    int priority = 1,
  }) async {
    final now = DateTime(2026, 11, 19, 9);
    await db.into(db.tasks).insert(
          Task(
            id: id,
            title: title,
            notes: '',
            dueAt: due,
            priority: priority,
            done: done,
            deleted: deleted,
            sortOrder: sortOrder,
            createdAt: now,
            updatedAt: now,
            completedAt: done ? now : null,
            recurrence: '',
          ),
        );
  }

  ProviderContainer makeContainer({SharedPreferences? preferences}) {
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWith((ref) => db),
        sharedPreferencesProvider.overrideWithValue(preferences ?? prefs),
        todayProvider.overrideWith((ref) => _today),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Widget wrap(ProviderContainer container) => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(
            body: Stack(
              children: [
                Positioned(
                  top: 6,
                  left: 12,
                  right: 12,
                  child: CatchUpPrompt(),
                ),
              ],
            ),
          ),
        ),
      );

  group('纯规则', () {
    test('开关关掉、没有遗留、今天已经提醒过，都不该再弹', () {
      expect(
        shouldOfferCatchUp(
          enabled: false,
          promptedOn: null,
          today: _today,
          overdueCount: 3,
        ),
        isFalse,
      );
      expect(
        shouldOfferCatchUp(
          enabled: true,
          promptedOn: null,
          today: _today,
          overdueCount: 0,
        ),
        isFalse,
      );
      expect(
        shouldOfferCatchUp(
          enabled: true,
          promptedOn: _today,
          today: _today,
          overdueCount: 3,
        ),
        isFalse,
      );
      expect(
        shouldOfferCatchUp(
          enabled: true,
          promptedOn: null,
          today: _today,
          overdueCount: 3,
        ),
        isTrue,
      );
      // 昨天提醒过，今天还是要问
      expect(
        shouldOfferCatchUp(
          enabled: true,
          promptedOn: _yesterday,
          today: _today,
          overdueCount: 1,
        ),
        isTrue,
      );
    });

    test('只有「首页可见 + 页面在最上层」才算真的看得见', () {
      expect(catchUpIsObservable(tabVisible: true, routeCurrent: true), isTrue);
      expect(
        catchUpIsObservable(tabVisible: false, routeCurrent: true),
        isFalse,
        reason: '停在别的 tab 时首页还在树里，但用户看不见',
      );
      expect(
        catchUpIsObservable(tabVisible: true, routeCurrent: false),
        isFalse,
        reason: '被别的页面盖住时也一样',
      );
    });

    test('只有全是昨天的才说「昨天」，更早的说明逾期几天', () {
      expect(
        catchUpHeadline(count: 3, earliest: _yesterday, today: _today),
        '昨天，您有 3 条待办尚未完成',
      );
      expect(
        catchUpHeadline(
          count: 2,
          earliest: DateTime(2026, 11, 15),
          today: _today,
        ),
        '您有 2 条待办尚未完成',
      );
      expect(
        catchUpNote(earliest: _yesterday, today: _today),
        '要把它们一起移到今天吗？',
      );
      expect(
        catchUpNote(
          earliest: DateTime(2026, 11, 15),
          today: _today,
        ),
        '最早的一条在 11月15日，已逾期 4 天',
      );
    });

    test('daysBetween 只数自然日，跨月也对', () {
      expect(daysBetween(DateTime(2026, 11, 18), _today), 1);
      expect(daysBetween(DateTime(2026, 10, 31), DateTime(2026, 11, 2)), 2);
      expect(daysBetween(_today, _today), 0);
      expect(daysBetween(_today, _yesterday), -1);
    });

    test('开关和「今天已提醒」都会落盘，重开也能读回来', () async {
      final controller = CatchUpController(prefs);
      expect(controller.state.enabled, isTrue, reason: '默认开着');
      expect(controller.state.promptedOn, isNull);

      await controller.setEnabled(false);
      await controller.markPrompted(_today);
      expect(prefs.getBool(CatchUpController.enabledKey), isFalse);
      expect(prefs.getString(CatchUpController.promptedDayKey), '2026-11-19');

      final reloaded = CatchUpController(prefs);
      expect(reloaded.state.enabled, isFalse);
      expect(reloaded.state.promptedOnDay(_today), isTrue);
      expect(reloaded.state.promptedOnDay(_yesterday), isFalse);
    });
  });

  group('仓储层', () {
    test('只认今天之前、没完成的：已完成、已删除、收件箱都不算遗留', () async {
      await addTask(id: 'y1', title: '昨天的', due: _yesterday);
      await addTask(id: 'y2', title: '前天的', due: DateTime(2026, 11, 17));
      await addTask(id: 't1', title: '今天的', due: _today);
      await addTask(id: 'done', title: '昨天已完成', due: _yesterday, done: true);
      await addTask(
        id: 'deleted',
        title: '昨天已删除',
        due: _yesterday,
        deleted: true,
      );
      await addTask(id: 'inbox', title: '收件箱');

      final overdue = await repository.watchOverdueBefore(_today).first;
      expect(overdue.map((t) => t.id), ['y2', 'y1'], reason: '按日期升序');
    });

    test('moveToDay 排到今天末尾，不动其它日期的任务', () async {
      await addTask(id: 'today', title: '今天本来就有', due: _today);
      await addTask(id: 'y1', title: '昨天的', due: _yesterday);
      await addTask(id: 'y2', title: '前天的', due: DateTime(2026, 11, 17));
      await addTask(id: 'later', title: '明天的', due: DateTime(2026, 11, 20));
      await addTask(id: 'done', title: '昨天已完成', due: _yesterday, done: true);
      await addTask(id: 'inbox', title: '收件箱');

      final moved = await repository.moveToDay(['y1', 'y2'], _today);
      expect(moved, 2);

      final rows = {
        for (final task in await db.select(db.tasks).get()) task.id: task,
      };
      expect(rows['y1']!.dueAt, _today);
      expect(rows['y2']!.dueAt, _today);
      expect(rows['later']!.dueAt, DateTime(2026, 11, 20));
      expect(rows['done']!.dueAt, _yesterday, reason: '已完成的不该被挪');
      expect(rows['inbox']!.dueAt, isNull);
      // 今天原有的排最前，随后按传入顺序
      expect(rows['today']!.sortOrder, lessThan(rows['y1']!.sortOrder));
      expect(rows['y1']!.sortOrder, lessThan(rows['y2']!.sortOrder));
    });

    test('moveToDay 跳过已删除的，返回值是实际条数', () async {
      await addTask(id: 'live', title: '还在', due: _yesterday);
      await addTask(
        id: 'gone',
        title: '删掉了',
        due: _yesterday,
        deleted: true,
      );

      final moved = await repository.moveToDay(['gone', 'live'], _today);
      expect(moved, 1);

      final rows = {
        for (final task in await db.select(db.tasks).get()) task.id: task,
      };
      expect(rows['live']!.dueAt, _today);
      expect(rows['gone']!.dueAt, _yesterday, reason: '墓碑行不该被改');
    });

    test('moveToDay 空列表直接返回 0', () async {
      expect(await repository.moveToDay(const [], _today), 0);
    });
  });

  group('首页卡片', () {
    testWidgets('昨天有遗留时浮出提醒，点「全部移到今天」全部挪走', (tester) async {
      await addTask(id: 'a', title: '写周报', due: _yesterday);
      await addTask(id: 'b', title: '回邮件', due: _yesterday, sortOrder: 2000);
      await addTask(id: 'c', title: '看日志', due: _yesterday, sortOrder: 3000);

      final container = makeContainer();
      await tester.pumpWidget(wrap(container));
      await tester.pumpAndSettle();

      expect(find.text('昨天，您有 3 条待办尚未完成'), findsOneWidget);
      expect(find.text('全部移到今天'), findsOneWidget);
      expect(find.text('查看详情'), findsOneWidget);
      expect(find.text('今日不再提醒'), findsOneWidget);

      await tester.tap(find.text('全部移到今天'));
      await tester.pumpAndSettle();

      expect(find.text('全部移到今天'), findsNothing, reason: '挪完卡片就该收起');
      expect(find.text('已把 3 条待办移到今天'), findsOneWidget);
      final rows = await db.select(db.tasks).get();
      expect(rows.every((t) => isSameDay(t.dueAt!, _today)), isTrue);
      expect(
        prefs.getString(CatchUpController.promptedDayKey),
        '2026-11-19',
        reason: '显示时就要记下今天已提醒',
      );
    });

    testWidgets('「查看详情」可以只勾选一部分挪走', (tester) async {
      await addTask(id: 'a', title: '写周报', due: _yesterday);
      await addTask(id: 'b', title: '回邮件', due: _yesterday, sortOrder: 2000);
      await addTask(id: 'c', title: '看日志', due: _yesterday, sortOrder: 3000);

      final container = makeContainer();
      await tester.pumpWidget(wrap(container));
      await tester.pumpAndSettle();

      await tester.tap(find.text('查看详情'));
      await tester.pumpAndSettle();

      expect(find.text('选择要移到今天的待办'), findsOneWidget);
      expect(find.text('写周报'), findsOneWidget);
      expect(find.text('移到今天（3）'), findsOneWidget);

      // 取消一条：按钮上的数量跟着变
      await tester.tap(find.text('写周报'));
      await tester.pump();
      expect(find.text('移到今天（2）'), findsOneWidget);

      await tester.tap(find.text('移到今天（2）'));
      await tester.pumpAndSettle();

      final rows = {
        for (final task in await db.select(db.tasks).get()) task.id: task,
      };
      expect(rows['a']!.dueAt, _yesterday, reason: '取消勾选的那条留在昨天');
      expect(rows['b']!.dueAt, _today);
      expect(rows['c']!.dueAt, _today);
      expect(find.text('已把 2 条待办移到今天'), findsOneWidget);
    });

    testWidgets('取消勾选面板不改数据，卡片还在', (tester) async {
      await addTask(id: 'a', title: '写周报', due: _yesterday);

      final container = makeContainer();
      await tester.pumpWidget(wrap(container));
      await tester.pumpAndSettle();

      await tester.tap(find.text('查看详情'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      expect(find.text('全部移到今天'), findsOneWidget);
      final rows = await db.select(db.tasks).get();
      expect(rows.single.dueAt, _yesterday);
    });

    testWidgets('点「今日不再提醒」当场收起并记到今天', (tester) async {
      await addTask(id: 'a', title: '写周报', due: _yesterday);

      final container = makeContainer();
      await tester.pumpWidget(wrap(container));
      await tester.pumpAndSettle();

      await tester.tap(find.text('今日不再提醒'));
      await tester.pumpAndSettle();

      expect(find.text('全部移到今天'), findsNothing);
      expect(prefs.getString(CatchUpController.promptedDayKey), '2026-11-19');
    });

    testWidgets('今天已经提醒过就不再出现', (tester) async {
      await addTask(id: 'a', title: '写周报', due: _yesterday);

      final container = makeContainer();
      await container
          .read(catchUpSettingsProvider.notifier)
          .markPrompted(_today);

      await tester.pumpWidget(wrap(container));
      await tester.pumpAndSettle();

      expect(find.textContaining('尚未完成'), findsNothing);
    });

    testWidgets('停在别的 tab 时不记账，切回首页才提醒并记下今天', (tester) async {
      await addTask(id: 'a', title: '写周报', due: _yesterday);

      final container = makeContainer();
      final tab = ValueNotifier<int>(1); // 1 = 停在日历页
      addTearDown(tab.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: ValueListenableBuilder<int>(
                valueListenable: tab,
                builder: (context, index, _) => IndexedStack(
                  index: index,
                  children: const [
                    Align(
                      alignment: Alignment.topCenter,
                      child: CatchUpPrompt(),
                    ),
                    Center(child: Text('日历页')),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('尚未完成'),
        findsNothing,
        reason: '用户此刻看的是日历页，卡片不该出现',
      );
      expect(
        prefs.getString(CatchUpController.promptedDayKey),
        isNull,
        reason: '看不见的那几帧不该把当天唯一的提醒额度用掉',
      );

      // 切回首页：卡片这时才真正露面，并记下「今天提醒过」。
      tab.value = 0;
      await tester.pumpAndSettle();

      expect(find.text('昨天，您有 1 条待办尚未完成'), findsOneWidget);
      expect(prefs.getString(CatchUpController.promptedDayKey), '2026-11-19');
    });

    testWidgets('被别的页面盖住时不记账，退回首页才提醒', (tester) async {
      await addTask(id: 'a', title: '写周报', due: _yesterday);

      final container = makeContainer();
      final navKey = GlobalKey<NavigatorState>();
      final showCard = ValueNotifier<bool>(false);
      addTearDown(showCard.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            navigatorKey: navKey,
            theme: AppTheme.light(),
            home: Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: showCard,
                builder: (context, value, _) =>
                    value ? const CatchUpPrompt() : const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 先推开一页，再让卡片在被盖住的首页里出现（模拟「停在详情页过夜」）。
      unawaited(
        navKey.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Center(child: Text('全部待办'))),
          ),
        ),
      );
      await tester.pumpAndSettle();

      showCard.value = true;
      await tester.pumpAndSettle();

      expect(find.textContaining('尚未完成'), findsNothing);
      expect(
        prefs.getString(CatchUpController.promptedDayKey),
        isNull,
        reason: '被盖住的首页不该记账',
      );

      // 退回首页：卡片出现并记账。
      navKey.currentState!.pop();
      await tester.pumpAndSettle();

      expect(find.text('昨天，您有 1 条待办尚未完成'), findsOneWidget);
      expect(prefs.getString(CatchUpController.promptedDayKey), '2026-11-19');
    });

    testWidgets('跨过零点后重新提醒，昨天点过「今日不再提醒」也照问', (tester) async {
      await addTask(id: 'a', title: '写周报', due: _yesterday);

      final container = makeContainer();
      await tester.pumpWidget(wrap(container));
      await tester.pumpAndSettle();

      await tester.tap(find.text('今日不再提醒'));
      await tester.pumpAndSettle();
      expect(find.text('全部移到今天'), findsNothing);

      // 模拟 HomeShell 的零点刷新：「今天」和「选中日期」一起滚到 11/20
      final tomorrow = DateTime(2026, 11, 20);
      container.read(todayProvider.notifier).state = tomorrow;
      container.read(selectedDateProvider.notifier).state = tomorrow;
      await tester.pumpAndSettle();

      expect(find.text('全部移到今天'), findsOneWidget, reason: '新的一天要重新问');
      expect(
        find.text('您有 1 条待办尚未完成'),
        findsOneWidget,
        reason: '拖了两天就不再说是「昨天」',
      );
      expect(
        find.text('最早的一条在 11月18日，已逾期 2 天'),
        findsOneWidget,
      );
    });

    testWidgets('设置里关掉提醒后不再出现', (tester) async {
      await addTask(id: 'a', title: '写周报', due: _yesterday);

      SharedPreferences.setMockInitialValues(
        {CatchUpController.enabledKey: false},
      );
      final disabledPrefs = await SharedPreferences.getInstance();
      final container = makeContainer(preferences: disabledPrefs);

      await tester.pumpWidget(wrap(container));
      await tester.pumpAndSettle();

      expect(find.textContaining('尚未完成'), findsNothing);
      expect(disabledPrefs.getBool(CatchUpController.enabledKey), isFalse);
    });
  });

  group('自动移到今天', () {
    Future<SharedPreferences> autoPrefs({bool enabled = true}) async {
      SharedPreferences.setMockInitialValues({
        CatchUpController.modeKey: 'auto',
        if (!enabled) CatchUpController.enabledKey: false,
      });
      return SharedPreferences.getInstance();
    }

    test('模式落盘，重开能读回来；改开关、记日子都不丢模式', () async {
      final controller = CatchUpController(prefs);
      expect(controller.state.mode, CatchUpMode.prompt, reason: '默认还是「每天问我」');

      await controller.setMode(CatchUpMode.auto);
      expect(prefs.getString(CatchUpController.modeKey), 'auto');
      expect(CatchUpController(prefs).state.mode, CatchUpMode.auto);

      await controller.setEnabled(false);
      expect(CatchUpController(prefs).state.mode, CatchUpMode.auto,
          reason: '关开关不该把模式弄丢');
      await controller.markPrompted(_today);
      await controller.markAutoMoved(_today);
      final reloaded = CatchUpController(prefs);
      expect(reloaded.state.mode, CatchUpMode.auto);
      expect(reloaded.state.promptedOnDay(_today), isTrue);
      expect(reloaded.state.autoMovedOnDay(_today), isTrue,
          reason: '两本账各记各的，落盘后都读得回来');

      // 认不出来的名字退回默认，不会让小组件或首页行为错乱。
      expect(CatchUpMode.parse('whatever'), CatchUpMode.prompt);
      expect(CatchUpMode.parse(null), CatchUpMode.prompt);
      expect(CatchUpMode.parse('auto'), CatchUpMode.auto);
    });

    testWidgets('有遗留时不弹卡片，直接挪走并提示', (tester) async {
      await addTask(id: 'a', title: '写周报', due: _yesterday);
      await addTask(id: 'b', title: '回邮件', due: _yesterday, sortOrder: 2000);

      final auto = await autoPrefs();
      final container = makeContainer(preferences: auto);
      await tester.pumpWidget(wrap(container));
      await tester.pumpAndSettle();

      expect(find.textContaining('尚未完成'), findsNothing,
          reason: '自动模式不再弹提醒卡片');
      expect(find.text('全部移到今天'), findsNothing);
      expect(find.text('已把 2 条遗留待办移到今天'), findsOneWidget);

      final rows = await db.select(db.tasks).get();
      expect(rows.every((t) => isSameDay(t.dueAt!, _today)), isTrue);
      expect(auto.getString(CatchUpController.autoDayKey), '2026-11-19',
          reason: '自动处理要记在自动模式自己的账本上');
    });

    testWidgets('没有遗留也记「今天处理过」，之后新建的逾期不再被挪', (tester) async {
      await addTask(id: 't', title: '今天的', due: _today);

      final auto = await autoPrefs();
      final container = makeContainer(preferences: auto);
      await tester.pumpWidget(wrap(container));
      await tester.pumpAndSettle();

      expect(find.textContaining('已把'), findsNothing);
      expect(auto.getString(CatchUpController.autoDayKey), '2026-11-19',
          reason: '当天第一帧就要记账，防止稍后误挪');

      // 用户当天故意新建一条「昨天」的待办：额度已用掉，不该被自动挪走。
      await addTask(id: 'late', title: '故意记在昨天', due: _yesterday);
      await tester.pumpAndSettle();

      final rows = {for (final t in await db.select(db.tasks).get()) t.id: t};
      expect(rows['late']!.dueAt, _yesterday);
      expect(find.textContaining('已把'), findsNothing);
    });

    testWidgets('今天已经处理过就不再动', (tester) async {
      await addTask(id: 'a', title: '写周报', due: _yesterday);

      final container = makeContainer(preferences: await autoPrefs());
      await container
          .read(catchUpSettingsProvider.notifier)
          .markAutoMoved(_today);

      await tester.pumpWidget(wrap(container));
      await tester.pumpAndSettle();

      final rows = await db.select(db.tasks).get();
      expect(rows.single.dueAt, _yesterday);
      expect(find.textContaining('已把'), findsNothing);
    });

    testWidgets('提醒卡片先用掉当天额度，切到自动后照样挪', (tester) async {
      // 用户事故还原：装上新版打开 App 时还是「每天问我」，卡片弹出来
      // 并把当天额度记在卡片头上；用户随后切到「自动移到今天」，
      // 自动模式不能因为「卡片弹过了」就不干活。
      await addTask(id: 'a', title: '写周报', due: _yesterday);
      await addTask(id: 'b', title: '回邮件', due: _yesterday, sortOrder: 2000);

      final auto = await autoPrefs();
      final container = makeContainer(preferences: auto);
      await container
          .read(catchUpSettingsProvider.notifier)
          .markPrompted(_today); // 模拟：当天卡片已经弹过

      await tester.pumpWidget(wrap(container));
      await tester.pumpAndSettle();

      expect(find.textContaining('已把 2 条遗留待办移到今天'), findsOneWidget);
      final rows = await db.select(db.tasks).get();
      expect(rows.every((t) => isSameDay(t.dueAt!, _today)), isTrue);
      expect(auto.getString(CatchUpController.autoDayKey), '2026-11-19',
          reason: '自动的账记在自动的头上，不占卡片的');
      expect(auto.getString(CatchUpController.promptedDayKey), '2026-11-19',
          reason: '卡片那笔账也还在，谁也不覆盖谁');
    });

    testWidgets('总开关关掉时自动模式也不动', (tester) async {
      await addTask(id: 'a', title: '写周报', due: _yesterday);

      final container =
          makeContainer(preferences: await autoPrefs(enabled: false));
      await tester.pumpWidget(wrap(container));
      await tester.pumpAndSettle();

      final rows = await db.select(db.tasks).get();
      expect(rows.single.dueAt, _yesterday);
      expect(find.textContaining('已把'), findsNothing);
    });

    testWidgets('停在别的 tab 也照挪：自动模式不看「看不看得见」', (tester) async {
      await addTask(id: 'a', title: '写周报', due: _yesterday);

      final container = makeContainer(preferences: await autoPrefs());
      final tab = ValueNotifier<int>(1); // 1 = 停在日历页
      addTearDown(tab.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: ValueListenableBuilder<int>(
                valueListenable: tab,
                builder: (context, index, _) => IndexedStack(
                  index: index,
                  children: const [
                    Align(
                      alignment: Alignment.topCenter,
                      child: CatchUpPrompt(),
                    ),
                    Center(child: Text('日历页')),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 提醒卡片模式下这里必须按兵不动；自动模式挪数据是数据层的事，
      // 用户半夜挂在后台、停在别的 tab 时也该照挪。
      final rows = await db.select(db.tasks).get();
      expect(rows.single.dueAt, _today);
    });
  });
}
