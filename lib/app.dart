import 'dart:io' show Platform;

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import 'core/theme.dart';
import 'features/tasks/home_shell.dart';

/// 应用根组件。
///
/// Android 12+ 用壁纸取色（Material You）；桌面端不支持动态取色，
/// 强制回落到品牌绿——否则 Windows 会拿系统强调色（常见是蓝色）覆盖品牌色。
class QingdanApp extends StatelessWidget {
  const QingdanApp({super.key});

  static bool get _allowDynamicColor =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  Widget build(BuildContext context) {
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        return MaterialApp(
          title: '轻清单',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(_allowDynamicColor ? lightDynamic : null),
          darkTheme: AppTheme.dark(_allowDynamicColor ? darkDynamic : null),
          themeMode: ThemeMode.system,
          home: const HomeShell(),
        );
      },
    );
  }
}
