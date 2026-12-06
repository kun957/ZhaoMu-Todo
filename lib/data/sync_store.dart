import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'space.dart';
import 'sync_crypto.dart';
import 'webdav_client.dart';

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

/// 用哪种方式同步。
///
/// 两种方式**互斥**（同一个库同时连两个云端，改动会互相覆盖，用户没法解释
/// 「我明明改过怎么又变回去了」），但配置各存各的：来回切换不用重新登录、
/// 也不用重新填网盘密码，切回来就接着用。
enum SyncMode {
  /// 官方云同步：登录账号，服务端裁决冲突、管订阅。
  server,

  /// 用用户自己的网盘（WebDAV）：App 直接把数据文件写进网盘，不需要部署服务。
  webdav,
}

/// 云同步的连接配置与进度。
///
/// 分成「端点」和「进度」两组：端点只要用户填一次，进度每次同步都变。
/// [deviceId] 在第一次使用时生成并固定下来 —— 它既是「这台设备拉到第几号
/// 变更」的键，也是网盘上设备快照的文件名。
class SyncConfig {
  const SyncConfig({
    this.mode = SyncMode.server,
    this.spaceIsLocal = true,
    this.baseUrl = '',
    this.token = '',
    this.webdavUrl = '',
    this.webdavUser = '',
    this.webdavPassword = '',
    this.webdavDir = '',
    this.webdavInsecure = false,
    this.deviceId = '',
    this.deviceName = '',
    this.accountName = '',
    this.lastSeq = 0,
    this.lastSyncedAt,
    this.subscriptionState = '',
    this.subscriptionExpiresAt,
  });

  /// 当前用哪一种同步方式。
  final SyncMode mode;

  /// 这份配置属于「本机空间」还是某个账号空间。
  ///
  /// 只影响网盘：本机空间沿用老路径（`<目录>/devices/`），
  /// 账号空间放进自己的子目录（`<目录>/acct-<用户名>/`），
  /// 两个账号在同一个网盘里也不会互相看见。
  final bool spaceIsLocal;

  /// 服务地址，例如 `https://sync.example.com`。
  final String baseUrl;

  /// 同步码（服务端签发的 Bearer token）。
  final String token;

  /// 网盘 WebDAV 根地址，例如 `https://dav.jianguoyun.com/dav/`。
  final String webdavUrl;

  final String webdavUser;
  final String webdavPassword;

  /// 网盘里用的同步目录；空串表示直接放在根目录下。
  final String webdavDir;

  /// 忽略 HTTPS 证书错误（自建网盘常用自签证书）。
  final bool webdavInsecure;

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

  /// 服务端那一套（地址 + 同步码）填全了。
  bool get serverConfigured =>
      baseUrl.trim().isNotEmpty && token.trim().isNotEmpty;

  /// 网盘那一套（地址 + 账号 + 密码）填全了。
  bool get webdavConfigured =>
      webdavUrl.trim().isNotEmpty &&
      webdavUser.trim().isNotEmpty &&
      webdavPassword.isNotEmpty;

  /// **当前选择的同步方式**是否配置完整。
  ///
  /// 注意别用它去判断「官方服务端能不能连」——换到网盘模式后它仍然是 true
  /// （网盘配好了），但 baseUrl / token 是空的。要判断服务端请用
  /// [serverConfigured]。
  bool get configured {
    switch (mode) {
      case SyncMode.server:
        return serverConfigured;
      case SyncMode.webdav:
        return webdavConfigured;
    }
  }

  bool get isWebDav => mode == SyncMode.webdav;

  /// 网盘里账号抽屉的名字（不含 `acct-` 前缀）。
  ///
  /// 用户名在服务端全局唯一、统一小写、只允许 `[a-z0-9_]`，而且没有改名功能，
  /// 所以它天然适合当目录名；不同设备登录同一个账号算出来完全一样。
  /// 万一这个空间的账号名是空的（异常数据），退回设备短标识：不好看，
  /// 但至少不会和本机空间的数据混在一起。
  String get webdavAccountSlug {
    final raw = accountName.trim().toLowerCase();
    if (raw.isEmpty) return node;
    return raw.replaceAll(RegExp(r'[^a-z0-9_]'), '_');
  }

  /// 网盘里的空间子目录名。
  ///
  /// 本机空间返回空串：老版本的网盘数据都在 `<目录>/devices/` 下，
  /// 保持原样意味着升级不动一个字节，也不会和另一台没升级的设备读岔。
  /// 账号空间返回 `acct-<用户名>`：同一账号在任何设备上都落在同一个子目录。
  String get webdavSpaceFolder =>
      spaceIsLocal ? '' : 'acct-$webdavAccountSlug';

  /// 网盘快照里记录的「这是哪个抽屉」。
  ///
  /// 和 [webdavSpaceFolder] 一一对应：目录是 `zhaomu/acct-alice/`，
  /// 快照里就写 `acct:alice`，排查时两边一眼能对上。
  /// 本机空间继续写 `local`，老快照天然兼容。
  String get webdavSpaceId =>
      spaceIsLocal ? 'local' : 'acct:$webdavAccountSlug';

  /// 网盘连接参数。没填全时返回 null。
  ///
  /// 同步目录 = 用户填的根目录 + 空间子目录。账号空间因此天然隔离，
  /// 两个账号填同一个根目录也不会互相覆盖。
  WebDavEndpoint? get webdavEndpoint {
    if (!webdavConfigured) return null;
    final rootPath = <String>[
      webdavDir.trim(),
      webdavSpaceFolder,
    ].where((part) => part.isNotEmpty).join('/');
    return WebDavEndpoint(
      baseUrl: WebDavEndpoint.normalizeBaseUrl(webdavUrl),
      username: webdavUser.trim(),
      password: webdavPassword,
      rootPath: rootPath,
      insecureTls: webdavInsecure,
    );
  }

  /// 是不是用账号登录的（而不是手填同步码）。
  bool get hasAccount => accountName.trim().isNotEmpty;

  /// HLC 的设备标识：取 deviceId 的前 8 位，短且稳定。
  String get node {
    final cleaned = deviceId.replaceAll('-', '');
    if (cleaned.isEmpty) return 'local';
    return cleaned.length > 8 ? cleaned.substring(0, 8) : cleaned;
  }

  SyncConfig copyWith({
    SyncMode? mode,
    bool? spaceIsLocal,
    String? baseUrl,
    String? token,
    String? webdavUrl,
    String? webdavUser,
    String? webdavPassword,
    String? webdavDir,
    bool? webdavInsecure,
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
      mode: mode ?? this.mode,
      spaceIsLocal: spaceIsLocal ?? this.spaceIsLocal,
      baseUrl: baseUrl ?? this.baseUrl,
      token: token ?? this.token,
      webdavUrl: webdavUrl ?? this.webdavUrl,
      webdavUser: webdavUser ?? this.webdavUser,
      webdavPassword: webdavPassword ?? this.webdavPassword,
      webdavDir: webdavDir ?? this.webdavDir,
      webdavInsecure: webdavInsecure ?? this.webdavInsecure,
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
/// 将来要暴露给别人用，把 token 这条读写换掉即可，调用方不用改。
/// 网盘密码同理，放在同一层。
class SyncStore {
  SyncStore(this._prefs, {this.space = Space.local});

  final SharedPreferences _prefs;

  /// 这份配置属于哪个空间。
  ///
  /// 本机空间沿用老版本无前缀的 key（升级后不掉线）；账号空间用自己的 id
  /// 做前缀，所以退出登录再登录另一个账号，绝不会读到上一个账号的 token。
  final Space space;

  /// 按空间取 key。本机空间返回的就是老 key，保证老配置能被读出来。
  String _key(String suffix) =>
      space.isLocal ? 'sync_$suffix' : 'sync_${space.id}_$suffix';

  /// 网盘凭据的 key：**全局一份**，不跟空间走。
  ///
  /// 用户在一台设备上只需要一套网盘账号（一个坚果云、一个 Nextcloud），
  /// 登录几个账号都复用它。空间之间的隔离靠网盘里的子目录
  /// （见 [SyncConfig.webdavSpaceFolder]），不靠 prefs 的 key 前缀。
  /// 本机空间的 `_key('webdav_url')` 本来就是 `sync_webdav_url`，
  /// 所以老用户升级后不需要迁移。
  String _davKey(String suffix) => 'sync_$suffix';

  /// 把「账号空间各自存了一份网盘凭据」的老数据搬到全局。
  ///
  /// 旧版本里网盘参数也按空间存，所以账号空间可能有一份
  /// `sync_acct-xxx_webdav_url`。升级后这些 key 不再被读到，不搬的话
  /// 用户得重填一次密码。只在全局还是空的时候搬，搬完保留旧 key 不删，
  /// 万一要回滚老版本还能读到。
  Future<void> _migrateWebDavKeys() async {
    if (space.isLocal) return; // 本机空间的老 key 就是全局 key，不用搬
    if ((_prefs.getString(_davKey('webdav_url')) ?? '').isNotEmpty) return;
    final url = _prefs.getString(_key('webdav_url')) ?? '';
    if (url.isEmpty) return;
    await _prefs.setString(_davKey('webdav_url'), url);
    await _prefs.setString(
      _davKey('webdav_user'),
      _prefs.getString(_key('webdav_user')) ?? '',
    );
    await _prefs.setString(
      _davKey('webdav_password'),
      _prefs.getString(_key('webdav_password')) ?? '',
    );
    await _prefs.setString(
      _davKey('webdav_dir'),
      _prefs.getString(_key('webdav_dir')) ?? '',
    );
    await _prefs.setBool(
      _davKey('webdav_insecure'),
      _prefs.getBool(_key('webdav_insecure')) ?? false,
    );
  }

  static const String _lastRevKey = 'sync_last_rev';

  /// 读配置；[deviceId] 不存在时顺手生成一个并写回。
  ///
  /// 这一步是幂等的：同一台设备反复调用只会拿到同一个 id。
  Future<SyncConfig> load() async {
    await _migrateWebDavKeys();
    final deviceIdKey = _key('device_id');
    var deviceId = _prefs.getString(deviceIdKey) ?? '';
    if (deviceId.isEmpty) {
      deviceId = _uuid.v4();
      await _prefs.setString(deviceIdKey, deviceId);
    }
    final syncedAt = _prefs.getInt(_key('last_synced_at'));
    final subscriptionExpires = _prefs.getInt(_key('subscription_expires_at'));
    // 账号名优先读配置；配置里没有时退回空间自带的账号名。
    // 后者在「绑定账号」「老数据迁移」这些路径上是唯一可靠的来源，
    // 缺了它网盘抽屉名会退化成设备短 id，两台设备就对不上了。
    final storedAccount = _prefs.getString(_key('account_name')) ?? '';
    final accountName =
        storedAccount.trim().isNotEmpty ? storedAccount : space.accountName;
    return SyncConfig(
      mode: _readMode(),
      spaceIsLocal: space.isLocal,
      baseUrl: _prefs.getString(_key('base_url')) ?? '',
      token: _prefs.getString(_key('token')) ?? '',
      webdavUrl: _prefs.getString(_davKey('webdav_url')) ?? '',
      webdavUser: _prefs.getString(_davKey('webdav_user')) ?? '',
      webdavPassword: _prefs.getString(_davKey('webdav_password')) ?? '',
      webdavDir: _prefs.getString(_davKey('webdav_dir')) ?? '',
      webdavInsecure: _prefs.getBool(_davKey('webdav_insecure')) ?? false,
      deviceId: deviceId,
      deviceName: _prefs.getString(_key('device_name')) ?? '',
      accountName: accountName,
      lastSeq: _prefs.getInt(_key('last_seq')) ?? 0,
      lastSyncedAt: syncedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(syncedAt),
      subscriptionState: _prefs.getString(_key('subscription_state')) ?? '',
      subscriptionExpiresAt: subscriptionExpires == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(subscriptionExpires),
    );
  }

  /// 老配置里没有这个 key，默认就是官方同步 —— 升级用户的体验必须一模一样。
  SyncMode _readMode() {
    final raw = _prefs.getString(_key('mode')) ?? '';
    return raw == SyncMode.webdav.name ? SyncMode.webdav : SyncMode.server;
  }

  Future<void> saveMode(SyncMode mode) =>
      _prefs.setString(_key('mode'), mode.name);

  Future<void> saveEndpoint({
    required String baseUrl,
    required String token,
  }) async {
    await _prefs.setString(_key('base_url'), normalizeBaseUrl(baseUrl));
    await _prefs.setString(_key('token'), token.trim());
  }

  /// 保存网盘连接参数。切到网盘模式是单独一步（[saveMode]），这里只管参数。
  ///
  /// 换了网盘 / 换了目录时顺手把「上次上传的内容指纹」和「各设备文件的
  /// ETag」清掉：那两份缓存描述的都是**旧网盘**的状态。留着它们，第一次
  /// 往新网盘同步会误判「内容没变、不用传」，用户看到的就是「提示成功，
  /// 网盘里却什么都没有」。
  Future<void> saveWebDav({
    required String url,
    required String user,
    required String password,
    required String dir,
    bool insecure = false,
  }) async {
    final previousKey = _webDavKey();
    await _prefs.setString(
      _davKey('webdav_url'),
      WebDavEndpoint.normalizeBaseUrl(url),
    );
    await _prefs.setString(_davKey('webdav_user'), user.trim());
    await _prefs.setString(_davKey('webdav_password'), password);
    await _prefs.setString(
      _davKey('webdav_dir'),
      dir.trim().replaceAll(RegExp(r'^/+|/+$'), ''),
    );
    await _prefs.setBool(_davKey('webdav_insecure'), insecure);
    if (previousKey.isNotEmpty && previousKey != _webDavKey()) {
      await _prefs.remove(_key('webdav_hash'));
      await _prefs.remove(_key('webdav_etags'));
    }
  }

  /// 当前网盘配置的指纹（地址 + 账号 + 根目录 + 证书选项）。
  ///
  /// 密码不参与：同一个网盘换一次应用密码不该导致整份数据重传。
  String _webDavKey() {
    final url = _prefs.getString(_davKey('webdav_url')) ?? '';
    final user = _prefs.getString(_davKey('webdav_user')) ?? '';
    final dir = _prefs.getString(_davKey('webdav_dir')) ?? '';
    final insecure = _prefs.getBool(_davKey('webdav_insecure')) ?? false;
    if (url.isEmpty && user.isEmpty && dir.isEmpty) return '';
    return '$url|$user|$dir|$insecure';
  }

  Future<void> saveDeviceName(String name) async {
    await _prefs.setString(_key('device_name'), name.trim());
  }

  /// 记住当前登录的账号名。只影响界面文案，不参与认证。
  Future<void> saveAccountName(String name) async {
    await _prefs.setString(_key('account_name'), name.trim());
  }

  Future<void> saveProgress({
    required int lastSeq,
    required DateTime at,
  }) async {
    await _prefs.setInt(_key('last_seq'), lastSeq);
    await _prefs.setInt(_key('last_synced_at'), at.millisecondsSinceEpoch);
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
    await _prefs.setString(_key('subscription_state'), state);
    if (expiresAt == null) {
      await _prefs.remove(_key('subscription_expires_at'));
    } else {
      await _prefs.setInt(
        _key('subscription_expires_at'),
        expiresAt.millisecondsSinceEpoch,
      );
    }
  }

  Future<void> saveLastRev(String rev) async {
    await _prefs.setString(_lastRevKey, rev);
  }

  /// 网盘上各设备快照文件的 ETag 缓存（JSON 字符串）。
  ///
  /// 存它是为了**下次启动少下载**：带上 `If-None-Match`，网盘回 304 就说明
  /// 这份文件自上次合并以来没变过，直接跳过。几百 KB 的数据文件每次都重下，
  /// 在手机流量上很快就会有感觉。
  String readWebDavEtags() => _prefs.getString(_key('webdav_etags')) ?? '{}';

  Future<void> saveWebDavEtags(String value) async {
    await _prefs.setString(_key('webdav_etags'), value);
  }

  /// 上一次上传的设备快照的内容指纹。
  ///
  /// 网盘上每台设备存的是**全量快照**，改一条待办就要整份重写。用这个指纹
  /// 判断「内容真的变了吗」：什么都没变就不 PUT，省一次上传、也省网盘的
  /// 版本记录（坚果云这类会记历史版本，写太勤很快就占满）。
  String readWebDavHash() => _prefs.getString(_key('webdav_hash')) ?? '';

  Future<void> saveWebDavHash(String value) async {
    await _prefs.setString(_key('webdav_hash'), value);
  }

  /// 断开网盘同步：切回官方方式，清掉这个空间的缓存和全局网盘凭据。
  ///
  /// 凭据是全局共用的，清掉之后别的账号空间也要重填一次 —— 这正是
  /// 「断开网盘」的语义：用户不打算再用这个网盘了。只想临时切回服务器、
  /// 以后还要用网盘的，走 `saveMode(server)` 就行，凭据会留着。
  ///
  /// 官方那边的地址 / 同步码**不动**：用户很可能就是「试一下网盘，不行再切
  /// 回服务器」，把服务器配置也清掉等于逼他重新登录一次。
  Future<void> clearWebDav() async {
    await _prefs.remove(_davKey('webdav_url'));
    await _prefs.remove(_davKey('webdav_user'));
    await _prefs.remove(_davKey('webdav_password'));
    await _prefs.remove(_davKey('webdav_dir'));
    await _prefs.remove(_davKey('webdav_insecure'));
    await _prefs.remove(_key('webdav_etags'));
    await _prefs.remove(_key('webdav_hash'));
    await _prefs.setString(_key('mode'), SyncMode.server.name);
  }

  /// 断开 / 退出登录：清掉服务端端点和进度，但**保留 deviceId 和 lastRev**。
  ///
  /// 保留 deviceId 是因为「断开后重新连同一个空间」时，服务端那边还记着
  /// 这台设备的进度；换个 id 会让它变成一台新设备，墓碑压缩的判断就失真了。
  /// 网盘同步同样用它当文件名，重连会接着写同一个文件，不会在网盘上留一堆
  /// 孤儿快照。
  ///
  /// 保留 lastRev 是给 HLC 用的：它记录本机生成过的最大版本戳，清掉之后
  /// 重启会从 0 起算，一旦设备时钟被回拨过，新戳可能比云端旧记录还小，
  /// 推送就会被判成冲突、让旧数据盖回来。这两个 key 都不含账号隐私。
  Future<void> clearEndpoint() async {
    await _prefs.remove(_key('base_url'));
    await _prefs.remove(_key('token'));
    await _prefs.remove(_key('device_name'));
    await _prefs.remove(_key('account_name'));
    await _prefs.remove(_key('last_seq'));
    await _prefs.remove(_key('last_synced_at'));
    // 订阅跟着账号走：留着会让换账号后一上来就显示别人的剩余天数。
    await _prefs.remove(_key('subscription_state'));
    await _prefs.remove(_key('subscription_expires_at'));
    // 数据密钥也一起清：断开/退出之后这台设备不该还留着能解密云端数据的钥匙。
    // 重新登录时用口令再解一次，成本只是输一次密码。
    await clearCipher();
  }

  // ---------------------------------------------------------- 数据加密（E2EE）

  /// 本空间的数据密钥（base64）。空串表示没开加密。
  ///
  /// 存在应用私有目录里，和 token 同一层保护级别：能读到 prefs，本来也就
  /// 能读到本地数据库。这里防的是**服务端**，不是防本机别的应用。
  String readDekBase64() => _prefs.getString(_key('e2ee_dek')) ?? '';

  /// 本空间开没开加密。
  bool get e2eeEnabled => readDekBase64().isNotEmpty;

  /// 服务端说这个账号开了加密（本机可能还没有钥匙）。
  ///
  /// 和 [e2eeEnabled] 的区别：后者表示「这台设备能解密」，前者只表示
  /// 「云端是密文」。新设备登录后还没输密码解锁时，就是 remote=true、
  /// enabled=false —— 界面据此显示「已加密，未解锁」，而不是「未开启」。
  bool get remoteE2ee => _prefs.getBool(_key('e2ee_remote')) ?? false;

  Future<void> saveRemoteE2ee(bool value) =>
      _prefs.setBool(_key('e2ee_remote'), value);

  /// 加密所用的 KEK 派生参数（重新包裹 DEK 时不用再问服务端）。
  String readKdfSalt() => _prefs.getString(_key('e2ee_kdf_salt')) ?? '';

  int readKdfIterations() => _prefs.getInt(_key('e2ee_kdf_iters')) ?? 0;

  /// 当前空间的加解密器；没开加密返回 null。
  ///
  /// 包一层 try：prefs 里的值被手改成脏数据时，宁可当「没开加密」，
  /// 也不要让每次同步都崩在 base64 解码上。
  SyncCrypto? get cipher {
    final raw = readDekBase64();
    if (raw.isEmpty) return null;
    try {
      return SyncCrypto.fromBase64(raw);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveCipher({
    required String dekBase64,
    required String kdfSalt,
    required int kdfIterations,
  }) async {
    await _prefs.setString(_key('e2ee_dek'), dekBase64);
    await _prefs.setString(_key('e2ee_kdf_salt'), kdfSalt);
    await _prefs.setInt(_key('e2ee_kdf_iters'), kdfIterations);
  }

  /// 退出登录 / 换账号时清掉，和 token 一起走。
  Future<void> clearCipher() async {
    await _prefs.remove(_key('e2ee_dek'));
    await _prefs.remove(_key('e2ee_kdf_salt'));
    await _prefs.remove(_key('e2ee_kdf_iters'));
    await _prefs.remove(_key('e2ee_remote'));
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

/// 把 ETag 缓存解析成 `文件名 → (etag, size)`。
///
/// 单独拿出来是为了容错：这个值存在 SharedPreferences 里，可能因为版本升级
/// 或手改变成脏数据，解析失败就当没有缓存，最多多下载一次。
Map<String, ({String etag, int size})> parseWebDavEtags(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return <String, ({String etag, int size})>{};
    final result = <String, ({String etag, int size})>{};
    for (final entry in decoded.entries) {
      final value = entry.value;
      if (value is! Map) continue;
      result['${entry.key}'] = (
        etag: '${value['etag'] ?? ''}',
        size: value['size'] is num ? (value['size'] as num).toInt() : 0,
      );
    }
    return result;
  } catch (_) {
    return <String, ({String etag, int size})>{};
  }
}

String encodeWebDavEtags(Map<String, ({String etag, int size})> value) =>
    jsonEncode(<String, Object>{
      for (final entry in value.entries)
        entry.key: <String, Object>{
          'etag': entry.value.etag,
          'size': entry.value.size,
        },
    });
