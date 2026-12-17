// 提醒设置弹窗的回归测试。
//
// 时间是时 / 分两列滚轮（不是手填输入框），手指一滑就选好。这里守住：
//   1. 弹窗里没有快捷时间胶囊，时间是两列滚轮、默认下一个整点；
//   2. 滚动选 23:30 + 选明天，点确定返回对应时刻；
//   3. 时间早于现在时不关弹窗、给提示；
//   4. 两种提醒方式各自占位、互不重叠。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/notification_service.dart';
import 'package:todo/features/tasks/widgets/reminder_picker.dart';

/// 取出第 [index] 列滚轮的控制器（0 = 时，1 = 分）。
FixedExtentScrollController _wheelCtrl(WidgetTester tester, int index) {
  final wheel = find.byType(ListWheelScrollView).at(index);
  return tester.widget<ListWheelScrollView>(wheel).controller!
      as FixedExtentScrollController;
}

Future<void> _open(WidgetTester tester, DateTime now) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showReminderPicker(context: context, now: now),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('两列滚轮、默认下一个整点，选闹钟也一并返回', (tester) async {
    final now = DateTime(2026, 12, 17, 0, 42);
    ReminderChoice? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showReminderPicker(context: context, now: now);
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('快捷时间'), findsNothing);
    expect(find.text('30 分钟后'), findsNothing);
    expect(find.byType(ListWheelScrollView), findsNWidgets(2));
    expect(_wheelCtrl(tester, 0).selectedItem, 1); // 00:42 → 01:00
    expect(_wheelCtrl(tester, 1).selectedItem, 0);

    await tester.tap(find.text('闹钟'));
    await tester.pump();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.at, DateTime(2026, 12, 17, 1, 0));
    expect(result!.mode, ReminderMode.alarm);
  });

  testWidgets('滚动到 23:30 + 选明天 + 通知栏 → 返回正确的时刻与方式',
      (tester) async {
    final now = DateTime(2026, 12, 17, 0, 42);
    ReminderChoice? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showReminderPicker(context: context, now: now);
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    _wheelCtrl(tester, 0).jumpToItem(23);
    _wheelCtrl(tester, 1).jumpToItem(30);
    await tester.pumpAndSettle();
    await tester.tap(find.text('明天'));
    await tester.pump();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.at, DateTime(2026, 12, 18, 23, 30));
    expect(result!.mode, ReminderMode.notification);
  });

  testWidgets('时间早于现在时提示且不关闭', (tester) async {
    final now = DateTime(2026, 12, 17, 10, 0);
    await _open(tester, now);

    // 滚到 09:00，早于 10:00。
    _wheelCtrl(tester, 0).jumpToItem(9);
    _wheelCtrl(tester, 1).jumpToItem(0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pump();

    expect(find.text('提醒时间需要晚于现在'), findsOneWidget);
    expect(find.text('设置提醒'), findsOneWidget);

    // 改到晚于现在，错误清掉后可以正常提交。
    _wheelCtrl(tester, 0).jumpToItem(11);
    await tester.pumpAndSettle();
    expect(find.text('提醒时间需要晚于现在'), findsNothing);
  });

  testWidgets('通知栏 / 闹钟两块各自占位，互不重叠', (tester) async {
    await _open(tester, DateTime(2026, 12, 17, 0, 42));

    await tester.tap(find.text('闹钟'));
    await tester.pumpAndSettle();
    final notif = tester.getRect(find.ancestor(
      of: find.text('通知栏'),
      matching: find.byType(InkWell),
    ));
    final alarm = tester.getRect(find.ancestor(
      of: find.text('闹钟'),
      matching: find.byType(InkWell),
    ));
    expect(notif.right, lessThanOrEqualTo(alarm.left));
    expect(notif.width, greaterThan(0));
    expect(alarm.width, greaterThan(0));
  });
}
