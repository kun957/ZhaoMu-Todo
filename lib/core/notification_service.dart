import 'dart:io' show Platform;
import 'dart:typed_data' show Int32List;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

/// 调度器对通知能力的依赖，抽成接口便于测试时替换成记录调用的假实现。
abstract class TaskReminderNotifications {
  Future<int?> scheduleTask({
    required String taskId,
    required DateTime when,
    required String title,
    required String body,
    int mode = 0,
  });

  Future<void> cancelTask(String taskId);
}

/// 提醒方式，和数据库里的 `remindMode` 一一对应。
abstract final class ReminderMode {
  static const int notification = 0; // 普通通知栏提醒
  static const int alarm = 1; // 闹钟式：锁屏全屏弹出 + 最大音量
}

/// 番茄专注到点提醒的依赖，抽成接口便于测试替换成记录调用的假实现。
abstract class PomodoroNotifier {
  /// 注册系统闹钟（Android 原生 AlarmManager）。true 表示已交给系统闹钟。
  Future<bool> scheduleFocusAlarm({
    required DateTime when,
    required String title,
    required String body,
  });

  Future<void> cancelFocusAlarm();

  /// 系统闹钟不可用时的降级：插件定时通知。
  Future<int?> scheduleAt({
    required DateTime when,
    required String title,
    required String body,
  });

  Future<void> cancel(int? id);

  /// 立刻弹一条通知（连定时通知也没订上时的兜底）。
  Future<void> show({required String title, required String body});
}

/// 通知服务：待办与番茄钟到点时，即使 App 在后台或锁屏也能提醒。
///
/// Android 的闹钟提醒（待办选「闹钟」、以及番茄专注到点）走原生 AlarmManager
/// + 全屏闹钟页（见 TaskAlarm.kt）；其余走 flutter_local_notifications；
/// 桌面端没有统一的系统通知通道，退化成系统提示音 + 震动。
class NotificationService
    implements TaskReminderNotifications, PomodoroNotifier {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _ready = false;
  int _nextId = 1000;

  /// 原生闹钟通道：Android 的「闹钟」方式走这里（TaskAlarm.kt / AlarmRingActivity.kt）。
  static const MethodChannel _alarmChannel =
      MethodChannel('cn.lighttodo.todo/alarm');

  bool get _supported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// 当前平台能否注册真正的系统定时通知（桌面端不能）。
  bool get supportsScheduled => _ready;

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
      // 旧闹钟通道建的时候用了默认通知音（通道创建后不可改），留着只会让用户
      // 在系统通知设置里看到两个「待办闹钟」，删掉。
      try {
        await android?.deleteNotificationChannel(_legacyAlarmChannelId);
      } catch (_) {
        // 删不掉不影响新通道
      }

      _ready = true;
    } catch (_) {
      _ready = false;
    }
  }

  /// 立刻弹一条通知。
  @override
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
  @override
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

  @override
  Future<void> cancel(int? id) async {
    if (id == null || !_ready) return;
    try {
      await _plugin.cancel(id);
    } catch (_) {
      // 取消失败不影响主流程
    }
  }

  // ---- 番茄专注到点提醒 ----
  //
  // 和待办「闹钟」共用原生 AlarmManager（setAlarmClock + 系统闹钟铃声 +
  // 全屏闹钟页 + FLAG_INSISTENT），Doze / 息屏 / 后台都能准时响铃；
  // 只是用了独立的 alarm id 和 kind，重启后不会补响已经中断的那一轮。

  @override
  Future<bool> scheduleFocusAlarm({
    required DateTime when,
    required String title,
    required String body,
  }) async {
    if (!_ready || !Platform.isAndroid) return false;
    try {
      return await _alarmChannel.invokeMethod<bool>('scheduleFocusAlarm', {
            'when': when.millisecondsSinceEpoch,
            'title': title,
            'body': body,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> cancelFocusAlarm() async {
    if (!Platform.isAndroid) return;
    try {
      await _alarmChannel.invokeMethod('cancelFocusAlarm');
    } catch (_) {
      // 没有原生闹钟或通道不可用都无妨
    }
  }

  /// Android 14+ 是否允许全屏通知（不开则锁屏不会全屏弹出闹钟页）。
  Future<bool> canUseFullScreenIntent() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _alarmChannel.invokeMethod<bool>('canUseFullScreenIntent') ??
          true;
    } catch (_) {
      return true;
    }
  }

  /// 番茄专注在勿扰模式下是否仍响铃（默认 true；不影响待办闹钟）。
  Future<bool> getFocusRingInDnd() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _alarmChannel.invokeMethod<bool>('getFocusRingInDnd') ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> setFocusRingInDnd(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      await _alarmChannel.invokeMethod('setFocusRingInDnd', {
        'enabled': enabled,
      });
    } catch (_) {
      // 写入失败就维持上次设置，不影响闹钟注册
    }
  }

  // ---- 待办定时提醒 ----
  //
  // 和番茄钟分开的两套东西：通知通道独立（用户关掉番茄钟通知不该连待办
  // 一起关），id 也由任务 id 稳定推导（改时间/删除时要能精确取消旧的）。

  /// 由任务 id 推出稳定的通知 id。
  ///
  /// 用 FNV-1a 而不是 String.hashCode：后者不保证跨进程一致，App 重启后
  /// 同一个任务可能算出别的 id，旧通知就取消不掉了。高位段避开番茄钟的
  /// 1000 起递增区间。
  static int taskNotificationId(String taskId) {
    var hash = 2166136261;
    for (final unit in taskId.codeUnits) {
      hash ^= unit;
      hash = (hash * 16777619) & 0xffffffff;
    }
    return 100000 + (hash % 900000000);
  }

  /// 用户主动设提醒时请求「闹钟和提醒」权限，拿到它才能精确触发。
  ///
  /// 只在用户明确要提醒时弹系统授权框，启动时不打扰；即便没授权，
  /// [scheduleTask] 也能降级到非精确调度（误差几分钟内）。
  Future<void> requestExactAlarmIfNeeded() async {
    if (!_ready || !Platform.isAndroid) return;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (android == null) return;
      final can = await android.canScheduleExactNotifications() ?? false;
      if (!can) await android.requestExactAlarmsPermission();
    } catch (_) {
      // 权限框弹不出来也无妨，后面会走非精确降级
    }
  }

  /// 用户选「闹钟」提醒时引导开启 Android 14+ 的「全屏通知」。
  ///
  /// 系统默认拒绝全屏 Intent，不开的话到点只弹通知栏、锁屏不会全屏弹出。
  /// 返回是否已放行：系统设置页回来时仍未开启返回 false，调用方据此再提醒。
  Future<bool> requestFullScreenIntentIfNeeded() async {
    if (!_ready || !Platform.isAndroid) return true;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final granted = await android?.requestFullScreenIntentPermission();
      return granted ?? true;
    } catch (_) {
      // 系统设置页打不开也不挡着设置提醒
      return true;
    }
  }

  /// 直接打开系统「允许全屏通知」开关页（引导弹窗里的「去开启」）。
  Future<bool> openFullScreenIntentSettings() async {
    if (!Platform.isAndroid) return false;
    try {
      final opened =
          await _alarmChannel.invokeMethod<bool>('openFullScreenIntentSettings');
      return opened ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 设提醒时的系统授权入口：先精确闹钟，选了闹钟方式再引导全屏通知。
  ///
  /// 插件同一时间只允许一个授权流程，两个请求必须串行，不能并发发。
  /// 返回 false 表示「闹钟」方式还没拿到全屏通知权限。
  Future<bool> requestReminderPermissions({bool alarm = false}) async {
    await requestExactAlarmIfNeeded();
    if (!alarm) return true;
    return requestFullScreenIntentIfNeeded();
  }

  /// 给一条待办注册定时提醒。返回通知 id 供取消；不支持 / 失败返回 null。
  ///
  /// 时间用绝对毫秒构造 [tz.TZDateTime]，绕开 tz.local 未初始化时的时区
  /// 歧义——`absoluteTime` 解释下系统按这个绝对时刻触发，不受设备时区库影响。
  @override
  Future<int?> scheduleTask({
    required String taskId,
    required DateTime when,
    required String title,
    required String body,
    int mode = 0,
  }) async {
    if (!_ready) return null;
    final id = taskNotificationId(taskId);

    // Android 的「闹钟」方式走原生：原生 AlarmManager 到点发响铃通知（系统闹钟
    // 铃声 + FLAG_INSISTENT + 全屏 Intent），全屏页是专门的全屏闹钟界面，带
    // 「关闭闹钟」按钮；插件那条 fullScreenIntent 只会拉起 MainActivity，铃响着
    // 却没地方关。普通通知栏方式仍走插件。原生失败时落到下面的插件链兜底。
    if (Platform.isAndroid && mode == ReminderMode.alarm) {
      try {
        final ok = await _alarmChannel.invokeMethod<bool>('scheduleAlarm', {
          'id': id,
          'when': when.millisecondsSinceEpoch,
          'title': title,
          'body': body,
        });
        if (ok == true) {
          // 旧版本用插件排过的同 id 提醒还留在插件队列里，清掉，免得到点双响
          await cancel(id);
          return id;
        }
      } catch (_) {
        // 通道不可用就继续走插件
      }
    }

    // 配 UTC 构造：毫秒时间戳本身就是绝对时刻，配哪个 location 都不改变
    // 它指向的瞬间；absoluteTime 解释下系统按这个瞬间触发，没有时区歧义。
    final scheduled = tz.TZDateTime.fromMillisecondsSinceEpoch(
      tz.UTC,
      when.millisecondsSinceEpoch,
    );

    // 闹钟方式用独立的通道：锁屏全屏弹出、最大音量、alarm 音频流，
    // 系统按闹钟分类管理（勿扰模式下也能响）。普通方式走 _taskDetails。
    final details = mode == ReminderMode.alarm ? _alarmDetails : _taskDetails;
    Future<void> run(AndroidScheduleMode scheduleMode) => _plugin.zonedSchedule(
          id,
          title,
          body,
          scheduled,
          details,
          androidScheduleMode: scheduleMode,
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

  /// 取消一条待办的定时提醒（按任务 id 推导，无需记住返回的通知 id）。
  @override
  Future<void> cancelTask(String taskId) async {
    final id = taskNotificationId(taskId);
    await cancel(id);
    if (Platform.isAndroid) {
      try {
        await _alarmChannel.invokeMethod('cancelAlarm', {'id': id});
      } catch (_) {
        // 没有原生闹钟或通道不可用都无妨
      }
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

  /// 待办提醒专用的通知通道，和番茄钟分开。
  static const NotificationDetails _taskDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'todo_reminder',
      '待办提醒',
      channelDescription: '待办的定时提醒',
      importance: Importance.high,
      priority: Priority.high,
      enableVibration: true,
    ),
    iOS: DarwinNotificationDetails(),
    macOS: DarwinNotificationDetails(),
  );

  static const String _legacyAlarmChannelId = 'todo_alarm';

  /// 闹钟式提醒：锁屏也全屏弹出，走系统闹钟铃声 + alarm 音频流（跟闹钟音量，
  /// 勿扰模式下也能响），FLAG_INSISTENT 让铃声循环到用户点掉通知为止。
  ///
  /// 通道一旦创建声音/音频流就不可改，所以 id 换成了 `todo_alarm_v2`：
  /// 老的 `todo_alarm` 建的时候没指定声音，落成了默认通知音 + 通知音量，
  /// 到点只叮一声、没有铃声感。`fullScreenIntent` 在 Android 14+ 默认被拒，
  /// 需要用户开启「全屏通知」（见 [requestFullScreenIntentIfNeeded]）。
  static final NotificationDetails _alarmDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'todo_alarm_v2',
      '闹钟提醒',
      channelDescription: '待办与番茄专注的闹钟式提醒（锁屏弹出、闹钟铃声）',
      importance: Importance.max,
      priority: Priority.max,
      category: AndroidNotificationCategory.alarm,
      fullScreenIntent: true,
      enableVibration: true,
      sound: UriAndroidNotificationSound(
        'content://settings/system/alarm_alert',
      ),
      audioAttributesUsage: AudioAttributesUsage.alarm,
      // Notification.FLAG_INSISTENT
      additionalFlags: Int32List.fromList([4]),
    ),
    iOS: DarwinNotificationDetails(sound: 'default'),
    macOS: DarwinNotificationDetails(sound: 'default'),
  );
}
