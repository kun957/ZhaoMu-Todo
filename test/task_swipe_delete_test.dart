// 左滑删除的交互回归测试。
//
// 背景：用户反馈删除必须先点进编辑面板才能点「删除」，
// 现在要求直接左滑露出删除按钮。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/widgets/task_tile.dart';

/// 构造一条测试任务
Task makeTask({String id = 't1', String title = '测试任务', bool done = false}) {
  return Task(
    id: id,
    title: title,
    done: done,
    dueAt: DateTime(2026, 11, 16),
    createdAt: DateTime(2026, 11, 16),
    updatedAt: DateTime(2026, 11, 16),
    sortOrder: 1,
    priority: 0,
    notes: '',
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

  testWidgets('传了 onDelete 时，左滑露出删除按钮并能点删除', (tester) async {
    var deleted = false;
    await tester.pumpWidget(
      wrap(
        TaskTile(
          task: makeTask(),
          onToggle: () {},
          onTap: () {},
          onDelete: () => deleted = true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 初始：删除按钮不可见
    expect(find.text('删除'), findsNothing, reason: '未滑动时不该显示删除按钮');

    // 左滑
    await tester.drag(find.text('测试任务'), const Offset(-120, 0));
    await tester.pumpAndSettle();

    expect(find.text('删除'), findsOneWidget, reason: '左滑后应该露出删除按钮');
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);

    // 点删除
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    expect(deleted, isTrue, reason: '点击删除按钮应该触发 onDelete');
  });

  testWidgets('只滑一点点会弹回，不露出删除按钮', (tester) async {
    await tester.pumpWidget(
      wrap(
        TaskTile(
          task: makeTask(),
          onToggle: () {},
          onTap: () {},
          onDelete: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 轻微左滑（不到一半阈值），松手应回弹
    await tester.drag(find.text('测试任务'), const Offset(-20, 0));
    await tester.pumpAndSettle();

    expect(find.text('删除'), findsNothing, reason: '未超过阈值应该回弹收起');
  });

  testWidgets('没传 onDelete 时不支持左滑', (tester) async {
    await tester.pumpWidget(
      wrap(
        TaskTile(
          task: makeTask(),
          onToggle: () {},
          onTap: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.text('测试任务'), const Offset(-120, 0));
    await tester.pumpAndSettle();

    expect(find.text('删除'), findsNothing, reason: '没给 onDelete 就不该出现删除区');
  });

  testWidgets('展开后点卡片可收起', (tester) async {
    await tester.pumpWidget(
      wrap(
        TaskTile(
          task: makeTask(),
          onToggle: () {},
          onTap: () {},
          onDelete: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.text('测试任务'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.text('删除'), findsOneWidget);

    // 展开后有透明遮罩盖住卡片，点在卡片上实际命中的是遮罩 —— 正是「先收起」的设计。
    // 这里显式点遮罩区域（跳过被遮罩的 Text），避免测试框架的命中告警。
    await tester.tap(find.text('测试任务'), warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(find.text('删除'), findsNothing, reason: '点卡片应该收起删除区');
  });

  // 回归：已完成条目左滑时整条发粉、删除按钮旁边多出一块红色。
  // 两个成因各自钉一条断言：卡片底色是半透明的（红色透上来）、
  // 红色底衬铺满了整条剩余宽度（大色块藏在卡片底下）。
  testWidgets('已完成的条目左滑：红色只铺在让出来的那块，不会透到卡片底下', (tester) async {
    await tester.pumpWidget(
      wrap(
        TaskTile(
          task: makeTask(done: true),
          onToggle: () {},
          onTap: () {},
          onDelete: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 已完成卡片的底色必须是不透明色：45% 的灰要预先合成到页面底色上，
    // 否则左滑时压在卡片下面的红色会透上来，把整条染成粉色。
    final card = tester.widget<AnimatedContainer>(
      find
          .ancestor(
            of: find.text('测试任务'),
            matching: find.byType(AnimatedContainer),
          )
          .first,
    );
    final cardColor = (card.decoration! as BoxDecoration).color!;
    expect(cardColor.a, 1.0, reason: '已完成卡片的底色不透明，红色才不会透上来');

    await tester.drag(find.text('测试任务'), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(find.text('删除'), findsOneWidget);

    // 底衬宽度 = 卡片让出来的距离（删除区 88dp）+ 1dp 压边挡接缝 + 一个卡片圆角，
    // 多出来那个圆角是为了让红色填住卡片右侧圆弧外面的缺口（否则接缝是一条直线 + 两个三角缺口）。
    // 写成 left: revealed - 1 的话宽度会变成整条剩余宽度，红色大面积藏进卡片底下。
    final backing = tester.getSize(
      find.byKey(const ValueKey('task-delete-backing')),
    );
    expect(
      backing.width,
      lessThanOrEqualTo(105),
      reason: '红色底衬只该占露出来的那一块 + 一个圆角，不该铺到卡片底下',
    );
  });
}
