// 字体全平台统一 Noto Sans SC（思源黑体，SIL OFL 1.1）：字体随包发布
// （assets/fonts），手机端和桌面端看到的是同一套字。选它是因为把第三方
// 待办 App 的截图逐字比对后，笔画结构和思源黑体一致——方正饱满、横画平直，
// 比 MiSans 更接近用户想要的效果。
//
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/theme.dart';

void main() {
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  test('所有平台都用打包的 Noto Sans SC', () {
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;

      expect(kAppFontFamily, 'NotoSansSC', reason: '$platform 应使用 NotoSansSC');

      final theme = AppTheme.light();
      expect(theme.textTheme.bodyMedium?.fontFamily, 'NotoSansSC');
      expect(theme.textTheme.headlineMedium?.fontFamily, 'NotoSansSC');
      expect(theme.textTheme.displaySmall?.fontFamily, 'NotoSansSC');
    }
  });
}
