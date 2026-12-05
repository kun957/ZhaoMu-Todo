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
