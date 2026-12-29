// 笔记页与弹层入口的交互回归测试。
//
// 守住三条：
// 1. 弹层里备注框还在，笔记只是它下面多出来的一条入口；
// 2. 笔记页默认是预览态，点铅笔才进编辑态；
// 3. 编辑后不用手动保存，改动会自动落库——笔记和备注互不影响。
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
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
    testWidgets('编辑器的着色不改动正文：span 与原文等长', (tester) async {
      final controller = MarkdownHighlightingController(
        text: '看 [链接](https://example.com) 和 **粗体** 还有 `代码`、'
            '![图](attachments/a.jpg)',
      );
      addTearDown(controller.dispose);

      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) {
              context = ctx;
              return const SizedBox();
            },
          ),
        ),
      );

      final span = controller.buildTextSpan(
        context: context,
        style: const TextStyle(fontSize: 15),
        withComposing: false,
      );
      // span 比正文短一个字符，光标定位就会从链接处开始整体错位，
      // 表现为「打字/回车插到别的地方」。
      expect(span.toPlainText(), controller.text);
    });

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

    testWidgets('预览态点勾选框，立即把勾存进库', (tester) async {
      final task = await seed(noteMarkdown: '- [ ] 抓 trace\n- 普通项\n');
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

      await tester.tap(find.byIcon(Icons.check_box_outline_blank));
      await tester.pumpAndSettle();

      final after = await (db.select(db.tasks)).getSingle();
      // 落库时仓库会 trim（既有行为），所以比的是去掉首尾空白的正文
      expect(after.noteMarkdown!.trim(), '- [x] 抓 trace\n- 普通项');
      // 界面上也换成已勾选的样子
      expect(find.byIcon(Icons.check_box), findsOneWidget);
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

    testWidgets('导出菜单能复制带标题的 Markdown', (tester) async {
      String? copied;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final task = await seed(
        noteMarkdown: '## 现象\n\n- [ ] 抓 log',
      );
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

      await tester.tap(find.byTooltip('导出'));
      await tester.pumpAndSettle();
      expect(find.text('复制 Markdown'), findsOneWidget);
      expect(find.text('导出为 .md 文件'), findsOneWidget);
      expect(find.text('导出为 PDF'), findsOneWidget);

      await tester.tap(find.text('复制 Markdown'));
      await tester.pumpAndSettle();

      expect(copied, isNotNull);
      expect(copied, contains('# 卡顿'));
      expect(copied, contains('导出于'));
      // 正文原样带着走
      expect(copied, contains('## 现象'));
      expect(copied, contains('- [ ] 抓 log'));
      expect(find.text('Markdown 已复制到剪贴板'), findsOneWidget);
    });

    testWidgets('笔记为空时导出项不可点', (tester) async {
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

      await tester.tap(find.byTooltip('导出'));
      await tester.pumpAndSettle();

      // PopupMenuItem 的泛型参数是页面私有的枚举，byType 比 runtimeType
      // 会失配，这里按类型判断取到菜单项本身。
      final item = tester.widget<PopupMenuItem<dynamic>>(
        find
            .ancestor(
              of: find.text('导出为 .md 文件'),
              matching: find.byWidgetPredicate((w) => w is PopupMenuItem),
            )
            .first,
      );
      expect(item.enabled, isFalse);
    });

    testWidgets('编辑与预览来回切换时保留滚动位置', (tester) async {      final longNote = List.generate(
        80,
        (i) => '第 $i 段：这是一段用来把页面撑长的笔记内容。',
      ).join('\n\n');
      final task = await seed(noteMarkdown: longNote);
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

      double previewOffset() => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(NoteView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position
          .pixels;

      double editorOffset() => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(NoteSourceEditor),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position
          .pixels;

      // 先在预览态往下翻一段
      await tester.drag(find.byType(NoteView), const Offset(0, -500));
      await tester.pumpAndSettle();
      final before = previewOffset();
      expect(before, greaterThan(0), reason: '测试内容要够长，先滚起来');

      // 切到编辑：位置要跟过去，而不是回到顶部
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      expect(find.byType(NoteSourceEditor), findsOneWidget);
      expect(editorOffset(), greaterThan(0));
      expect(editorOffset(), closeTo(before, 1));

      // 再切回预览：仍然停在原处
      await tester.tap(find.byIcon(Icons.visibility_outlined));
      await tester.pumpAndSettle();
      expect(find.byType(NoteView), findsOneWidget);
      expect(previewOffset(), closeTo(before, 1));
    });
  });
}
