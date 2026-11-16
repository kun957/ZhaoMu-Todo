import 'package:material_ui/material_ui.dart';

import 'core/theme.dart';
import 'features/tasks/home_shell.dart';

/// 应用根组件。主题跟随系统，桌面与移动共用同一套代码。
class QingdanApp extends StatelessWidget {
  const QingdanApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '轻清单',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      home: const HomeShell(),
    );
  }
}
