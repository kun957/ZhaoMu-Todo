// 番茄专注页「勿扰时响铃」开关的交互与布局测试。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/features/focus/dnd_alarm_switch.dart';

Widget _harness() => MaterialApp(
      theme: AppTheme.light(),
      home: const Scaffold(
        body: Padding(
          padding: EdgeInsets.all(20),
          child: SizedBox(
            width: 360,
            child: DndAlarmSwitch(),
          ),
        ),
      ),
    );

void main() {
  testWidgets('默认开启，点击可切换副标题与开关状态', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_harness());
    await tester.pumpAndSettle();

    expect(find.text('勿扰时响铃'), findsOneWidget);
    expect(find.text('专注到点按系统闹钟规则响铃'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(find.text('仅勿扰时静默，平时照常响铃'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('专注到点按系统闹钟规则响铃'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
