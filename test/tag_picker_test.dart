// 标签选择面板的交互测试：在编辑面板里新建标签并自动落库；
// 管理模式里改名 / 删除标签，任务跟着更新。
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/tag_picker_sheet.dart';
import 'package:todo/features/tasks/widgets/task_editor_sheet.dart';

void main() {
  late SharedPreferences testPrefs;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    testPrefs = await SharedPreferences.getInstance();
  });

  ({AppDatabase db, ProviderContainer container}) makeHarness() {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWith((ref) => db),
        sharedPreferencesProvider.overrideWithValue(testPrefs),
      ],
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
        home: Scaffold(body: child),
      ),
    );
  }

  Task makeTask({String? tag}) => Task(
        id: 't1',
        title: '写周报',
        notes: '',
        dueAt: DateTime(2026, 12, 18),
        priority: 1,
        tag: tag,
        done: false,
        deleted: false,
        sortOrder: 0,
        createdAt: DateTime(2026, 12, 18, 9),
        updatedAt: DateTime(2026, 12, 18, 9),
        completedAt: null,
        recurrence: '',
      );

  testWidgets('编辑面板里新建标签，选完自动保存', (tester) async {
    final h = makeHarness();
    final task = makeTask();
    await h.db.into(h.db.tasks).insert(task);

    await tester.pumpWidget(
      wrap(h.container, TaskEditorPanel(task: task)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ActionChip, '标签'));
    await tester.pumpAndSettle();

    final input = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.hintText == '新建标签，如 工作、日常',
    );
    expect(input, findsOneWidget);
    await tester.enterText(input, ' 工作 ');
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    final row = (await h.db.select(h.db.tasks).get()).single;
    expect(row.tag, '工作');
    expect(find.text('工作'), findsOneWidget, reason: '面板上的标签胶囊跟着变');
  });

  testWidgets('标签管理里能改名和删除，任务跟着更新', (tester) async {
    final h = makeHarness();
    await h.db.into(h.db.tasks).insert(makeTask(tag: '工作'));

    await tester.pumpWidget(
      wrap(
        h.container,
        const TagPickerPanel(selected: '工作'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('工作'), findsOneWidget);

    await tester.tap(find.text('管理'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('重命名'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '日常');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    var rows = await h.db.select(h.db.tasks).get();
    expect(rows.single.tag, '日常');
    expect(find.text('日常'), findsOneWidget);

    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    rows = await h.db.select(h.db.tasks).get();
    expect(rows.single.tag, isNull, reason: '删标签只清标签，不删任务');
    expect(rows, hasLength(1));
    expect(find.text('还没有标签。点「完成」回到选择页新建一个。'), findsOneWidget);
  });
}
