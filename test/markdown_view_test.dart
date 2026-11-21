// Markdown 预览渲染器的 widget 测试。
//
// 数据视图是给用户「看」的：标题、任务勾选、表格都要真的画出来，
// 而不是把 Markdown 源码原样丢进 Text。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/features/settings/widgets/markdown_view.dart';

const String _sample = '''
# 朝暮Todo 数据视图

> 2026-11-17 周二 · 生成于 2026-11-19 12:30

| 项目 | 数量 |
| --- | ---: |
| 待办（未完成） | 2 |
| 已完成 | 1 |

## 任务清单

- [ ] 写周报 · 优先级 高
- [x] 已经做完的
- 普通列表项

---
''';

Future<void> _pump(WidgetTester tester, String markdown) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN')],
      locale: const Locale('zh', 'CN'),
      home: Scaffold(
        body: SingleChildScrollView(
          child: MarkdownView(markdown: markdown),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('标题、引用、表格、任务列表都渲染成对应组件', (tester) async {
    await _pump(tester, _sample);

    expect(find.textContaining('朝暮Todo 数据视图'), findsOneWidget);
    expect(find.textContaining('生成于 2026-11-19 12:30'), findsOneWidget);
    expect(find.textContaining('任务清单'), findsOneWidget);

    // 表格转成了真正的 Table，而不是一堆竖线文本
    expect(find.byType(Table), findsOneWidget);
    expect(find.text('待办（未完成）'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);

    // 任务勾选状态用图标表示
    expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);
    expect(find.byIcon(Icons.check_box), findsOneWidget);
    expect(find.textContaining('写周报 · 优先级 高'), findsOneWidget);

    // 普通列表项没有勾选框
    expect(find.textContaining('普通列表项'), findsOneWidget);
    expect(find.byType(Divider), findsWidgets);
  });

  testWidgets('行内粗体与转义的方括号不残留 Markdown 语法', (tester) async {
    await _pump(
      tester,
      '# 标题\n\n- [ ] **重要**的交 \\[周报\\]\n',
    );

    final text = tester.widget<Text>(
      find.textContaining('重要的交').first,
    );
    final plain = text.textSpan?.toPlainText() ?? text.data ?? '';
    expect(plain, contains('重要的交 [周报]'));
    expect(plain, isNot(contains('**')));
    expect(plain, isNot(contains(r'\[周报\]')));
  });

  testWidgets('空文档不会抛异常', (tester) async {
    await _pump(tester, '');
    expect(find.byType(MarkdownView), findsOneWidget);
  });
}
