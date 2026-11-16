import 'package:flutter/services.dart';

/// 提醒服务的统一出口。
///
/// 现在用系统提示音 + 震动实现，零插件依赖，六个平台都能编译通过。
/// 真正的「后台也能响」需要 flutter_local_notifications 的定时通知，
/// 届时只替换这个文件的实现，调用方（PomodoroController）不用动。
class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  /// 预留初始化钩子：换成通知插件后在这里申请权限、建通知通道。
  Future<void> init() async {}

  Future<void> show({required String title, required String body}) async {
    try {
      await SystemSound.play(SystemSoundType.alert);
    } catch (_) {
      // 桌面平台没有系统提示音，忽略即可
    }
    try {
      await HapticFeedback.mediumImpact();
    } catch (_) {
      // 没有震动马达的设备直接跳过
    }
  }
}
