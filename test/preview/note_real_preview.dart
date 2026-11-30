// 真实实现的效果样张（不是设计稿）。
//
//   flutter test test/preview/note_real_preview.dart --update-goldens
//
// 这里用的是产品里的真实组件：TaskNotePage、NoteView、NoteSourceEditor。
// 只把数据库和图片目录换成测试用的临时实现，其余都按 App 里的方式跑。
//
//   note_21_real_read      笔记页 · 预览态
//   note_22_real_edit      笔记页 · 编辑态（源码着色）
//   note_23_real_sheet     弹层里备注和笔记入口并存
//   note_24_real_empty     笔记页 · 空状态
import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:todo/core/theme.dart';
import 'package:todo/data/database.dart';
import 'package:todo/features/tasks/task_note_page.dart';
import 'package:todo/features/tasks/task_providers.dart';
import 'package:todo/features/tasks/widgets/task_editor_sheet.dart';

Uint8List? _photo;

/// 测试里直接用同一份内存图，避开按宽度缩放的解码路径。
ImageProvider _memoryImage(String fileName, int cacheWidth) =>
    MemoryImage(_photo!);

Future<void> _loadFonts() async {
  final loader = FontLoader(kAppFontFamily);
  for (final path in [
    'assets/fonts/NotoSansSC-Regular.ttf',
    'assets/fonts/NotoSansSC-Medium.ttf',
    'assets/fonts/NotoSansSC-SemiBold.ttf',
  ]) {
    final bytes = await File(path).readAsBytes();
    loader.addFont(
      Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)),
    );
  }
  await loader.load();
}

Future<ByteData?> _loadIconsFromSdk() async {
  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 8; i++) {
    final file = File(
      '${dir.path}/bin/cache/artifacts/material_fonts/'
      'materialicons-regular.otf',
    );
    if (file.existsSync()) {
      final bytes = await file.readAsBytes();
      return ByteData.view(Uint8List.fromList(bytes).buffer);
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return null;
}

Future<void> _loadMaterialIcons() async {
  ByteData? data;
  for (final asset in const [
    'fonts/MaterialIcons-Regular.otf',
    'packages/material_ui/fonts/MaterialIcons-Regular.otf',
  ]) {
    try {
      data = await rootBundle.load(asset);
      break;
    } catch (_) {
      continue;
    }
  }
  data ??= await _loadIconsFromSdk();
  if (data == null) return;

  final loader = FontLoader('MaterialIcons');
  loader.addFont(Future.value(data));
  await loader.load();
}

/// 真实的笔记内容：带着一条指向真实图片的引用。
const String _noteSource = '''
## 现象

R3 机器在 **10:09 之前**会先掉到 40fps，然后才开始真正卡住；`trace` 里能看到主线程被 `binder` 阻塞。

- [x] 抓 trace
- [ ] 换回 R2 的固件对比
- [ ] 确认是不是低电量模式触发的

![trace 截图](attachments/trace.jpg)

> 结论先记着：跟滑窗大小无关，问题在特征点算子的降采样。

| 版本 | 帧率 | 结论 |
| --- | --- | --- |
| R2 | 60 | 正常 |
| R3 | 40 | 卡顿 |
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory attachments;

  setUpAll(() async {
    await _loadFonts();
    await _loadMaterialIcons();
    final source = File('docs/screenshots/windows-home.png');
    if (!source.existsSync()) {
      throw StateError('找不到 ${source.absolute.path}');
    }
    _photo = await source.readAsBytes();
  });

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    attachments = await Directory.systemTemp.createTemp('todo_note_preview');
    // NoteView 认的是 attachments/trace.jpg 这个相对路径
    await File('${attachments.path}/trace.jpg').writeAsBytes(_photo!);
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    try {
      await attachments.delete(recursive: true);
    } catch (_) {
      // Windows 上图片句柄还开着时删不掉，留着就行，系统临时目录会自己清
    }
  });

  Future<({AppDatabase db, ProviderContainer container})> harness() async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.into(db.tasks).insert(
          TasksCompanion.insert(
            id: 't1',
            title: 'R3 卡顿 10:09 以前',
            notes: const Value('帧率掉到 40fps，先抓 trace'),
            noteMarkdown: const Value(_noteSource),
            priority: const Value(2),
            recurrence: const Value('daily'),
            dueAt: Value(DateTime(2026, 11, 19)),
            createdAt: DateTime(2026, 11, 19),
            updatedAt: DateTime(2026, 11, 19),
          ),
        );
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWith((ref) => db),
        attachmentsDirProvider.overrideWith((ref) async => attachments),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    return (db: db, container: container);
  }

  Widget wrap(ProviderContainer container, Widget child, {bool dark = false}) {
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        home: child,
      ),
    );
  }

  Future<void> pumpPage(
    WidgetTester tester,
    ProviderContainer container,
    Widget child, {
    bool dark = false,
    Size size = const Size(400, 860),
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(wrap(container, child, dark: dark));
    await tester.pumpAndSettle();
  }

  /// 图片解码走真实异步调度，pumpAndSettle 不会等它，得先预热进 ImageCache。
  ///
  /// 页面在测试里注入的是 MemoryImage（见 imageProviderBuilder），所以预热
  /// 也用同一个 bytes —— 预热 FileImage/ResizeImage 在测试环境会卡死。
  Future<void> precachePhoto(WidgetTester tester) async {
    final bytes = _photo;
    if (bytes == null) return;
    final ctx = tester.element(find.byType(Scaffold).first);
    await tester.runAsync(() async {
      await precacheImage(MemoryImage(bytes), ctx);
    });
    await tester.pumpAndSettle();
  }

  Future<void> captureGolden(WidgetTester tester, String name) async {
    try {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  testWidgets('真实：笔记页预览态', (tester) async {
    final h = await harness();
    await pumpPage(
      tester,
      h.container,
      TaskNotePage(
        taskId: 't1',
        initialTitle: 'R3 卡顿 10:09 以前',
        initialMarkdown: _noteSource,
        imageProviderBuilder: _memoryImage,
      ),
    );
    await precachePhoto(tester);
    await captureGolden(tester, 'note_21_real_read');
  });

  testWidgets('真实：笔记页编辑态', (tester) async {
    final h = await harness();
    await pumpPage(
      tester,
      h.container,
      TaskNotePage(
        taskId: 't1',
        initialTitle: 'R3 卡顿 10:09 以前',
        initialMarkdown: _noteSource,
        imageProviderBuilder: _memoryImage,
      ),
    );
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    await captureGolden(tester, 'note_22_real_edit');
  });

  testWidgets('真实：弹层里备注和笔记入口并存', (tester) async {
    final h = await harness();
    final task = await (h.db.select(h.db.tasks)).getSingle();

    await pumpPage(
      tester,
      h.container,
      Scaffold(
        appBar: AppBar(title: const Text('待办')),
        body: const SizedBox.shrink(),
      ),
    );

    // showModalBottomSheet 的 Future 要等弹层关掉才完成，不能 await
    unawaited(
      showModalBottomSheet<void>(
        context: tester.element(find.byType(Scaffold)),
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => SingleChildScrollView(
          child: TaskEditorPanel(task: task),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await captureGolden(tester, 'note_23_real_sheet');
  });

  testWidgets('真实：还没写笔记时的空状态', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.into(db.tasks).insert(
          TasksCompanion.insert(
            id: 't2',
            title: '买猫粮',
            notes: const Value('低敏的那种'),
            createdAt: DateTime(2026, 11, 19),
            updatedAt: DateTime(2026, 11, 19),
          ),
        );
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWith((ref) => db),
        attachmentsDirProvider.overrideWith((ref) async => attachments),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });

    await pumpPage(
      tester,
      container,
      TaskNotePage(
        taskId: 't2',
        initialTitle: '买猫粮',
        initialMarkdown: '',
      ),
    );
    await captureGolden(tester, 'note_24_real_empty');
  });
}
