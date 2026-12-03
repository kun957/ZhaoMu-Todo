import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

const Uuid _uuid = Uuid();

/// 这台设备的默认名字，登录 / 同步状态里用来区分「哪台设备」。
///
/// 登录接口要把它报给服务端（一设备一 token，设备列表要能认出是谁），
/// 所以放在数据层，云同步页和账号页共用一份实现。
String defaultDeviceName() {
  if (kIsWeb) return '浏览器';
  if (Platform.isAndroid) return 'Android 手机';
  if (Platform.isIOS) return 'iPhone';
  if (Platform.isWindows) return 'Windows 电脑';
  if (Platform.isMacOS) return 'Mac';
  return 'Linux 电脑';
}

/// 云同步的连接配置与进度。
///
/// 分成「端点」和「进度」两组：端点只要用户填一次，进度每次同步都变。
/// [deviceId] 在第一次使用时生成并固定下来 —— 它是「这台设备拉到第几号
/// 变更」的键，换了它就等于换了台新设备，服务端会重新算一遍。
class SyncConfig {
  const SyncConfig({
    this.baseUrl = '',
    this.token = '',
    this.deviceId = '',
    this.deviceName = '',
    this.accountName = '',
    this.lastSeq = 0,
    this.lastSyncedAt,
    this.subscriptionState = '',
    this.subscriptionExpiresAt,
  });

  /// 服务地址，例如 `https://sync.example.com`。
  final String baseUrl;

  /// 同步码（服务端签发的 Bearer token）。
  final String token;

  /// 本机设备 id（UUID），首次使用时生成。
  final String deviceId;

  /// 设备名，同步进度里显示「哪台设备同步到哪」。
  final String deviceName;

  /// 已登录的账号名。空串表示这台设备是「填同步码」连上的老式连接。
  ///
  /// 只用于界面展示和「要不要显示绑定账号入口」，不参与认证 ——
  /// 真正连得上连不上，仍然只看 [token]。
  final String accountName;

  /// 已经应用到的服务端变更序号。
  final int lastSeq;

  /// 最近一次成功同步的时间。
  final DateTime? lastSyncedAt;

  /// 缓存的订阅状态（`trial` / `active` / `grace` / `expired`）。
  ///
  /// 缓存它是为了**离线也能显示剩余天数**。真实状态永远以服务端返回为准，
  /// 这里只是上次同步时抄下来的一份。
  final String subscriptionState;

  /// 缓存的到期时间；null 表示还没同步过或从未开通。
  final DateTime? subscriptionExpiresAt;

  /// 离线时按缓存时间估算剩余天数（服务端在线时会用它的值覆盖）。
  ///
  /// 已经过了缓存到期时间就返回 0 —— 宁可显示「已到期」，也不能让用户
  /// 以为还能同步。
  int get cachedDaysLeft {
    final at = subscriptionExpiresAt;
    if (at == null) return 0;
    final left = at.difference(DateTime.now()).inMilliseconds;
    if (left <= 0) return 0;
    return (left / Duration.millisecondsPerDay).ceil();
  }

  /// 端点填全了才允许同步。
  bool get configured => baseUrl.trim().isNotEmpty && token.trim().isNotEmpty;

  /// 是不是用账号登录的（而不是手填同步码）。
  bool get hasAccount => accountName.trim().isNotEmpty;

  /// HLC 的设备标识：取 deviceId 的前 8 位，短且稳定。
  String get node {
    final cleaned = deviceId.replaceAll('-', '');
    if (cleaned.isEmpty) return 'local';
    return cleaned.length > 8 ? cleaned.substring(0, 8) : cleaned;
  }

  SyncConfig copyWith({
    String? baseUrl,
    String? token,
    String? deviceId,
    String? deviceName,
    String? accountName,
    int? lastSeq,
    DateTime? lastSyncedAt,
    String? subscriptionState,
    DateTime? subscriptionExpiresAt,
    bool clearProgress = false,
    bool clearSubscription = false,
  }) {
    return SyncConfig(
      baseUrl: baseUrl ?? this.baseUrl,
      token: token ?? this.token,
      deviceId: deviceId ?? this.deviceId,
      deviceName: deviceName ?? this.deviceName,
      accountName: accountName ?? this.accountName,
      lastSeq: clearProgress ? 0 : (lastSeq ?? this.lastSeq),
      lastSyncedAt: clearProgress ? null : (lastSyncedAt ?? this.lastSyncedAt),
      // 断开连接 / 换账号时订阅也要清：那可能是另一个账号的到期时间，
      // 留着会让新账号一上来就显示错的剩余天数。
      subscriptionState: clearProgress || clearSubscription
          ? ''
          : (subscriptionState ?? this.subscriptionState),
      subscriptionExpiresAt: clearProgress || clearSubscription
          ? null
          : (subscriptionExpiresAt ?? this.subscriptionExpiresAt),
    );
  }
}

/// 把 [SyncConfig] 存进 SharedPreferences。
///
/// 说明：token 是「读到你全部待办」的凭证，理论上该放
/// `flutter_secure_storage`。这里先用 SharedPreferences —— 它在各平台都落在
/// 应用私有目录里，非 root 的其他应用读不到，对个人使用够了；
/// 将来要暴露给别人用，把 [_tokenKey] 这条读写换掉即可，调用方不用改。
class SyncStore {
  SyncStore(this._prefs);

  final SharedPreferences _prefs;

  static const String _baseUrlKey = 'sync_base_url';
  static const String _tokenKey = 'sync_token';
  static const String _deviceIdKey = 'sync_device_id';
  static const String _deviceNameKey = 'sync_device_name';
  static const String _accountKey = 'sync_account_name';
  static const String _lastSeqKey = 'sync_last_seq';
  static const String _lastSyncedAtKey = 'sync_last_synced_at';
  static const String _lastRevKey = 'sync_last_rev';
  static const String _subscriptionStateKey = 'sync_subscription_state';
  static const String _subscriptionExpiresKey = 'sync_subscription_expires_at';

  /// 读配置；[deviceId] 不存在时顺手生成一个并写回。
  ///
  /// 这一步是幂等的：同一台设备反复调用只会拿到同一个 id。
  Future<SyncConfig> load() async {
    var deviceId = _prefs.getString(_deviceIdKey) ?? '';
    if (deviceId.isEmpty) {
      deviceId = _uuid.v4();
      await _prefs.setString(_deviceIdKey, deviceId);
    }
    final syncedAt = _prefs.getInt(_lastSyncedAtKey);
    final subscriptionExpires = _prefs.getInt(_subscriptionExpiresKey);
    return SyncConfig(
      baseUrl: _prefs.getString(_baseUrlKey) ?? '',
      token: _prefs.getString(_tokenKey) ?? '',
      deviceId: deviceId,
      deviceName: _prefs.getString(_deviceNameKey) ?? '',
      accountName: _prefs.getString(_accountKey) ?? '',
      lastSeq: _prefs.getInt(_lastSeqKey) ?? 0,
      lastSyncedAt: syncedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(syncedAt),
      subscriptionState: _prefs.getString(_subscriptionStateKey) ?? '',
      subscriptionExpiresAt: subscriptionExpires == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(subscriptionExpires),
    );
  }

  Future<void> saveEndpoint({
    required String baseUrl,
    required String token,
  }) async {
    await _prefs.setString(_baseUrlKey, normalizeBaseUrl(baseUrl));
    await _prefs.setString(_tokenKey, token.trim());
  }

  Future<void> saveDeviceName(String name) async {
    await _prefs.setString(_deviceNameKey, name.trim());
  }

  /// 记住当前登录的账号名。只影响界面文案，不参与认证。
  Future<void> saveAccountName(String name) async {
    await _prefs.setString(_accountKey, name.trim());
  }

  Future<void> saveProgress({
    required int lastSeq,
    required DateTime at,
  }) async {
    await _prefs.setInt(_lastSeqKey, lastSeq);
    await _prefs.setInt(_lastSyncedAtKey, at.millisecondsSinceEpoch);
  }

  /// 上一次生成的版本戳，用来让 HLC 重启后仍然单调。
  String? readLastRev() => _prefs.getString(_lastRevKey);

  /// 记住订阅状态，供下次离线时显示。
  ///
  /// [expiresAt] 传 null 表示「服务端没返回」或「从未开通」，这时清掉
  /// 时间戳即可 —— 留着旧值会让界面显示一个早就不成立的到期日。
  Future<void> saveSubscription({
    required String state,
    required DateTime? expiresAt,
  }) async {
    await _prefs.setString(_subscriptionStateKey, state);
    if (expiresAt == null) {
      await _prefs.remove(_subscriptionExpiresKey);
    } else {
      await _prefs.setInt(
        _subscriptionExpiresKey,
        expiresAt.millisecondsSinceEpoch,
      );
    }
  }

  Future<void> saveLastRev(String rev) async {
    await _prefs.setString(_lastRevKey, rev);
  }

  /// 断开 / 退出登录：清掉端点和进度，但**保留 deviceId 和 lastRev**。
  ///
  /// 保留 deviceId 是因为「断开后重新连同一个空间」时，服务端那边还记着
  /// 这台设备的进度；换个 id 会让它变成一台新设备，墓碑压缩的判断就失真了。
  ///
  /// 保留 lastRev 是给 HLC 用的：它记录本机生成过的最大版本戳，清掉之后
  /// 重启会从 0 起算，一旦设备时钟被回拨过，新戳可能比云端旧记录还小，
  /// 推送就会被判成冲突、让旧数据盖回来。这两个 key 都不含账号隐私。
  Future<void> clearEndpoint() async {
    await _prefs.remove(_baseUrlKey);
    await _prefs.remove(_tokenKey);
    await _prefs.remove(_deviceNameKey);
    await _prefs.remove(_accountKey);
    await _prefs.remove(_lastSeqKey);
    await _prefs.remove(_lastSyncedAtKey);
    // 订阅跟着账号走：留着会让换账号后一上来就显示别人的剩余天数。
    await _prefs.remove(_subscriptionStateKey);
    await _prefs.remove(_subscriptionExpiresKey);
  }

  /// 用户填的地址容错：去掉首尾空格和结尾的 `/`，没写协议时补 `https://`。
  static String normalizeBaseUrl(String raw) {
    var value = raw.trim();
    if (value.isEmpty) return '';
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    if (!value.startsWith('http://') && !value.startsWith('https://')) {
      value = 'https://$value';
    }
    return value;
  }
}
