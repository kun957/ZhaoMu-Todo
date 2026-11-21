// 已完成任务展示方式的回归测试。
//
// 背景：用户要求已完成的任务「不要折叠起来」，而是划掉变灰、放在列表最后。
// 这里盯住三件事：不出现折叠标题、完成项留在列表里且带删除线、完成项排在未完成之后。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/widgets/task_list_view.dart';

Task makeTask({
  required String id,
  required String title,
  required bool done,
  required double order,
}) {
  final day = DateTime(2026, 11, 17);
  return Task(
    id: id,
    title: title,
    done: done,
    dueAt: day,
    createdAt: day,
    updatedAt: day,
    completedAt: done ? day : null,
    sortOrder: order,
    priority: 0,
    notes: '',
    recurrence: '',
    deleted: false,
  );
}

void main() {
  testWidgets('已完成不折叠：留在列表里划掉，并排到最后', (tester) async {
    final tasks = [
      makeTask(id: 'a', title: '还没做的', done: false, order: 1000),
      makeTask(id: 'b', title: '已经做完的', done: true, order: 2000),
    ];

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          home: Scaffold(
            body: TaskListView(
              tasks: tasks,
              allowReorder: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('已完成 ·'), findsNothing,
        reason: '不该再有折叠起来的「已完成」分组标题');
    expect(find.byType(ExpansionTile), findsNothing, reason: '已完成不该折叠');

    final openFinder = find.text('还没做的');
    final doneFinder = find.text('已经做完的');
    expect(openFinder, findsOneWidget);
    expect(doneFinder, findsOneWidget, reason: '完成项要一直摆在列表里');

    final openStyle = tester.widget<Text>(openFinder).style;
    final doneStyle = tester.widget<Text>(doneFinder).style;
    expect(doneStyle?.decoration, TextDecoration.lineThrough, reason: '完成项要划掉');
    expect(openStyle?.decoration, isNot(TextDecoration.lineThrough));

    // 完成项排在未完成项下面
    expect(
      tester.getTopLeft(doneFinder).dy,
      greaterThan(tester.getTopLeft(openFinder).dy),
      reason: '完成项应该沉到最后',
    );
  });
}
