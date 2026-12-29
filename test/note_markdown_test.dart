// 笔记相关的纯逻辑回归测试。
//
// 三条线：
// * plainNotePreview：列表卡片第二行要干净，不能把 `##`、`![]()` 原样漏出去；
// * referencedFiles：孤儿图片回收靠它算差集，漏一个就会误删用户还看着的图；
// * saveNoteMarkdown：笔记和备注是两份内容，存笔记绝不能顺手把备注写没。
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/note_text.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/note_attachments.dart';
import 'package:todo/data/task_repository.dart';
import 'package:todo/features/tasks/widgets/note_source_editor.dart';

void main() {
  group('plainNotePreview', () {
    test('剥掉标题、列表、清单、引用前缀', () {
      const md = '## 现象\n\n- 抓 trace\n- [ ] 换固件\n\n> 结论';
      expect(plainNotePreview(md), '现象 抓 trace 换固件 结论');
    });

    test('图片折成标记，多张带数量', () {
      expect(
        plainNotePreview('![截图](attachments/a.jpg)'),
        '[图片]',
      );
      expect(
        plainNotePreview(
          '![a](attachments/a.jpg)\n![b](attachments/b.jpg)',
        ),
        '[图片×2]',
      );
    });

    test('链接只留文字，行内标记去掉', () {
      expect(
        plainNotePreview('看 **这里** 和 `code` 和 [文档](https://example.com)'),
        '看 这里 和 code 和 文档',
      );
    });

    test('成对双下划线留下内容，单个下划线不碰', () {
      expect(plainNotePreview('__重点__ 和 foo_bar'), '重点 和 foo_bar');
    });

    test('超长截断并加省略号', () {
      final long = '字' * 200;
      final preview = plainNotePreview(long);
      expect(preview.endsWith('…'), isTrue);
      expect(preview.length, lessThan(long.length));
    });

    test('空内容返回空串', () {
      expect(plainNotePreview('   \n\n  '), '');
    });
  });

  group('referencedFiles', () {
    test('抠出所有 attachments 引用', () {
      const md = '前 ![a](attachments/one.jpg) 后\n'
          '![b](attachments/two.png)';
      expect(
        NoteAttachments.referencedFiles(md),
        {'one.jpg', 'two.png'},
      );
    });

    test('普通链接不算图片引用', () {
      expect(
        NoteAttachments.referencedFiles('[文档](attachments/x.jpg)'),
        isEmpty,
      );
    });

    test('没有图片时返回空集', () {
      expect(NoteAttachments.referencedFiles('只有文字'), isEmpty);
    });
  });

  group('saveNoteMarkdown', () {
    late AppDatabase db;
    late TaskRepository repo;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      repo = TaskRepository(db);
      addTearDown(db.close);
    });

    Future<Task> seed() async {
      await db.into(db.tasks).insert(
            TasksCompanion.insert(
              id: 't1',
              title: '卡顿',
              notes: const Value('低脂的那种'),
              createdAt: DateTime(2026, 11, 20),
              updatedAt: DateTime(2026, 11, 20),
            ),
          );
      return (await (db.select(db.tasks)).getSingle());
    }

    test('写笔记不碰备注、标题、日期', () async {
      final task = await seed();
      await repo.saveNoteMarkdown(task.id, '## 现象\n\n卡住');

      final after = await (db.select(db.tasks)).getSingle();
      expect(after.noteMarkdown, '## 现象\n\n卡住');
      expect(after.notes, '低脂的那种', reason: '备注是另一份内容，不能被笔记写没');
      expect(after.title, '卡顿');
      expect(after.dueAt, isNull);
    });

    test('把笔记清空会写回 null，而不是空串', () async {
      final task = await seed();
      await repo.saveNoteMarkdown(task.id, '一些内容');
      await repo.saveNoteMarkdown(task.id, '   ');

      final after = await (db.select(db.tasks)).getSingle();
      expect(after.noteMarkdown, isNull, reason: 'null 才表示「这条没有笔记」');
    });
  });

  group('MarkdownEditing.toggleChecklist', () {
    test('第 N 个勾选框翻转：未勾变勾、已勾变未勾', () {
      const md = '- 普通项\n- [ ] 第一条\n- [x] 第二条\n1. [ ] 第三条';
      expect(
        MarkdownEditing.toggleChecklist(md, 0),
        '- 普通项\n- [x] 第一条\n- [x] 第二条\n1. [ ] 第三条',
      );
      expect(
        MarkdownEditing.toggleChecklist(md, 1),
        '- 普通项\n- [ ] 第一条\n- [ ] 第二条\n1. [ ] 第三条',
      );
      expect(
        MarkdownEditing.toggleChecklist(md, 2),
        '- 普通项\n- [ ] 第一条\n- [x] 第二条\n1. [x] 第三条',
      );
    });

    test('普通列表项不占号，序号越界返回 null', () {
      const md = '- [ ] 只有一条';
      expect(MarkdownEditing.toggleChecklist(md, 1), isNull);
    });

    test('保留缩进、列表标记和勾选后面的文字', () {
      const md = '  * [X] 嵌套项还要继续写';
      expect(MarkdownEditing.toggleChecklist(md, 0), '  * [ ] 嵌套项还要继续写');
    });
  });
}
