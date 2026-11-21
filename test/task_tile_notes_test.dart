// 任务卡片副标题的回归测试。
//
// 背景：用户反馈卡片第二行显示「昨天 / 今天」这类相对日期没有意义
// （首页整页就是那一天，全部待办页已按日期分组），
// 应该换成任务自己的备注，备注才是他写在任务里的上下文。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/widgets/task_tile.dart';

Task makeTask({
  String id = 't1',
  String title = '测试任务',
  String notes = '',
  DateTime? dueAt,
}) {
  final day = DateTime(2026, 11, 16);
  return Task(
    id: id,
    title: title,
    done: false,
    dueAt: dueAt ?? day,
    createdAt: day,
    updatedAt: day,
    sortOrder: 1,
    priority: 0,
    notes: notes,
    recurrence: '',
    deleted: false,
  );
}

void main() {
  Widget wrap(Widget child) {
    return MaterialApp(
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN')],
      locale: const Locale('zh', 'CN'),
      home: Scaffold(body: ListView(children: [child])),
    );
  }

  testWidgets('卡片第二行显示备注，不再显示「昨天 / 今天」', (tester) async {
    await tester.pumpWidget(
      wrap(
        TaskTile(
          task: makeTask(
            dueAt: DateTime(2026, 11, 15),
            notes: 'R2最后一个二进制日志271帧',
          ),
          onToggle: () {},
          onTap: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('R2最后一个二进制日志271帧'),
      findsOneWidget,
      reason: '备注应该显示在标题下面',
    );
    expect(find.text('昨天'), findsNothing, reason: '不该再显示相对日期');
    expect(find.text('今天'), findsNothing, reason: '不该再显示相对日期');
  });

  testWidgets('多行备注折成一行显示', (tester) async {
    await tester.pumpWidget(
      wrap(
        TaskTile(
          task: makeTask(notes: '第一行\n第二行'),
          onToggle: () {},
          onTap: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('第一行 第二行'), findsOneWidget);
  });

  testWidgets('没有备注时不显示日期占位', (tester) async {
    await tester.pumpWidget(
      wrap(
        TaskTile(
          task: makeTask(dueAt: DateTime(2026, 11, 15)),
          onToggle: () {},
          onTap: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('昨天'), findsNothing);
    expect(find.text('今天'), findsNothing);
  });
}
