// 新建任务面板的交互回归测试。
//
// 背景：首页原来是底部常驻一条输入栏，现在换成右下角 FAB + 底部弹层，
// 这里守住「点开 → 填写 → 提交 → 落库并关闭」这条主路径；
// 另外盯两件事：打开面板时不自动弹输入法、备注/优先级/重复在新建时就能填。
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

  Widget wrap(ProviderContainer container, Widget child) {
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        home: child,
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
  Finder addButton() => find.widgetWithText(FilledButton, '添加');

  testWidgets('点开面板、输入标题、点「添加」：任务入库且面板关闭', (tester) async {
    final h = makeHarness();
    await openSheet(tester, h.container);

    expect(find.byType(QuickAddSheet), findsOneWidget);

    await tester.enterText(titleField(), '买牛奶');
    await tester.pump();
    await tester.tap(addButton());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(QuickAddSheet), findsNothing, reason: '提交后面板应该关闭');

    final tasks = await h.db.select(h.db.tasks).get();
    expect(tasks, hasLength(1));
    expect(tasks.single.title, '买牛奶');
    expect(tasks.single.dueAt, isNull, reason: '收件箱入口建的任务没有日期');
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

  testWidgets('新建时就能补备注、选重复和优先级', (tester) async {
    final h = makeHarness();
    await openSheet(tester, h.container);

    await tester.enterText(titleField(), '交周报');
    await tester.enterText(notesField(), '附上本周数据');
    await tester.pump();

    await tester.tap(find.text('每天'));
    await tester.tap(find.text('高'));
    await tester.pump();

    await tester.tap(addButton());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final tasks = await h.db.select(h.db.tasks).get();
    expect(tasks, hasLength(1));
    expect(tasks.single.notes, '附上本周数据');
    expect(tasks.single.priority, 2, reason: '选的是「高」');
    expect(tasks.single.recurrence, 'daily');
  });

  testWidgets('回车提交也能建任务', (tester) async {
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
    await tester.pump();
    await tester.tap(addButton());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final tasks = await h.db.select(h.db.tasks).get();
    expect(tasks.single.dueAt, day);
  });

  testWidgets('标题空着时「添加」不可用，面板也不关', (tester) async {
    final h = makeHarness();
    await openSheet(tester, h.container);

    await tester.enterText(titleField(), '   ');
    await tester.pump();

    final button = tester.widget<FilledButton>(addButton());
    expect(button.onPressed, isNull, reason: '空标题时按钮应该灰掉');

    await tester.tap(addButton());
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(QuickAddSheet), findsOneWidget);
    expect(await h.db.select(h.db.tasks).get(), isEmpty);
  });
}
