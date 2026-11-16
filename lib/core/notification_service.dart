import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

/// 通知服务：番茄钟到点时，即使 App 在后台或锁屏也能提醒。
///
/// Android / iOS 走 flutter_local_notifications；桌面端没有统一的系统通知
/// 通道，退化成系统提示音 + 震动。
class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _ready = false;
  int _nextId = 1000;

  bool get _supported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// 建通知通道、申请权限。失败也不抛，只是后续静默降级。
  Future<void> init() async {
    if (!_supported) return;
    try {
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      );
      await _plugin.initialize(settings);

      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await android?.requestNotificationsPermission();

      _ready = true;
    } catch (_) {
      _ready = false;
    }
  }

  /// 立刻弹一条通知。
  Future<void> show({required String title, required String body}) async {
    await _playFallbackSound();
    if (!_ready) return;
    try {
      await _plugin.show(_nextId++, title, body, _details);
    } catch (_) {
      // 通道被系统禁用时忽略
    }
  }

  /// 预定一条在 [when] 触发的通知，返回通知 id（可用 [cancel] 取消）。
  ///
  /// 先尝试精确调度；没有「闹钟和提醒」权限时退回非精确调度，
  /// 误差通常在一分钟内，对番茄钟可以接受。
  Future<int?> scheduleAt({
    required DateTime when,
    required String title,
    required String body,
  }) async {
    if (!_ready) return null;
    final id = _nextId++;
    final scheduled = tz.TZDateTime.from(when, tz.local);

    Future<void> run(AndroidScheduleMode mode) => _plugin.zonedSchedule(
          id,
          title,
          body,
          scheduled,
          _details,
          androidScheduleMode: mode,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
        );

    try {
      await run(AndroidScheduleMode.exactAllowWhileIdle);
      return id;
    } catch (_) {
      try {
        await run(AndroidScheduleMode.inexactAllowWhileIdle);
        return id;
      } catch (_) {
        return null;
      }
    }
  }

  Future<void> cancel(int? id) async {
    if (id == null || !_ready) return;
    try {
      await _plugin.cancel(id);
    } catch (_) {
      // 取消失败不影响主流程
    }
  }

  Future<void> _playFallbackSound() async {
    try {
      await SystemSound.play(SystemSoundType.alert);
    } catch (_) {
      // 桌面平台没有系统提示音
    }
    try {
      await HapticFeedback.mediumImpact();
    } catch (_) {
      // 没有震动马达的设备
    }
  }

  static const NotificationDetails _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'pomodoro',
      '番茄钟',
      channelDescription: '专注与休息结束提醒',
      importance: Importance.high,
      priority: Priority.high,
      enableVibration: true,
    ),
    iOS: DarwinNotificationDetails(),
    macOS: DarwinNotificationDetails(),
  );
}
