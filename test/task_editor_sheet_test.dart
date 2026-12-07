// 任务编辑面板的交互回归测试。
//
// 背景：新建面板打开时弹输入法的问题修好之后，点开已有待办编辑也别再自动弹；
// 这里守住「点开 → 不弹输入法 → 点标题才弹 → 改完自动落库」这条路径。
// 从「必须点保存」改成自动保存之后，重点盯两件事：
//   * 改完不点任何按钮，停下就已经写进库；
//   * 直接关面板也不会把改动丢掉。
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/task_editor_sheet.dart';
import 'package:todo/features/tasks/widgets/task_tile.dart';

void main() {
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

  /// 一条已有待办，编辑面板拿它当入参。
  Task makeTask() => Task(
        id: 't1',
        title: '买牛奶',
        notes: '低脂的',
        dueAt: DateTime(2026, 11, 24),
        priority: 1,
        done: false,
        deleted: false,
        sortOrder: 0,
        createdAt: DateTime(2026, 11, 20),
        updatedAt: DateTime(2026, 11, 20),
        completedAt: null,
        recurrence: '',
      );

  /// 最小入口：点按钮 → 打开编辑面板（不拖 DayPage 的数据流进测试）。
  Future<void> openEditor(
    WidgetTester tester,
    ProviderContainer container,
    AppDatabase db,
  ) async {
    final task = makeTask();
    await db.into(db.tasks).insert(task);
    await tester.pumpWidget(
      wrap(
        container,
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => openTaskEditor(context, task),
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

  Finder doneButton() => find.widgetWithText(FilledButton, '完成');

  testWidgets('点开已有待办时不自动弹输入法，点标题才弹', (tester) async {
    final h = makeHarness();
    await openEditor(tester, h.container, h.db);

    expect(find.text('完成'), findsOneWidget, reason: '底部是「完成」，不是「保存」');

    final title = tester.widget<TextField>(find.byType(TextField).at(0));
    expect(title.autofocus, isFalse, reason: '编辑面板打开时不该自动聚焦标题');
    expect(
      tester.testTextInput.isVisible,
      isFalse,
      reason: '没点输入框，输入法不该自己弹出来',
    );

    await tester.tap(find.byType(TextField).at(0));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('改完标题不点按钮也会自动落库', (tester) async {
    final h = makeHarness();
    await openEditor(tester, h.container, h.db);

    await tester.enterText(find.byType(TextField).at(0), '买豆浆');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    final tasks = await h.db.select(h.db.tasks).get();
    expect(tasks.single.title, '买豆浆', reason: '停下就已经写进库，不用点按钮');
    expect(tasks.single.notes, '低脂的', reason: '没动备注就不该丢');
  });

  testWidgets('直接关面板，改动不会丢', (tester) async {
    final h = makeHarness();
    await openEditor(tester, h.container, h.db);

    await tester.enterText(find.byType(TextField).at(0), '买豆浆');
    // 不等防抖窗口，紧接着就关掉面板。
    Navigator.of(tester.element(find.byType(TaskEditorPanel))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final tasks = await h.db.select(h.db.tasks).get();
    expect(tasks.single.title, '买豆浆', reason: '关面板时要补写最后一笔');
  });

  testWidgets('点「完成」：落库并关闭面板', (tester) async {
    final h = makeHarness();
    await openEditor(tester, h.container, h.db);

    await tester.enterText(find.byType(TextField).at(0), '买豆浆');
    await tester.pump();
    await tester.tap(doneButton());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('完成'), findsNothing, reason: '完成后编辑面板应该关闭');
    final tasks = await h.db.select(h.db.tasks).get();
    expect(tasks.single.title, '买豆浆');
  });

  testWidgets('什么都没改就关面板：不写库', (tester) async {
    final h = makeHarness();
    await openEditor(tester, h.container, h.db);

    final before = (await h.db.select(h.db.tasks).getSingle()).updatedAt;
    Navigator.of(tester.element(find.byType(TaskEditorPanel))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final after = (await h.db.select(h.db.tasks).getSingle()).updatedAt;
    expect(after, before, reason: '没改内容就不该白写一次 updatedAt');
  });

  testWidgets('新建和编辑面板都不显示「颜色」：颜色只按优先级走', (tester) async {
    final h = makeHarness();
    await openEditor(tester, h.container, h.db);

    expect(find.text('颜色'), findsNothing, reason: '面板里不给自选颜色');
    expect(find.byTooltip('蓝'), findsNothing);
  });
}
