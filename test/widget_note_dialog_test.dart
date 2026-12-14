import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/features/tasks/widget_note_dialog.dart';
import 'package:todo/features/tasks/widgets/note_source_editor.dart';
import 'package:todo/features/tasks/widgets/note_view.dart';

void main() {
  final results = <String?>[];
  Future<void> open(WidgetTester tester, String text) async {
    results.clear();
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
        home: WidgetNoteDialog(
      initialText: text,
      directory: Directory.systemTemp,
      cache: Directory.systemTemp,
      onClose: (result) async {
        results.add(result);
      },
    )));
    await tester.pumpAndSettle();
  }

  testWidgets('桌面笔记可在窄屏用工具栏排版、预览并返回原文', (tester) async {
    await open(tester, '');
    expect(find.byType(NoteSourceEditor), findsOneWidget);
    expect(find.byType(NoteFormatToolbar), findsOneWidget);
    await tester.enterText(find.byType(TextField), '会议');
    await tester.tap(find.byTooltip('标题'));
    await tester.pump();
    await tester.tap(find.text('预览'));
    await tester.pumpAndSettle();
    expect(tester.widget<NoteView>(find.byType(NoteView)).source, '## 会议');
    await tester.tap(find.text('完成'));
    await tester.pump();
    expect(results, ['## 会议']);
  });

  testWidgets('插图提供相册和拍照，取消选择不会改掉笔记', (tester) async {
    await open(tester, '**计划**');
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add_photo_alternate_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('拍照'), findsOneWidget);
    expect(find.text('从相册选择'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pump();
    expect(results, ['**计划**']);
  });

  testWidgets('放弃笔记改动不会把空字符串写回原待办', (tester) async {
    await open(tester, '原笔记');
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.byTooltip('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(results, [null]);
  });
}
