// Markdown 渲染（数据视图）的测试。
//
// 定位要守住：.md 是给人看的视图，.json 才是迁移/恢复数据的唯一载体。
// 所以这里测「渲染出来对不对、日期筛选准不准」，不测「能不能从 .md 还原」。
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/backup_service.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/markdown_renderer.dart';

AppDatabase openMemoryDatabase() =>
    AppDatabase.forTesting(NativeDatabase.memory());

Task makeTask({
  required String id,
  String title = '测试任务',
  String notes = '',
  String? noteMarkdown,
  String? tag,
  DateTime? dueAt,
  bool done = false,
  bool deleted = false,
  int priority = 1,
  String recurrence = '',
  double sortOrder = 1000,
  DateTime? createdAt,
  DateTime? updatedAt,
  DateTime? completedAt,
}) {
  final created = createdAt ?? DateTime(2026, 11, 10, 9, 0);
  return Task(
    id: id,
    title: title,
    notes: notes,
    noteMarkdown: noteMarkdown,
    tag: tag,
    dueAt: dueAt,
    priority: priority,
    done: done,
    deleted: deleted,
    sortOrder: sortOrder,
    createdAt: created,
    updatedAt: updatedAt ?? created,
    completedAt: completedAt,
    recurrence: recurrence,
  );
}

void main() {
  group('任务清单渲染', () {
    test('按日期分组，同一天内按手动顺序排', () {
      final tasks = [
        makeTask(
          id: 'a',
          title: '第二天的事',
          dueAt: DateTime(2026, 11, 18),
          sortOrder: 1000,
        ),
        makeTask(
          id: 'b',
          title: '第一天B',
          dueAt: DateTime(2026, 11, 17),
          sortOrder: 2000,
        ),
        makeTask(
          id: 'c',
          title: '第一天A',
          dueAt: DateTime(2026, 11, 17),
          sortOrder: 1000,
        ),
      ];

      final md = renderTasksMarkdown(
        tasks,
        now: DateTime(2026, 11, 17, 10, 0),
      );

      expect(md, contains('# 任务清单'));
      // 每个日期直接是二级标题，不再套「按日期安排」中间层
      expect(md, isNot(contains('按日期安排')));
      expect(md, contains('## 2026-11-17 周二 · 今天'));
      expect(md, contains('## 2026-11-18 周三 · 明天'));

      // 同一天内 sortOrder 小的在前
      final idxA = md.indexOf('第一天A');
      final idxB = md.indexOf('第一天B');
      expect(idxA, greaterThan(0));
      expect(idxB, greaterThan(idxA));

      // 17 日整体在 18 日之前
      expect(md.indexOf('2026-11-17'), lessThan(md.indexOf('2026-11-18')));
    });

    test('未安排日期的进入收集箱', () {
      final md = renderTasksMarkdown(
        [makeTask(id: 'x', title: '想法', dueAt: null)],
        now: DateTime(2026, 11, 17),
      );
      expect(md, contains('## 收集箱'));
      expect(md, contains('- [ ] 想法'));
    });

    test('优先级与重复规则以人类可读形式展示', () {
      final md = renderTasksMarkdown(
        [
          makeTask(
            id: 'p',
            title: '写周报',
            priority: 2,
            recurrence: 'weekly:1,3',
            dueAt: DateTime(2026, 11, 17),
          ),
        ],
        now: DateTime(2026, 11, 17),
      );
      expect(md, contains('优先级 高'));
      expect(md, contains('重复：每周一、三'));
    });

    test('默认不输出已完成任务，开启后输出并带完成日期', () {
      final tasks = [
        makeTask(id: 'o', title: '待办', dueAt: DateTime(2026, 11, 17)),
        makeTask(
          id: 'd',
          title: '做完的',
          done: true,
          completedAt: DateTime(2026, 11, 16, 18, 30),
        ),
      ];

      final withoutDone = renderTasksMarkdown(
        tasks,
        now: DateTime(2026, 11, 17),
      );
      expect(withoutDone, isNot(contains('做完的')));

      final withDone = renderTasksMarkdown(
        tasks,
        includeCompleted: true,
        now: DateTime(2026, 11, 17),
      );
      expect(withDone, contains('## 已完成'));
      // 完成日期升为分组标题，条目里只留时刻
      expect(withDone, contains('### 2026-11-16 周一 · 昨天'));
      expect(withDone, contains('- [x] 做完的 · 18:30'));
      expect(withDone, isNot(contains('完成于 2026-11-16')));
    });

    test('已完成按完成日分天，日期倒序、同天按时刻倒序', () {
      final tasks = [
        makeTask(
          id: 'a',
          title: '19号上午',
          done: true,
          completedAt: DateTime(2026, 11, 19, 9, 5),
        ),
        makeTask(
          id: 'b',
          title: '19号傍晚',
          done: true,
          completedAt: DateTime(2026, 11, 19, 18, 40),
        ),
        makeTask(
          id: 'c',
          title: '17号的事',
          done: true,
          completedAt: DateTime(2026, 11, 17, 12, 0),
        ),
      ];

      final md = renderTasksMarkdown(
        tasks,
        includeCompleted: true,
        now: DateTime(2026, 11, 20, 10),
      );

      expect(md, contains('### 2026-11-19 周四'));
      expect(md, contains('### 2026-11-17 周二'));
      // 新的一天整体在前
      expect(
        md.indexOf('### 2026-11-19'),
        lessThan(md.indexOf('### 2026-11-17')),
      );
      // 同一天里越晚完成的越靠前
      expect(md.indexOf('19号傍晚'), lessThan(md.indexOf('19号上午')));
      // 每组只出现一次日期，不会每条都重复「完成于」
      expect(RegExp('2026-11-19').allMatches(md).length, 1);
    });

    test('已完成但没有完成时间时单独归一组', () {
      final md = renderTasksMarkdown(
        [
          makeTask(
            id: 'x',
            title: '时间丢了',
            done: true,
            completedAt: null,
          ),
          makeTask(
            id: 'y',
            title: '有时间的',
            done: true,
            completedAt: DateTime(2026, 11, 18, 8),
          ),
        ],
        includeCompleted: true,
        now: DateTime(2026, 11, 20),
      );
      expect(md, contains('### 未记录完成时间'));
      expect(md, contains('- [x] 时间丢了'));
      expect(
        md.indexOf('- [x] 有时间的'),
        lessThan(md.indexOf('### 未记录完成时间')),
      );
    });

    test('软删除的任务不出现在 Markdown 里', () {
      final md = renderTasksMarkdown(
        [
          makeTask(id: 'gone', title: '已删除的', deleted: true),
          makeTask(id: 'live', title: '还在的'),
        ],
        now: DateTime(2026, 11, 17),
      );
      expect(md, isNot(contains('已删除的')));
      expect(md, contains('还在的'));
    });

    test('逾期任务标注天数，标题里的方括号被转义', () {
      final md = renderTasksMarkdown(
        [
          makeTask(
            id: 'od',
            title: '交 [周报]',
            dueAt: DateTime(2026, 11, 14),
          ),
        ],
        now: DateTime(2026, 11, 17),
      );
      expect(md, contains('逾期 3 天'));
      // 不转义的话 [周报] 会被当成链接文本
      expect(md, contains(r'交 \[周报\]'));
    });

    test('没有任何任务时给出友好提示', () {
      final md = renderTasksMarkdown(const [], now: DateTime(2026, 11, 17));
      expect(md, contains('还没有任何任务'));
    });
  });

  group('专注记录渲染', () {
    FocusSession session({
      required String id,
      required DateTime startedAt,
      int seconds = 1500,
      bool completed = true,
      bool deleted = false,
    }) =>
        FocusSession(
          id: id,
          taskId: null,
          startedAt: startedAt,
          endedAt: startedAt.add(Duration(seconds: seconds)),
          durationSeconds: seconds,
          completed: completed,
          deleted: deleted,
          updatedAt: startedAt,
        );

    test('汇总总时长与单日最长', () {
      final md = renderFocusMarkdown(
        [
          session(id: '1', startedAt: DateTime(2026, 11, 16, 9)),
          session(id: '2', startedAt: DateTime(2026, 11, 16, 10)),
          session(id: '3', startedAt: DateTime(2026, 11, 17, 9)),
        ],
        now: DateTime(2026, 11, 17, 12),
      );

      expect(md, contains('| 总番茄数 | 3 个 |'));
      expect(md, contains('| 总专注时长 | 1 小时 15 分钟 |'));
      expect(md, contains('| 有记录的天数 | 2 天 |'));
      // 16 号 2 个番茄最长
      expect(md, contains('| 单日最长 | 2026-11-16（50 分钟） |'));
    });

    test('每日明细按日期倒序', () {
      final md = renderFocusMarkdown(
        [
          session(id: '1', startedAt: DateTime(2026, 11, 16, 9)),
          session(id: '3', startedAt: DateTime(2026, 11, 17, 9)),
        ],
        now: DateTime(2026, 11, 17, 12),
      );
      expect(md.indexOf('2026-11-17'), lessThan(md.indexOf('2026-11-16')));
    });

    test('逐条明细默认不输出，开启后输出起止时间', () {
      final sessions = [
        session(id: '1', startedAt: DateTime(2026, 11, 17, 9, 30)),
      ];

      final brief = renderFocusMarkdown(
        sessions,
        now: DateTime(2026, 11, 17, 12),
      );
      expect(brief, isNot(contains('## 全部记录')));

      final detailed = renderFocusMarkdown(
        sessions,
        includeSessions: true,
        now: DateTime(2026, 11, 17, 12),
      );
      expect(detailed, contains('## 全部记录'));
      expect(detailed, contains('| 2026-11-17 09:30 | 2026-11-17 09:55 |'));
    });

    test('空记录给出友好提示', () {
      final md = renderFocusMarkdown(const [], now: DateTime(2026, 11, 17));
      expect(md, contains('还没有专注记录'));
    });
  });

  group('完整文档', () {
    test('总览统计正确，子章节从二级标题起', () {
      final tasks = [
        makeTask(id: 'a', title: '今天的', dueAt: DateTime(2026, 11, 17)),
        makeTask(id: 'b', title: '逾期的', dueAt: DateTime(2026, 11, 15)),
        makeTask(id: 'c', title: '收集箱的'),
        makeTask(
          id: 'd',
          title: '完成的',
          done: true,
          completedAt: DateTime(2026, 11, 16),
        ),
      ];
      final sessions = [
        FocusSession(
          id: 'f',
          taskId: null,
          startedAt: DateTime(2026, 11, 17, 9),
          endedAt: DateTime(2026, 11, 17, 9, 25),
          durationSeconds: 1500,
          completed: true,
          deleted: false,
          updatedAt: DateTime(2026, 11, 17, 9),
        ),
      ];

      final md = renderDataMarkdown(
        tasks,
        sessions,
        now: DateTime(2026, 11, 17, 15),
      );

      expect(md, startsWith('# 朝暮Todo 数据视图'));
      expect(md, contains('| 待办（未完成） | 3 |'));
      expect(md, contains('| 已完成 | 1 |'));
      expect(md, contains('| 收集箱 | 1 |'));
      expect(md, contains('| 逾期 | 1 |'));
      expect(md, contains('| 番茄数 | 1 |'));
      expect(md, contains('| 专注时长 | 25 分钟 |'));

      // 子章节是二级标题，整篇只有总览一个一级标题
      expect(md, contains('## 任务清单'));
      expect(md, contains('## 专注记录'));
      final h1Count = md
          .split('\n')
          .where((l) => l.startsWith('# ') && !l.startsWith('## '))
          .length;
      expect(h1Count, 1);
    });

    test('默认把已完成任务也列出来（数据视图是给人看的）', () {
      final md = renderDataMarkdown(
        [
          makeTask(id: 'a', title: '今天的', dueAt: DateTime(2026, 11, 17)),
          makeTask(
            id: 'b',
            title: '做完的',
            done: true,
            completedAt: DateTime(2026, 11, 17, 10),
          ),
        ],
        const [],
        now: DateTime(2026, 11, 17, 15),
      );
      expect(md, contains('## 已完成'));
      expect(md, contains('做完的'));
    });

    test('App 预览可以省掉文档标题和生成时间，导出仍带', () {
      List<Task> tasks() => [
            makeTask(id: 'a', title: '今天的', dueAt: DateTime(2026, 11, 17)),
          ];

      final preview = renderDataMarkdown(
        tasks(),
        const [],
        showHeader: false,
        now: DateTime(2026, 11, 17, 15),
      );
      expect(preview, isNot(contains('# 朝暮Todo 数据视图')));
      expect(preview, isNot(contains('生成于')));
      expect(preview, startsWith('| 项目 | 数量 |'));

      final exported = renderDataMarkdown(
        tasks(),
        const [],
        now: DateTime(2026, 11, 17, 15),
      );
      expect(exported, startsWith('# 朝暮Todo 数据视图'));
    });
  });

  group('标签筛选', () {
    List<Task> sampleTasks() => [
          makeTask(
            id: 'w1',
            title: '工作未完成',
            dueAt: DateTime(2026, 11, 17),
            tag: '工作',
          ),
          makeTask(
            id: 'w2',
            title: '工作已完成',
            done: true,
            completedAt: DateTime(2026, 11, 17, 10),
            tag: '工作',
          ),
          makeTask(
            id: 'l1',
            title: '生活的事',
            dueAt: DateTime(2026, 11, 17),
            tag: '生活',
          ),
          makeTask(
            id: 'u1',
            title: '没标签的事',
            dueAt: DateTime(2026, 11, 17),
          ),
          makeTask(id: 'u2', title: '收集箱没标签'),
        ];

    FocusSession session(String id, String? taskId, DateTime start) =>
        FocusSession(
          id: id,
          taskId: taskId,
          startedAt: start,
          endedAt: start.add(const Duration(seconds: 1500)),
          durationSeconds: 1500,
          completed: true,
          deleted: false,
          updatedAt: start,
        );

    test('只看某个标签：任务和总览统计都只剩这个标签', () {
      final md = renderDataMarkdown(
        sampleTasks(),
        const [],
        tagFilter: const MarkdownTagFilter.tag('工作'),
        now: DateTime(2026, 11, 17, 15),
      );

      expect(md, contains('工作未完成'));
      expect(md, contains('工作已完成'));
      expect(md, isNot(contains('生活的事')));
      expect(md, isNot(contains('没标签的事')));
      expect(md, contains('| 待办（未完成） | 1 |'));
      expect(md, contains('| 已完成 | 1 |'));
      expect(md, contains('| 收集箱 | 0 |'));
      expect(md, contains('标签：工作'));
    });

    test('只看未分类：只剩没设标签的任务', () {
      final md = renderDataMarkdown(
        sampleTasks(),
        const [],
        tagFilter: const MarkdownTagFilter.untagged(),
        now: DateTime(2026, 11, 17, 15),
      );

      expect(md, contains('没标签的事'));
      expect(md, contains('收集箱没标签'));
      expect(md, isNot(contains('工作未完成')));
      expect(md, isNot(contains('生活的事')));
      expect(md, contains('未分类'));
    });

    test('专注记录跟着所关联任务的标签走', () {
      final sessions = [
        session('w', 'w1', DateTime(2026, 11, 17, 9)),
        session('l', 'l1', DateTime(2026, 11, 17, 10)),
        session('free', null, DateTime(2026, 11, 17, 11)),
      ];

      final work = renderDataMarkdown(
        sampleTasks(),
        sessions,
        tagFilter: const MarkdownTagFilter.tag('工作'),
        now: DateTime(2026, 11, 17, 15),
      );
      expect(work, contains('| 番茄数 | 1 |'));
      expect(work, contains('| 专注时长 | 25 分钟 |'));

      final life = renderDataMarkdown(
        sampleTasks(),
        sessions,
        tagFilter: const MarkdownTagFilter.tag('生活'),
        now: DateTime(2026, 11, 17, 15),
      );
      expect(life, contains('| 番茄数 | 1 |'));

      final none = renderDataMarkdown(
        sampleTasks(),
        sessions,
        tagFilter: const MarkdownTagFilter.untagged(),
        now: DateTime(2026, 11, 17, 15),
      );
      expect(none, contains('| 番茄数 | 0 |'));
      expect(none, contains('还没有专注记录'));
    });

    test('标签筛选和日期范围同时生效', () {
      final tasks = [
        makeTask(
          id: 'a',
          title: '十七号工作',
          dueAt: DateTime(2026, 11, 17),
          tag: '工作',
        ),
        makeTask(
          id: 'b',
          title: '十八号工作',
          dueAt: DateTime(2026, 11, 18),
          tag: '工作',
        ),
        makeTask(
          id: 'c',
          title: '十七号生活',
          dueAt: DateTime(2026, 11, 17),
          tag: '生活',
        ),
      ];

      final md = renderDataMarkdown(
        tasks,
        const [],
        range: MarkdownRange.day(DateTime(2026, 11, 17)),
        tagFilter: const MarkdownTagFilter.tag('工作'),
        now: DateTime(2026, 11, 17, 15),
      );

      expect(md, contains('十七号工作'));
      expect(md, isNot(contains('十八号工作')));
      expect(md, isNot(contains('十七号生活')));
      expect(md, contains('标签：工作'));
    });

    test('默认全部标签时不加筛选说明', () {
      final md = renderDataMarkdown(
        sampleTasks(),
        const [],
        now: DateTime(2026, 11, 17, 15),
      );

      expect(md, contains('> 全部数据 · 生成于'));
      expect(md, isNot(contains('全部数据 · 标签')));
    });
  });

  group('日期范围', () {
    List<Task> sampleTasks() => [
          makeTask(id: '16', title: '十六号的事', dueAt: DateTime(2026, 11, 16)),
          makeTask(id: '17', title: '十七号的事', dueAt: DateTime(2026, 11, 17)),
          makeTask(id: '18', title: '十八号的事', dueAt: DateTime(2026, 11, 18)),
          makeTask(
              id: 'done17',
              title: '十七号完成的',
              done: true,
              completedAt: DateTime(2026, 11, 17, 12)),
          makeTask(id: 'inbox', title: '收集箱的事'),
        ];

    FocusSession session(String id, DateTime start, {int seconds = 1500}) =>
        FocusSession(
          id: id,
          taskId: null,
          startedAt: start,
          endedAt: start.add(Duration(seconds: seconds)),
          durationSeconds: seconds,
          completed: true,
          deleted: false,
          updatedAt: start,
        );

    test('指定单天只展示那天的任务与专注', () {
      final md = renderDataMarkdown(
        sampleTasks(),
        [
          session('f16', DateTime(2026, 11, 16, 9)),
          session('f17', DateTime(2026, 11, 17, 9)),
        ],
        range: MarkdownRange.day(DateTime(2026, 11, 17, 8)),
        now: DateTime(2026, 11, 17, 20),
      );

      expect(md, contains('十七号的事'));
      expect(md, contains('十七号完成的'), reason: '当天完成的任务也要出现');
      expect(md, isNot(contains('十六号的事')));
      expect(md, isNot(contains('十八号的事')));
      expect(md, isNot(contains('收集箱的事')), reason: '收集箱不属于任何一天');
      expect(md, contains('| 番茄数 | 1 |'));
      expect(md, contains('| 专注时长 | 25 分钟 |'));
      expect(md, contains('2026-11-17 周二'));
    });

    test('日期区间包含首尾两端', () {
      final md = renderDataMarkdown(
        sampleTasks(),
        const [],
        range: MarkdownRange(
          from: DateTime(2026, 11, 16),
          to: DateTime(2026, 11, 17),
        ),
        now: DateTime(2026, 11, 19),
      );

      expect(md, contains('十六号的事'));
      expect(md, contains('十七号的事'));
      expect(md, isNot(contains('十八号的事')));
      expect(md, contains('2026-11-16 ~ 2026-11-17'));
    });

    test('全部范围会带上收集箱', () {
      final md = renderDataMarkdown(
        sampleTasks(),
        const [],
        now: DateTime(2026, 11, 19),
      );
      expect(md, contains('收集箱的事'));
      expect(md, contains('## 收集箱（未安排日期）'));
      expect(md, contains('全部数据'));
    });

    test('这段时间没有任务时给出友好提示', () {
      final md = renderDataMarkdown(
        sampleTasks(),
        const [],
        range: MarkdownRange.day(DateTime(2026, 12, 1)),
        now: DateTime(2026, 12, 2),
      );
      expect(md, contains('这段时间没有任务'));
    });

    test('MarkdownRange.contains 按自然日比较', () {
      final range = MarkdownRange.day(DateTime(2026, 11, 17, 8, 30));
      expect(range.contains(DateTime(2026, 11, 17, 23, 59)), isTrue);
      expect(range.contains(DateTime(2026, 11, 16, 23, 59)), isFalse);
      expect(range.contains(null), isFalse);
      expect(const MarkdownRange.all().contains(null), isTrue);
      expect(range.isSingleDay, isTrue);
      expect(range.label, '2026-11-17 周二');
    });
  });

  group('备份文件名', () {
    test('备份文件名带时间戳', () {
      final now = DateTime(2026, 11, 17, 15, 3, 12);
      expect(
          BackupService.backupBaseName(now), 'qingdan-backup-20261117-150312');
      expect(BackupService.suggestedFileName(now),
          'qingdan-backup-20261117-150312.json');
    });
  });

  group('导入只认 json', () {
    late AppDatabase db;
    late BackupService service;

    setUp(() {
      db = openMemoryDatabase();
      service = BackupService(db);
    });

    tearDown(() async {
      await db.close();
    });

    test('选中 .json 时原样返回内容', () async {
      const json = '{"app":"朝暮Todo"}';
      final resolved = await service.resolveImportContent(
        'backup.json',
        json,
      );
      expect(resolved, json);
    });

    test('选中 .md 时直接说明它不能用来恢复', () async {
      expect(
        () => service.resolveImportContent(
          'qingdan-view-20261117.md',
          '# 朝暮Todo 数据视图',
        ),
        throwsA(
          isA<BackupException>().having(
            (e) => e.message,
            'message',
            allOf(contains('.json'), contains('.md')),
          ),
        ),
      );
    });
  });

  group('端到端：数据视图与备份互不影响', () {
    test('渲染数据视图不改动数据，json 仍能完整还原', () async {
      final db = openMemoryDatabase();
      addTearDown(db.close);
      final service = BackupService(db);

      await db.into(db.tasks).insert(
            makeTask(
              id: 't1',
              title: '写周报',
              dueAt: DateTime(2026, 11, 18),
              priority: 2,
            ),
          );
      await db.into(db.focusSessions).insert(
            FocusSessionsCompanion.insert(
              id: 'f1',
              startedAt: DateTime(2026, 11, 17, 9),
              endedAt: DateTime(2026, 11, 17, 9, 25),
              durationSeconds: 1500,
              updatedAt: DateTime(2026, 11, 17, 9, 25),
            ),
          );

      final tasks = await db.select(db.tasks).get();
      final sessions = await db.select(db.focusSessions).get();
      final markdown = renderDataMarkdown(
        tasks,
        sessions,
        includeSessions: true,
        now: DateTime(2026, 11, 17, 15),
      );
      expect(markdown, contains('写周报'));
      expect(markdown, contains('优先级 高'));
      expect(markdown, contains('## 全部记录'));

      // json 依旧可完整还原
      final json = await service.buildContent();
      await db.delete(db.tasks).go();
      await db.delete(db.focusSessions).go();
      final result = await service.importContent(json, overwrite: true);
      expect(result.taskCount, 1);
      expect(result.sessionCount, 1);

      final restored = await db.select(db.tasks).getSingle();
      expect(restored.id, 't1');
      expect(restored.priority, 2);
      expect(restored.dueAt, DateTime(2026, 11, 18));

      // 还原后的数据再渲染，内容一致
      final again = renderDataMarkdown(
        await db.select(db.tasks).get(),
        await db.select(db.focusSessions).get(),
        now: DateTime(2026, 11, 17, 15),
      );
      expect(again, contains('写周报'));
    });
  });

  group('单条笔记导出', () {
    test('标题、元信息和正文都在，正文原样保留', () {
      final task = makeTask(
        id: 'n1',
        title: '修登录闪退',
        noteMarkdown: '## 现象\n\n- [ ] 抓 log\n\n![截图](attachments/a.jpg)',
        dueAt: DateTime(2026, 12, 4),
        priority: 2,
      );

      final md = renderTaskNoteMarkdown(
        task,
        now: DateTime(2026, 12, 4, 16, 5),
      );

      expect(md, startsWith('# 修登录闪退\n'));
      expect(md, contains('安排 2026-12-04'));
      expect(md, contains('优先级 高'));
      expect(md, contains('未完成'));
      expect(md, contains('导出于 2026-12-04 16:05'));
      // 正文一个字都不改：标题层级、清单、图片引用都留着
      expect(md, contains('## 现象'));
      expect(md, contains('- [ ] 抓 log'));
      expect(md, contains('![截图](attachments/a.jpg)'));
    });

    test('已完成的笔记带上完成日期', () {
      final task = makeTask(
        id: 'n2',
        title: '归档',
        done: true,
        completedAt: DateTime(2026, 12, 3),
        noteMarkdown: '收尾',
      );

      final md = renderTaskNoteMarkdown(
        task,
        now: DateTime(2026, 12, 4, 9),
      );

      expect(md, contains('已完成'));
      expect(md, contains('完成于 2026-12-03'));
    });

    test('还没写笔记时只导出标题和元信息，不留空白正文', () {
      final task = makeTask(id: 'n3', title: '空笔记');
      final md = renderTaskNoteMarkdown(
        task,
        now: DateTime(2026, 12, 4, 9),
      );
      expect(md, contains('# 空笔记'));
      expect(md.endsWith('\n'), isTrue);
      // 标题 → 空行 → 引用行，后面不再多出空段落
      expect(md.trimRight().split('\n').last, contains('导出于'));
    });

    test('传进来的未保存内容优先于任务里存的那份', () {
      final task = makeTask(
        id: 'n4',
        title: '草稿',
        noteMarkdown: '旧内容',
      );
      final md = renderTaskNoteMarkdown(
        task,
        markdown: '刚写的新内容',
        now: DateTime(2026, 12, 4, 9),
      );
      expect(md, contains('刚写的新内容'));
      expect(md, isNot(contains('旧内容')));
    });
  });
}
