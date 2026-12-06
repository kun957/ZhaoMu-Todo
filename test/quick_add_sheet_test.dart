// 新建任务面板的交互回归测试。
//
// 背景：首页原来是底部常驻一条输入栏，现在换成右下角 FAB + 底部弹层；
// 面板改成「边输入边自动保存」之后，这里守住三件事：
//   1. 输入停下就自动入库，不用点任何按钮；
//   2. 不点「完成」直接把面板关掉，内容也已经存好（用户最怕的那条路径）；
//   3. 「取消」会把本轮自动建出来的任务整条丢掉，回收站里不留残渣。
// 另外继续盯：打开面板时不自动弹输入法、备注/优先级/重复在新建时就能填。
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/quick_add_sheet.dart';

void main() {
  /// 建一个内存库 + ProviderContainer，测试结束后一起销毁。
  ({AppDatabase db, ProviderContainer container}) makeHarness() {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWith((ref) => db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    return (db: db, container: container);
  }

  Widget wrap(ProviderContainer container, Widget home, {double textScale = 1}) {
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: home,
      ),
    );
  }

  /// 一个最小的打开入口：点按钮 → 弹层，避免把 DayPage 的一堆数据流拖进测试。
  Future<void> openSheet(
    WidgetTester tester,
    ProviderContainer container, {
    DateTime? dueAt,
  }) async {
    await tester.pumpWidget(
      wrap(
        container,
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showQuickAddSheet(
                  context,
                  dueAt: dueAt,
                  hint: '丢进收件箱，稍后再安排',
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 标题、备注两个输入框；标题在前。
  Finder titleField() => find.byType(TextField).at(0);
  Finder notesField() => find.byType(TextField).at(1);
  Finder doneButton() => find.widgetWithText(FilledButton, '完成');

  /// 输入之后等过自动保存的防抖窗口。
  Future<void> settleAutosave(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 500));
    // 写库是异步的，再给一轮微任务。
    await tester.pump();
  }

  /// 模拟下滑 / 返回键关面板：直接 pop 掉弹层，不点任何按钮。
  Future<void> dismissSheet(WidgetTester tester) async {
    Navigator.of(tester.element(find.byType(QuickAddSheet))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('输入标题后不点按钮，任务也会自动入库', (tester) async {
    final h = makeHarness();
    await openSheet(tester, h.container);

    expect(find.byType(QuickAddSheet), findsOneWidget);

    await tester.enterText(titleField(), '买牛奶');
    await settleAutosave(tester);

    final tasks = await h.db.select(h.db.tasks).get();
    expect(tasks, hasLength(1), reason: '停下手就已经存进去了');
    expect(tasks.single.title, '买牛奶');
    expect(tasks.single.dueAt, isNull, reason: '收件箱入口建的任务没有日期');
    // 面板还开着，用户可能接着写备注。
    expect(find.byType(QuickAddSheet), findsOneWidget);
  });

  testWidgets('输入完直接关面板，内容不会丢', (tester) async {
    final h = makeHarness();
    await openSheet(tester, h.container);

    await tester.enterText(titleField(), '买牛奶');
    // 不等防抖窗口，紧接着就退出——这是「写了一半不小心退出」的场景。
    await dismissSheet(tester);

    expect(find.byType(QuickAddSheet), findsNothing);
    final tasks = await h.db.select(h.db.tasks).get();
    expect(tasks, hasLength(1), reason: '关面板时要补写最后一笔');
    expect(tasks.single.title, '买牛奶');
  });

  testWidgets('备注、日期、重复、优先级改了都会自动保存', (tester) async {
    final h = makeHarness();
    await openSheet(tester, h.container);

    await tester.enterText(titleField(), '交周报');
    await tester.enterText(notesField(), '附上本周数据');
    await tester.tap(find.text('每天'));
    await tester.tap(find.text('高'));
    await tester.tap(find.text('明天'));
    await settleAutosave(tester);

    final tasks = await h.db.select(h.db.tasks).get();
    expect(tasks, hasLength(1));
    expect(tasks.single.notes, '附上本周数据');
    expect(tasks.single.priority, 2, reason: '选的是「高」');
    expect(tasks.single.recurrence, 'daily');
    expect(tasks.single.dueAt, isNotNull, reason: '选的是「明天」');
  });

  testWidgets('标题清空后，自动建出来的那条会被收回', (tester) async {
    final h = makeHarness();
    await openSheet(tester, h.container);

    await tester.enterText(titleField(), '买牛奶');
    await settleAutosave(tester);
    expect(await h.db.select(h.db.tasks).get(), hasLength(1));

    await tester.enterText(titleField(), '');
    await settleAutosave(tester);

    expect(await h.db.select(h.db.tasks).get(), isEmpty);
    expect(find.byType(QuickAddSheet), findsOneWidget);
  });

  testWidgets('「取消」把本轮自动建出来的任务丢弃，不进回收站', (tester) async {
    final h = makeHarness();
    await openSheet(tester, h.container);

    await tester.enterText(titleField(), '写错的');
    await settleAutosave(tester);
    expect(await h.db.select(h.db.tasks).get(), hasLength(1));

    await tester.tap(find.text('取消'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(QuickAddSheet), findsNothing);
    expect(await h.db.select(h.db.tasks).get(), isEmpty, reason: '取消 = 当作没建过');
  });

  testWidgets('选颜色会随任务存下来，再点同一格就取消', (tester) async {
    final h = makeHarness();
    await openSheet(tester, h.container);

    await tester.enterText(titleField(), '交周报');
    await settleAutosave(tester);

    // 第 6 档是「蓝」；点一下选中，再点一下回到「不指定」
    await tester.tap(find.byTooltip('蓝'));
    await settleAutosave(tester);
    var tasks = await h.db.select(h.db.tasks).get();
    expect(tasks.single.color, 6, reason: '蓝是第 6 档');

    await tester.tap(find.byTooltip('蓝'));
    await settleAutosave(tester);
    tasks = await h.db.select(h.db.tasks).get();
    expect(tasks.single.color, isNull, reason: '再点一次应该取消标记色');
  });

  testWidgets('打开面板不自动聚焦标题，输入法不弹', (tester) async {
    final h = makeHarness();
    await openSheet(tester, h.container);

    final field = tester.widget<TextField>(titleField());
    expect(field.autofocus, isFalse, reason: '面板打开时不该自动聚焦标题');
    expect(
      tester.testTextInput.isVisible,
      isFalse,
      reason: '没点输入框，输入法不该自己弹出来',
    );

    // 点一下标题才开始输入。
    await tester.tap(titleField());
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('点「完成」关闭面板，任务保留', (tester) async {
    final h = makeHarness();
    await openSheet(tester, h.container);

    await tester.enterText(titleField(), '买豆浆');
    await tester.pump();
    await tester.tap(doneButton());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(QuickAddSheet), findsNothing);
    final tasks = await h.db.select(h.db.tasks).get();
    expect(tasks.single.title, '买豆浆');
  });

  testWidgets('回车提交也能收尾', (tester) async {
    final h = makeHarness();
    await openSheet(tester, h.container);

    await tester.enterText(titleField(), '写周报');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(QuickAddSheet), findsNothing);
    final tasks = await h.db.select(h.db.tasks).get();
    expect(tasks.single.title, '写周报');
  });

  testWidgets('首页传进来的日期会成为新任务的日期', (tester) async {
    final day = DateTime(2026, 11, 20);
    final h = makeHarness();
    await openSheet(tester, h.container, dueAt: day);

    await tester.enterText(titleField(), '周五的事');
    await tester.tap(doneButton());
    await tester.pump();
    await settleAutosave(tester);

    final tasks = await h.db.select(h.db.tasks).get();
    expect(tasks.single.dueAt, day);
  });

  testWidgets('什么都没写就点「完成」：面板关掉，不留空任务', (tester) async {
    final h = makeHarness();
    await openSheet(tester, h.container);

    await tester.enterText(titleField(), '   ');
    await tester.pump();
    await tester.tap(doneButton());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(QuickAddSheet), findsNothing);
    expect(await h.db.select(h.db.tasks).get(), isEmpty);
  });

  testWidgets('窄屏 + 大字号下底部那行提示不溢出', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 760 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final h = makeHarness();
    await tester.pumpWidget(
      wrap(
        h.container,
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showQuickAddSheet(
                  context,
                  dueAt: DateTime(2026, 12, 1),
                  hint: '要做什么？',
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
        textScale: 1.4,
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.enterText(titleField(), '买牛奶');
    await settleAutosave(tester);

    expect(find.text('已自动保存'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '「取消 / 已自动保存 / 完成」不能挤溢出');
  });
}
