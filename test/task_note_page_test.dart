// 笔记页与弹层入口的交互回归测试。
//
// 守住三条：
// 1. 弹层里备注框还在，笔记只是它下面多出来的一条入口；
// 2. 笔记页默认是预览态，点铅笔才进编辑态；
// 3. 编辑后不用手动保存，改动会自动落库——笔记和备注互不影响。
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/task_note_page.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/note_source_editor.dart';
import 'package:todo/features/tasks/widgets/note_view.dart';
import 'package:todo/features/tasks/widgets/task_editor_sheet.dart';

void main() {
  late AppDatabase db;
  late Directory attachments;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    attachments = await Directory.systemTemp.createTemp('todo_note_test');
    addTearDown(() async {
      await db.close();
      await attachments.delete(recursive: true);
    });
  });

  ProviderContainer makeContainer() {
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWith((ref) => db),
        // path_provider 在测试里没有平台实现，直接给一个临时目录
        attachmentsDirProvider.overrideWith((ref) async => attachments),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<Task> seed({
    String notes = '',
    String? noteMarkdown,
  }) async {
    await db.into(db.tasks).insert(
          TasksCompanion.insert(
            id: 't1',
            title: '卡顿',
            notes: Value(notes),
            noteMarkdown: Value(noteMarkdown),
            createdAt: DateTime(2026, 11, 20),
            updatedAt: DateTime(2026, 11, 20),
          ),
        );
    return (db.select(db.tasks)).getSingle();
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

  group('弹层里的笔记入口', () {
    testWidgets('没有笔记时是「写笔记」，备注框照常可写', (tester) async {
      final task = await seed(notes: '低脂的');
      final container = makeContainer();

      await tester.pumpWidget(
        wrap(
          container,
          Scaffold(body: TaskEditorPanel(task: task)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('写笔记'), findsOneWidget);
      // 备注还在，内容也在：两份内容是并列的
      expect(find.text('低脂的'), findsOneWidget);
    });

    testWidgets('已经有笔记时显示摘要，点进去是笔记页', (tester) async {
      final task = await seed(
        notes: '低脂的',
        noteMarkdown: '## 现象\n\n- [ ] 抓 trace\n\n![图](attachments/a.jpg)',
      );
      final container = makeContainer();

      await tester.pumpWidget(
        wrap(
          container,
          Scaffold(body: TaskEditorPanel(task: task)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('笔记'), findsOneWidget);
      expect(find.textContaining('1 张图'), findsOneWidget);
      expect(find.textContaining('1 个待勾'), findsOneWidget);
      // 备注没有被笔记顶掉
      expect(find.text('低脂的'), findsOneWidget);

      await tester.tap(find.text('笔记'));
      await tester.pumpAndSettle();

      // 进了笔记页：内容按 Markdown 渲染出来
      expect(find.text('现象'), findsOneWidget);
      expect(find.text('抓 trace'), findsOneWidget);
    });

    testWidgets('新建任务时不出现笔记入口', (tester) async {
      final container = makeContainer();

      await tester.pumpWidget(
        wrap(
          container,
          const Scaffold(body: TaskEditorPanel()),
        ),
      );
      await tester.pumpAndSettle();

      // 没有 task.id，写笔记也没地方存，所以入口不出现
      expect(find.text('写笔记'), findsNothing);
    });
  });

  group('笔记页', () {
    testWidgets('默认预览态，点铅笔才进编辑态', (tester) async {
      final task = await seed(noteMarkdown: '## 现象\n\n卡住');
      final container = makeContainer();

      await tester.pumpWidget(
        wrap(
          container,
          TaskNotePage(
            taskId: task.id,
            initialTitle: task.title,
            initialMarkdown: task.noteMarkdown ?? '',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(NoteView), findsOneWidget);
      expect(find.byType(NoteSourceEditor), findsNothing);
      expect(find.text('现象'), findsOneWidget, reason: '渲染态不该露出 ## 标记');

      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();

      expect(find.byType(NoteSourceEditor), findsOneWidget);
      expect(find.byType(NoteFormatToolbar), findsOneWidget);
    });

    testWidgets('编辑后自动落库，备注不受影响', (tester) async {
      final task = await seed(notes: '低脂的', noteMarkdown: '旧内容');
      final container = makeContainer();

      await tester.pumpWidget(
        wrap(
          container,
          TaskNotePage(
            taskId: task.id,
            initialTitle: task.title,
            initialMarkdown: task.noteMarkdown ?? '',
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '## 新内容');
      // 防抖 900ms
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pumpAndSettle();

      final after = await (db.select(db.tasks)).getSingle();
      expect(after.noteMarkdown, '## 新内容');
      expect(after.notes, '低脂的', reason: '存笔记不能把备注写没');
    });

    testWidgets('还没写过笔记时先显示空状态', (tester) async {
      final task = await seed();
      final container = makeContainer();

      await tester.pumpWidget(
        wrap(
          container,
          TaskNotePage(
            taskId: task.id,
            initialTitle: task.title,
            initialMarkdown: '',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('这条还没有笔记'), findsOneWidget);
      expect(find.text('写点什么'), findsOneWidget);
    });
  });
}
