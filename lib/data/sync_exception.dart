/// 同步调用失败。
///
/// [retryable] 区分「网络抖动、稍后重试可能成功」和「地址错了、密码不对，
/// 重试也没用」—— 前者自动退避重试，后者直接把原因展示给用户。
///
/// 放在独立文件里，是因为它同时被官方同步（`sync_client.dart`）和网盘同步
/// （`webdav_client.dart`）使用。两边都用同一种异常，设置页只需要写一个
/// catch 分支，用户看到的错误文案也不会一套一套的。
class SyncApiException implements Exception {
  const SyncApiException(
    this.message, {
    this.statusCode,
    this.retryable = false,
  });

  final String message;
  final int? statusCode;
  final bool retryable;

  @override
  String toString() => message;
}

/// 云端是加密数据，但这台设备上没有钥匙（还没解锁）。
///
/// 属于「重试也没用」：要让用户在设置里用密码解锁一次，或者从另一台
/// 已登录的设备同步过来。单独一个类型是为了让界面给出可操作的文案，
/// 而不是笼统的「同步失败」。
class SyncLockedException extends SyncApiException {
  const SyncLockedException([super.message = '云端数据已加密，这台设备还没有解锁']);
}

/// 有钥匙，但解不开：密钥不匹配或数据损坏。
///
/// 多半是「在别的设备上改了密码、这台设备还拿着旧钥匙」。不能静默跳过，
/// 否则用户看到的是「同步成功，数据却少了」。
class SyncDecryptException extends SyncApiException {
  const SyncDecryptException([super.message = '解不开云端数据']);
}
