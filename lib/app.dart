import 'dart:io' show Platform;

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/theme.dart';
import 'core/theme_controller.dart';
import 'core/theme_presets.dart';
import 'features/tasks/home_shell.dart';
import 'features/tasks/task_providers.dart';

/// 应用根组件。
///
/// 配色优先级：用户在设置里选的预设 > Android 12+ 壁纸取色 > 默认墨绿。
/// 桌面端不支持动态取色（`dynamic_color` 会拿系统强调色，通常是蓝色），
/// 所以只在移动端允许。
class QingdanApp extends ConsumerWidget {
  const QingdanApp({super.key});

  static bool get _allowDynamicColor =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seed = ref.watch(themeSeedProvider);
    final preset = ref.watch(activePresetProvider);
    final themeMode = ref.watch(themeModeProvider);
    final wantDynamic = _allowDynamicColor && seed == AppThemeSeed.auto;
    // 换空间时整棵树重建：旧空间的页面、滚动位置、弹层都不该被带进新空间，
    // 用 key 让 HomeShell 连同它的导航栈一起重新创建。
    final spaceId = ref.watch(activeSpaceProvider).id;

    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        return MaterialApp(
          title: '朝暮Todo',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(wantDynamic ? lightDynamic : null, preset),
          darkTheme: AppTheme.dark(wantDynamic ? darkDynamic : null, preset),
          themeMode: themeMode,
          home: KeyedSubtree(
            key: ValueKey<String>(spaceId),
            child: const HomeShell(),
          ),
        );
      },
    );
  }
}
