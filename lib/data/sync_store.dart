import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

const Uuid _uuid = Uuid();

/// 内置的默认同步服务地址。
///
/// 自建部署时把这里改成你的域名（例如 `https://sync.example.com`），
/// 普通用户点「创建新的同步空间」就不用知道服务地址。
/// 留空表示必须手动填地址 —— 开发阶段就是这样。
const String kDefaultSyncBaseUrl = '';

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
    this.lastSeq = 0,
    this.lastSyncedAt,
  });

  /// 服务地址，例如 `https://sync.example.com`。
  final String baseUrl;

  /// 同步码（服务端签发的 Bearer token）。
  final String token;

  /// 本机设备 id（UUID），首次使用时生成。
  final String deviceId;

  /// 设备名，同步进度里显示「哪台设备同步到哪」。
  final String deviceName;

  /// 已经应用到的服务端变更序号。
  final int lastSeq;

  /// 最近一次成功同步的时间。
  final DateTime? lastSyncedAt;

  /// 端点填全了才允许同步。
  bool get configured => baseUrl.trim().isNotEmpty && token.trim().isNotEmpty;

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
    int? lastSeq,
    DateTime? lastSyncedAt,
    bool clearProgress = false,
  }) {
    return SyncConfig(
      baseUrl: baseUrl ?? this.baseUrl,
      token: token ?? this.token,
      deviceId: deviceId ?? this.deviceId,
      deviceName: deviceName ?? this.deviceName,
      lastSeq: clearProgress ? 0 : (lastSeq ?? this.lastSeq),
      lastSyncedAt: clearProgress ? null : (lastSyncedAt ?? this.lastSyncedAt),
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
  static const String _lastSeqKey = 'sync_last_seq';
  static const String _lastSyncedAtKey = 'sync_last_synced_at';
  static const String _lastRevKey = 'sync_last_rev';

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
    return SyncConfig(
      baseUrl: _prefs.getString(_baseUrlKey) ?? '',
      token: _prefs.getString(_tokenKey) ?? '',
      deviceId: deviceId,
      deviceName: _prefs.getString(_deviceNameKey) ?? '',
      lastSeq: _prefs.getInt(_lastSeqKey) ?? 0,
      lastSyncedAt: syncedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(syncedAt),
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

  Future<void> saveProgress({
    required int lastSeq,
    required DateTime at,
  }) async {
    await _prefs.setInt(_lastSeqKey, lastSeq);
    await _prefs.setInt(_lastSyncedAtKey, at.millisecondsSinceEpoch);
  }

  /// 上一次生成的版本戳，用来让 HLC 重启后仍然单调。
  String? readLastRev() => _prefs.getString(_lastRevKey);

  Future<void> saveLastRev(String rev) async {
    await _prefs.setString(_lastRevKey, rev);
  }

  /// 断开连接：清掉端点和进度，但**保留 deviceId**。
  ///
  /// 保留它是因为「断开后重新连同一个空间」时，服务端那边还记着这台设备的
  /// 进度；换个 id 会让它变成一台新设备，墓碑压缩的判断就失真了。
  Future<void> clearEndpoint() async {
    await _prefs.remove(_baseUrlKey);
    await _prefs.remove(_tokenKey);
    await _prefs.remove(_deviceNameKey);
    await _prefs.remove(_lastSeqKey);
    await _prefs.remove(_lastSyncedAtKey);
    await _prefs.remove(_lastRevKey);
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
