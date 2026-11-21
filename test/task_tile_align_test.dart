// 单行标题的垂直位置回归测试。
//
// 背景：卡片高度由勾选框撑开（约 50dp），标题只有一行时上下都留着空白。
// 用户反馈这种卡片里标题看着偏下，要求上下居中；这组用例把「标题行框的
// 中心 ≈ 卡片中心」钉住，防止以后调字号/内边距时又偏回去。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/widgets/task_tile.dart';

Task makeTask({
  String id = 't1',
  String title = '单行标题',
  String notes = '',
  String recurrence = '',
  bool done = false,
}) {
  final day = DateTime(2026, 11, 18);
  return Task(
    id: id,
    title: title,
    done: done,
    dueAt: day,
    createdAt: day,
    updatedAt: day,
    completedAt: done ? day : null,
    sortOrder: 1,
    priority: 0,
    notes: notes,
    recurrence: recurrence,
    deleted: false,
  );
}

void main() {
  Widget wrap(Widget child) {
    return MaterialApp(
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN')],
      locale: const Locale('zh', 'CN'),
      home: Scaffold(
        body: ListView(padding: const EdgeInsets.all(16), children: [child]),
      ),
    );
  }

  /// 卡片中心与标题行框中心的差（dp）。
  double titleCenterDelta(WidgetTester tester, String title) {
    final card = tester.getRect(find.byType(AnimatedContainer).first);
    final text = tester.getRect(find.text(title));
    return text.center.dy - card.center.dy;
  }

  testWidgets('只有一行标题时，标题在卡片里上下居中', (tester) async {
    await tester.pumpWidget(
      wrap(TaskTile(task: makeTask(), onToggle: () {}, onTap: () {})),
    );
    await tester.pumpAndSettle();

    expect(
      titleCenterDelta(tester, '单行标题').abs(),
      lessThan(0.6),
      reason: '单行标题的行框中心应该和卡片中心重合',
    );
  });

  testWidgets('有备注时标题在上、备注在下，整体仍居中', (tester) async {
    await tester.pumpWidget(
      wrap(
        TaskTile(
          task: makeTask(title: '带备注的标题', notes: '第二行的备注'),
          onToggle: () {},
          onTap: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final card = tester.getRect(find.byType(AnimatedContainer).first);
    final title = tester.getRect(find.text('带备注的标题'));
    final note = tester.getRect(find.text('第二行的备注'));

    expect(
      title.center.dy,
      lessThan(card.center.dy),
      reason: '标题应该在卡片上半部',
    );
    expect(
      note.center.dy,
      greaterThan(card.center.dy),
      reason: '备注应该在卡片下半部',
    );
    // 标题+备注这一整块的中心仍然贴着卡片中心，且没有因为单行居中而上移
    final blockCenter = (title.top + note.bottom) / 2;
    expect((blockCenter - card.center.dy).abs(), lessThan(2.0));
  });

  testWidgets('单行完成态标题同样居中', (tester) async {
    await tester.pumpWidget(
      wrap(
        TaskTile(
          task: makeTask(title: '做完的一条', done: true),
          onToggle: () {},
          onTap: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(titleCenterDelta(tester, '做完的一条').abs(), lessThan(0.6));
  });

  testWidgets('有重复标记（第二行是图标）时不套用单行居中', (tester) async {
    await tester.pumpWidget(
      wrap(
        TaskTile(
          task: makeTask(title: '每天重复的一条', recurrence: 'daily'),
          onToggle: () {},
          onTap: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      titleCenterDelta(tester, '每天重复的一条'),
      lessThan(0),
      reason: '有第二行时标题应偏上，不能当成单行居中',
    );
  });
}
