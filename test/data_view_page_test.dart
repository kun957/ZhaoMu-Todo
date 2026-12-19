// 数据视图页的交互测试：日期筛选、快捷预设、原文切换。
//
// 这个页面的定位是「给用户看」，所以测试关心的是：
// 选了某一天，页面上真的只剩那天的内容；点「全部」，收集箱也会回来。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/day.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/settings/data_view_page.dart';
import 'package:todo/features/tasks/task_providers.dart';

Task _task({
  required String id,
  required String title,
  DateTime? dueAt,
  bool done = false,
  DateTime? completedAt,
  String? tag,
}) {
  final now = DateTime(2026, 11, 17, 10);
  return Task(
    id: id,
    title: title,
    notes: '',
    dueAt: dueAt,
    priority: 1,
    done: done,
    deleted: false,
    sortOrder: 1000,
    createdAt: now,
    updatedAt: now,
    completedAt: completedAt,
    recurrence: '',
    tag: tag,
  );
}

FocusSession _session({
  required String id,
  required DateTime startedAt,
  int seconds = 1500,
}) =>
    FocusSession(
      id: id,
      taskId: null,
      startedAt: startedAt,
      endedAt: startedAt.add(Duration(seconds: seconds)),
      durationSeconds: seconds,
      completed: true,
      deleted: false,
      updatedAt: startedAt,
    );

/// 今天有两条安排、收件箱一条、后天一条；今天有 1 个番茄。
List<Task> _tasks() {
  final today = startOfDay(DateTime.now());
  return [
    _task(id: 'today', title: '今天要做的事', dueAt: today),
    _task(id: 'todayDone', title: '今天做完的事', dueAt: today, done: true, completedAt: DateTime.now()),
    _task(id: 'inbox', title: '收集箱的事'),
    _task(id: 'later', title: '后天的事', dueAt: addDays(today, 2)),
  ];
}

List<FocusSession> _sessions() => [
      _session(id: 'f1', startedAt: DateTime.now()),
    ];

Future<void> _pumpPage(
  WidgetTester tester, {
  List<Task>? tasks,
  List<FocusSession>? sessions,
  List<String> tags = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dataViewTasksProvider
            .overrideWith((ref) => Stream.value(tasks ?? _tasks())),
        dataViewFocusProvider
            .overrideWith((ref) => Stream.value(sessions ?? _sessions())),
        effectiveTagOrderProvider.overrideWith((ref) => tags),
      ],
      child: MaterialApp(
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        home: const DataViewPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

String _stamp(DateTime day) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${day.year}-${two(day.month)}-${two(day.day)}';
}

void main() {
  testWidgets('默认展示今天：只有今天的任务，收集箱不出现', (tester) async {
    await _pumpPage(tester);

    expect(find.textContaining('今天要做的事'), findsOneWidget);
    expect(find.textContaining('今天做完的事'), findsOneWidget);
    expect(find.textContaining('收集箱的事'), findsNothing);
    expect(find.textContaining('后天的事'), findsNothing);
    // 顶部概览里有今天的番茄（1 个、25 分钟）
    expect(find.text('番茄数'), findsWidgets);
    expect(find.text('25 分钟'), findsWidgets);
  });

  testWidgets('点「全部」后收集箱和其他日期的任务都出现', (tester) async {
    await _pumpPage(tester);
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();

    expect(find.textContaining('今天要做的事'), findsOneWidget);
    expect(find.textContaining('收集箱的事'), findsOneWidget);
    expect(find.textContaining('后天的事'), findsOneWidget);
    expect(find.textContaining('全部数据'), findsWidgets);
  });

  testWidgets('向后翻一天后，今天的任务消失', (tester) async {
    await _pumpPage(tester);
    await tester.tap(find.byTooltip('下一段'));
    await tester.pumpAndSettle();

    expect(find.textContaining('今天要做的事'), findsNothing);
    final tomorrow = addDays(startOfDay(DateTime.now()), 1);
    expect(find.textContaining(_stamp(tomorrow)), findsWidgets);
  });

  testWidgets('切到原文能看到 Markdown 源码', (tester) async {
    await _pumpPage(tester);
    await tester.tap(find.text('原文'));
    await tester.pumpAndSettle();

    expect(find.textContaining('# 朝暮Todo 数据视图'), findsOneWidget);
    expect(find.text('预览'), findsOneWidget);
    // 原文用可选中的纯文本，不再有表格
    expect(find.byType(SelectableText), findsOneWidget);
  });

  testWidgets('关闭「已完成」后不再列出已完成任务', (tester) async {
    await _pumpPage(tester);
    expect(find.textContaining('今天做完的事'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, '已完成'));
    await tester.pumpAndSettle();
    expect(find.textContaining('今天做完的事'), findsNothing);
    // 未完成的还在
    expect(find.textContaining('今天要做的事'), findsOneWidget);
  });

  testWidgets('没有数据时给出友好提示而不是空白', (tester) async {
    await _pumpPage(tester, tasks: const [], sessions: const []);

    expect(find.textContaining('这段时间没有任务'), findsOneWidget);
    expect(find.textContaining('还没有专注记录'), findsOneWidget);
  });

  testWidgets('点标签只看该标签的任务，原文/导出也带着筛选', (tester) async {
    final today = startOfDay(DateTime.now());
    await _pumpPage(
      tester,
      tasks: [
        _task(id: 'w1', title: '工作待办', dueAt: today, tag: '工作'),
        _task(
          id: 'w2',
          title: '工作已完成',
          dueAt: today,
          done: true,
          completedAt: DateTime.now(),
          tag: '工作',
        ),
        _task(id: 'l1', title: '生活待办', dueAt: today, tag: '生活'),
        _task(id: 'u1', title: '没标签待办', dueAt: today),
      ],
      tags: const ['工作', '生活'],
    );

    // 默认看全部标签
    expect(find.textContaining('工作待办'), findsOneWidget);
    expect(find.textContaining('生活待办'), findsOneWidget);
    expect(find.textContaining('没标签待办'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, '工作'));
    await tester.pumpAndSettle();

    expect(find.textContaining('工作待办'), findsOneWidget);
    expect(find.textContaining('工作已完成'), findsOneWidget);
    expect(find.textContaining('生活待办'), findsNothing);
    expect(find.textContaining('没标签待办'), findsNothing);

    await tester.tap(find.text('原文'));
    await tester.pumpAndSettle();
    final source =
        tester.widget<SelectableText>(find.byType(SelectableText)).data!;
    expect(source, contains('标签：工作'));
    expect(source, contains('工作待办'));
    expect(source, isNot(contains('生活待办')));
    expect(source, isNot(contains('没标签待办')));
    expect(source, contains('| 已完成 | 1 |'));
  });

  testWidgets('点「未分类」只剩没标签的任务，可切回全部标签', (tester) async {
    final today = startOfDay(DateTime.now());
    await _pumpPage(
      tester,
      tasks: [
        _task(id: 'w1', title: '工作待办', dueAt: today, tag: '工作'),
        _task(id: 'l1', title: '生活待办', dueAt: today, tag: '生活'),
        _task(id: 'u1', title: '没标签待办', dueAt: today),
      ],
      tags: const ['生活', '工作'],
    );

    await tester.tap(find.widgetWithText(ChoiceChip, '未分类'));
    await tester.pumpAndSettle();

    expect(find.textContaining('没标签待办'), findsOneWidget);
    expect(find.textContaining('工作待办'), findsNothing);
    expect(find.textContaining('生活待办'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, '全部标签'));
    await tester.pumpAndSettle();
    expect(find.textContaining('工作待办'), findsOneWidget);
    expect(find.textContaining('生活待办'), findsOneWidget);
    expect(find.textContaining('没标签待办'), findsOneWidget);
  });
}
