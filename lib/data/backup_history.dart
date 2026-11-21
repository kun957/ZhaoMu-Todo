import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/theme_controller.dart';

/// 「上次成功导出备份是什么时候」的本地记录。
///
/// 只记时间戳和公共目录位置，不碰数据库。时间统一按 UTC 存，
/// 用户改时区、跨夏令时都不会算错；展示时再转回本地时间。
class BackupHistory {
  BackupHistory(this._prefs, {DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final SharedPreferences _prefs;
  final DateTime Function() _now;

  static const String lastAtKey = 'backup_last_at';
  static const String lastPublicLocationKey = 'backup_last_public_location';

  /// 上次导出成功的时间；从没导出过则为 null。
  DateTime? get lastBackupAt {
    final raw = _prefs.getString(lastAtKey);
    if (raw == null) return null;
    return DateTime.tryParse(raw);
  }

  /// 上次自动写到公共目录的位置（「文档/朝暮Todo」之类），没写过为 null。
  String? get lastPublicLocation => _prefs.getString(lastPublicLocationKey);

  /// 记录一次成功的导出。
  ///
  /// [publicLocation] 只在确实写到了应用私有目录之外时才传，
  /// 这样界面不会把「其实还在私有目录里」误报成安全备份。
  Future<void> record({String? publicLocation}) async {
    await _prefs.setString(lastAtKey, _now().toUtc().toIso8601String());
    final location = publicLocation?.trim();
    if (location != null && location.isNotEmpty) {
      await _prefs.setString(lastPublicLocationKey, location);
    }
  }
}

/// 备份超过这个时长就提示「该更新了」。
const Duration kBackupStaleAfter = Duration(days: 7);

/// 把「上次备份时间」说成人话。
///
/// 抽成纯函数是为了能直接单测，不用搭 UI。
String describeLastBackup(DateTime? last, DateTime now) {
  if (last == null) return '还没备份过，建议现在导出一份';

  final elapsed = now.difference(last.toLocal());
  // 时钟回拨或未来时间：当成刚刚，别显示「-3 天前」
  if (elapsed.isNegative) return '刚刚备份过';

  if (elapsed.inMinutes < 1) return '刚刚备份过';
  if (elapsed.inHours < 1) return '${elapsed.inMinutes} 分钟前备份';
  if (elapsed.inDays < 1) return '${elapsed.inHours} 小时前备份';
  if (elapsed.inDays < 30) return '${elapsed.inDays} 天前备份';

  final local = last.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '上次备份 ${local.year}-${two(local.month)}-${two(local.day)}';
}

/// 距离上次备份已经太久（或从没备份过）时返回 true。
bool isBackupStale(DateTime? last, DateTime now) {
  if (last == null) return true;
  return now.difference(last.toLocal()) >= kBackupStaleAfter;
}

/// 备份时间线的读写入口。
final backupHistoryProvider = Provider<BackupHistory>(
  (ref) => BackupHistory(ref.watch(sharedPreferencesProvider)),
);
