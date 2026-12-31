import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'sync_crypto.dart';
import 'sync_exception.dart';

// 异常定义搬到 `sync_exception.dart` 了：网盘同步也要抛同一种异常。
// 这里 export 出去，所有 `import 'sync_client.dart'` 的旧代码不用改。
export 'sync_exception.dart';

/// 同步接口返回的一条变更。
class RemoteChange {
  const RemoteChange({
    required this.seq,
    required this.kind,
    required this.id,
    required this.rev,
    required this.deleted,
    required this.payload,
  });

  final int seq;
  final String kind;
  final String id;
  final String rev;
  final bool deleted;
  final Map<String, dynamic> payload;

  static RemoteChange? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final kind = '${raw['kind'] ?? ''}'.trim();
    final id = '${raw['id'] ?? ''}'.trim();
    if (kind.isEmpty || id.isEmpty) return null;
    final payload = raw['payload'];
    return RemoteChange(
      seq: _int(raw['seq']),
      kind: kind,
      id: id,
      rev: '${raw['rev'] ?? ''}',
      deleted: raw['deleted'] == true,
      payload: payload is Map ? Map<String, dynamic>.from(payload) : const {},
    );
  }

  static int _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }
}

/// 准备推送的一条本地变更。
class LocalChange {
  const LocalChange({
    required this.kind,
    required this.id,
    required this.rev,
    required this.deleted,
    required this.payload,
  });

  final String kind;
  final String id;
  final String rev;
  final bool deleted;
  final Map<String, dynamic> payload;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'kind': kind,
        'id': id,
        'rev': rev,
        'deleted': deleted,
        'payload': payload,
      };
}

/// push 的结果。
class PushOutcome {
  const PushOutcome({
    required this.accepted,
    required this.conflicts,
    required this.lastSeq,
  });

  /// 被服务端接受的 id。
  final List<String> accepted;

  /// 服务端已有更新版本的行，客户端要接受服务端的那一份。
  final List<RemoteChange> conflicts;

  /// 服务端当前最新的变更序号。
  final int lastSeq;
}

/// pull 的结果。
class PullOutcome {
  const PullOutcome({
    required this.changes,
    required this.nextSeq,
    required this.hasMore,
  });

  final List<RemoteChange> changes;
  final int nextSeq;
  final bool hasMore;
}

/// 专业版订阅状态。
///
/// 状态和剩余天数**都由服务端算**，这里只负责搬运和展示，不在客户端用
/// `expiresAt` 重算一遍：两边时钟或时区差一点，就会出现「界面说到期、
/// 服务端还能推」这种自相矛盾的画面。
class SyncSubscription {
  const SyncSubscription({
    required this.plan,
    required this.state,
    required this.expiresAt,
    required this.daysLeft,
    required this.canPush,
  });

  /// `official`（官方空间，可能有效也可能过期）/ `free`。
  final String plan;

  /// `trial`（试用中）/ `active`（已开通）/ `grace`（过期但仍能读）/
  /// `expired`（已停写）。
  final String state;

  /// 到期时间；null 表示从未开通。
  final DateTime? expiresAt;

  /// 剩余天数：有效期是订阅剩余，宽限期是「还能写几天」。
  final int daysLeft;

  /// 还能不能往上推。**拉取永远可以**，所以没有对应的 canPull。
  final bool canPush;

  /// 试用中或已开通 —— 界面上统一按「有效」显示。
  bool get isActive => state == 'trial' || state == 'active';

  /// 刚过期，还能读不能写。
  bool get inGrace => state == 'grace';

  /// 彻底过期。
  bool get isExpired => state == 'expired';

  /// 永久授权：服务端把到期时间写成 2100 年（`PERMANENT_UNTIL`）。
  ///
  /// 用剩余天数判断而不是直接比年份：服务端和本地时钟有偏差也没关系。
  /// 阈值取 5000 天 —— 比兑换码允许的最长档（3650 天）大，又远小于
  /// 永久对应的两万六千多天，两边都不会误判。
  bool get isPermanent => daysLeft > 5000;

  /// 快到期了（≤7 天），界面上用醒目颜色提醒续费。
  bool get expiringSoon => isActive && daysLeft <= 7;

  /// 到期日的展示文案，例如 `2027-03-03`。
  ///
  /// 界面一律显示到期日，不显示「剩余 N 天」：剩余天数是向上取整算出来的
  /// （见 [SyncConfig.cachedDaysLeft]），开通之后、到期时刻的那个钟点之前
  /// 会整整一天不动，看起来像「天数没扣」。到期日是绝对时间，不会引起这种误会。
  String? get expiryDateText {
    final at = expiresAt;
    if (at == null) return null;
    final local = at.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '${local.year}-$month-$day';
  }

  /// 到期日的短文案，例如 `03-03`：徽章这种宽度紧的地方用。
  String? get expiryShortText => expiryDateText?.substring(5);

  static SyncSubscription? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final state = '${raw['state'] ?? ''}'.trim();
    if (state.isEmpty) return null;
    final ms = _int(raw['expiresAt']);
    return SyncSubscription(
      plan: '${raw['plan'] ?? 'official'}'.trim(),
      state: state,
      expiresAt: ms > 0 ? DateTime.fromMillisecondsSinceEpoch(ms) : null,
      daysLeft: _int(raw['daysLeft']),
      canPush: raw['canPush'] == true,
    );
  }

  static int _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }
}

/// 一个购买档位。
class BillingPlan {
  const BillingPlan({
    required this.days,
    required this.amountCents,
    required this.label,
  });

  final int days;

  /// 金额（分）。用分而不是浮点：金额参与展示和核对，不该有精度误差。
  final int amountCents;

  /// 「月付」/「年付」。
  final String label;

  /// 给人看的价格文案，例如 `¥8`。
  String get priceText {
    if (amountCents % 100 == 0) return '¥${amountCents ~/ 100}';
    return '¥${(amountCents / 100).toStringAsFixed(2)}';
  }

  static BillingPlan? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final days = _int(raw['days']);
    if (days <= 0) return null;
    return BillingPlan(
      days: days,
      amountCents: _int(raw['amountCents']),
      label: '${raw['label'] ?? ''}'.trim(),
    );
  }

  static int _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }
}

/// 购买页需要的服务端配置：价格、收款码、提示语。
class BillingConfig {
  const BillingConfig({
    required this.payQrUrl,
    required this.plans,
    required this.hint,
  });

  /// 收款码图片地址；空串表示服务端没配，界面上只显示金额和订单号。
  final String payQrUrl;
  final List<BillingPlan> plans;
  final String hint;

  static BillingConfig fromJson(Map<String, dynamic> data) {
    final raw = data['plans'];
    return BillingConfig(
      payQrUrl: '${data['payQrUrl'] ?? ''}'.trim(),
      hint: '${data['hint'] ?? ''}'.trim(),
      plans: <BillingPlan>[
        if (raw is List)
          for (final item in raw)
            if (BillingPlan.tryParse(item) case final plan?) plan,
      ],
    );
  }
}

/// 一笔购买订单。
class BillingOrder {
  const BillingOrder({
    required this.id,
    required this.days,
    required this.amountCents,
    required this.status,
    required this.shortCode,
    this.expiresAt,
    this.paidAt,
    this.reused = false,
  });

  final String id;
  final int days;
  final int amountCents;

  /// `pending`（等付款）/ `submitted`（已点「我已付款」）/ `paid` / `expired`。
  final String status;

  /// 用户要填在支付备注里的短码。
  final String shortCode;

  final DateTime? expiresAt;
  final DateTime? paidAt;

  /// 复用了之前那张还没关的单（用户重复点「开通」）。
  final bool reused;

  bool get isPaid => status == 'paid';
  bool get isClosed => status == 'expired';

  /// 给人看的价格文案，例如 `¥8`。
  String get priceText {
    if (amountCents % 100 == 0) return '¥${amountCents ~/ 100}';
    return '¥${(amountCents / 100).toStringAsFixed(2)}';
  }

  static BillingOrder fromJson(Map<String, dynamic> data) {
    final id = '${data['id'] ?? ''}'.trim();
    if (id.isEmpty) {
      throw const SyncApiException('服务端没有返回订单号');
    }
    return BillingOrder(
      id: id,
      days: BillingPlan._int(data['days']),
      amountCents: BillingPlan._int(data['amountCents']),
      status: '${data['status'] ?? 'pending'}'.trim(),
      shortCode: '${data['shortCode'] ?? ''}'.trim(),
      expiresAt: _time(data['expiresAt']),
      paidAt: _time(data['paidAt']),
      reused: data['reused'] == true,
    );
  }

  static DateTime? _time(Object? value) {
    final ms = BillingPlan._int(value);
    return ms > 0 ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
  }
}

/// 服务端概况，设置页用来显示「云端有多少条」。
class SyncServerStatus {
  const SyncServerStatus({
    required this.records,
    required this.changes,
    required this.devices,
    required this.lastSeq,
    this.subscription,
  });

  final int records;
  final int changes;
  final int devices;
  final int lastSeq;

  /// 专业版状态。老部署的服务端不返回这个字段，所以允许为空。
  final SyncSubscription? subscription;
}

/// 新建空间的结果。
class CreatedSpace {
  const CreatedSpace({
    required this.token,
    required this.spaceId,
    required this.name,
  });

  /// 同步码，App 里直接存下来。
  final String token;
  final String spaceId;
  final String name;
}

/// 一个还没被扫走的一次性配对码。
class PairTicket {
  const PairTicket({
    required this.code,
    required this.expiresAt,
    required this.url,
  });

  final String code;
  final DateTime expiresAt;

  /// 服务地址，二维码里会带上，扫码端不用再手填。
  final String url;
}

/// 用配对码换到的结果。
class ClaimedSpace {
  const ClaimedSpace({required this.token, required this.spaceId});

  final String token;
  final String spaceId;
}

/// 账号登录 / 注册 / 绑定 / 找回密码的结果。
///
/// `token` 是这台设备自己的同步凭据（服务端一设备一 token）。以后调
/// `/sync/*` 就用它，和旧版手填的同步码是同一种东西 —— 所以同步引擎
/// 完全不用改，存进 [SyncStore] 就能接着跑。
class AccountSession {
  const AccountSession({
    required this.username,
    required this.spaceId,
    required this.token,
    this.e2ee = false,
    this.dekWrapped = '',
    this.kdfSalt = '',
    this.kdfIterations = 0,
    this.dekBase64 = '',
  });

  final String username;
  final String spaceId;
  final String token;

  /// 这个账号的空间是否已开启端到端加密。
  final bool e2ee;

  /// 服务端存的「被口令包裹的 DEK」。解包需要用户口令，服务端解不开。
  final String dekWrapped;

  /// 包裹 DEK 用的 PBKDF2 盐与迭代次数。
  final String kdfSalt;
  final int kdfIterations;

  /// 本次调用顺带解出来的 DEK（base64）。空串表示「没拿到」——
  /// 例如加密空间但这台设备没有旧密钥（邮箱重置后的新设备）。
  final String dekBase64;

  AccountSession copyWith({
    String? dekBase64,
    bool? e2ee,
  }) {
    return AccountSession(
      username: username,
      spaceId: spaceId,
      token: token,
      e2ee: e2ee ?? this.e2ee,
      dekWrapped: dekWrapped,
      kdfSalt: kdfSalt,
      kdfIterations: kdfIterations,
      dekBase64: dekBase64 ?? this.dekBase64,
    );
  }

  static AccountSession fromJson(Map<String, dynamic> data) {
    final username = '${data['username'] ?? ''}'.trim();
    final token = '${data['token'] ?? ''}'.trim();
    if (username.isEmpty || token.isEmpty) {
      throw const SyncApiException('服务端没有返回账号信息，确认地址指向的是同步服务');
    }
    final rawIterations = data['kdfIterations'];
    final kdfIterations = rawIterations is int
        ? rawIterations
        : rawIterations is num
            ? rawIterations.toInt()
            : int.tryParse('${rawIterations ?? ''}') ?? 0;
    return AccountSession(
      username: username,
      spaceId: '${data['spaceId'] ?? ''}',
      token: token,
      e2ee: data['e2ee'] == true || data['e2ee'] == 1,
      dekWrapped: '${data['dekWrapped'] ?? ''}',
      kdfSalt: '${data['kdfSalt'] ?? ''}',
      kdfIterations: kdfIterations,
    );
  }
}

/// 账号的 PBKDF2 参数（公开值，泄漏无害）。
///
/// 老服务端没有 `/account/kdf`，[SyncClient.fetchKdf] 会返回 null，客户端
/// 退回「明文口令登录」—— 老部署本来也没有加密能力，只能这样。
class KdfParams {
  const KdfParams({
    required this.salt,
    required this.iterations,
    this.e2ee = false,
    this.dekWrapped = '',
    this.kdfSalt = '',
    this.kdfIterations = 0,
  });

  final String salt;
  final int iterations;

  /// 这个账号的空间是否已开启加密。
  final bool e2ee;

  /// 下面三个只在「拿着 token 查自己」时才有值；按用户名公开查时是空的。
  final String dekWrapped;
  final String kdfSalt;
  final int kdfIterations;
}

/// 开启加密后拿到的新密钥材料，交给 [SyncStore] 保管。
class E2eeMaterial {
  const E2eeMaterial({
    required this.dekBase64,
    required this.kdfSalt,
    required this.kdfIterations,
  });

  final String dekBase64;
  final String kdfSalt;
  final int kdfIterations;
}

/// 账号下的一台设备。
class AccountDevice {
  const AccountDevice({
    required this.deviceName,
    required this.createdAt,
    required this.current,
    required this.revoked,
  });

  final String deviceName;
  final DateTime? createdAt;

  /// 是不是当前这台设备。
  final bool current;

  /// 已经退出登录 / 被吊销的凭据。
  final bool revoked;

  static AccountDevice fromJson(Map<String, dynamic> data) {
    final rawMs = data['createdAt'];
    final ms = rawMs is int
        ? rawMs
        : (rawMs is num
            ? rawMs.toInt()
            : int.tryParse('${rawMs ?? ''}') ?? 0);
    return AccountDevice(
      deviceName: '${data['deviceName'] ?? ''}'.trim(),
      createdAt: ms > 0 ? DateTime.fromMillisecondsSinceEpoch(ms) : null,
      current: data['current'] == true,
      revoked: data['revoked'] == true,
    );
  }
}

/// `/account/me` 的结果。
class AccountInfo {
  const AccountInfo({
    required this.username,
    required this.spaceId,
    required this.devices,
    this.email = '',
    this.emailVerified = false,
    this.subscription,
  });

  final String username;
  final String spaceId;
  final List<AccountDevice> devices;

  /// 已绑定的邮箱；空串表示还没绑。
  final String email;

  /// 邮箱是否已验证过。未验证的邮箱不能用来找回密码。
  final bool emailVerified;

  /// 专业版状态。老部署的服务端不返回这个字段，所以允许为空。
  final SyncSubscription? subscription;

  static AccountInfo fromJson(Map<String, dynamic> data) {
    final raw = data['devices'];
    return AccountInfo(
      username: '${data['username'] ?? ''}'.trim(),
      spaceId: '${data['spaceId'] ?? ''}',
      email: '${data['email'] ?? ''}'.trim(),
      emailVerified: data['emailVerified'] == true,
      subscription: SyncSubscription.tryParse(data['subscription']),
      devices: <AccountDevice>[
        if (raw is List)
          for (final item in raw)
            if (item is Map) AccountDevice.fromJson(Map<String, dynamic>.from(item)),
      ],
    );
  }
}

/// 创建 [SyncClient] 的工厂。测试里换成带 MockClient 的版本；生产环境
/// 不传，走默认实现。
typedef SyncClientFactory = SyncClient Function(String baseUrl, String token);

/// 极简的同步 HTTP 客户端。
///
/// 只做「发请求 / 解 JSON / 把错误翻译成人话」，不含任何业务判断 ——
/// 冲突怎么裁决、哪些行该推，都在 `sync_service.dart` 里。
///
/// 复用同一个 [http.Client] 实例：它内部会保持 keep-alive。
/// 这一点对这项目很重要：到 Cloudflare 的握手要几百毫秒，
/// 每转一次都新建连接会让同步慢到没法用。
class SyncClient {
  SyncClient({
    required String baseUrl,
    required String token,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  })  : _baseUrl = baseUrl,
        _token = token,
        _client = client ?? http.Client();

  final String _baseUrl;
  final String _token;
  final http.Client _client;
  final Duration timeout;

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = Uri.parse(_baseUrl);
    return base.replace(
      path: '${base.path}$path',
      queryParameters: query,
    );
  }

  Map<String, String> get _headers => <String, String>{
        'Authorization': 'Bearer $_token',
        'Content-Type': 'application/json; charset=utf-8',
        'Accept': 'application/json',
      };

  /// 测试连通性，顺便验证 token。
  Future<SyncServerStatus> status() async {
    final data = await _get('/sync/status');
    return SyncServerStatus(
      records: _asInt(data['records']),
      changes: _asInt(data['changes']),
      devices: _asInt(data['devices']),
      lastSeq: _asInt(data['lastSeq']),
      subscription: SyncSubscription.tryParse(data['subscription']),
    );
  }

  /// 新建一个空间，拿回同步码。
  ///
  /// 这是不需要账号的老接口，新版 App 不再调用（注册走 [register]）。
  /// 服务端可能已经用 `REGISTRATION_OPEN=0` 把它关掉，届时会返回 403。
  Future<CreatedSpace> createSpace({String name = ''}) async {
    final data = await _send(
      () => _client.post(
        _uri('/space/create'),
        headers: const <String, String>{
          'Content-Type': 'application/json; charset=utf-8',
          'Accept': 'application/json',
        },
        body: utf8.encode(jsonEncode(<String, String>{'name': name})),
      ),
    );
    final token = '${data['token'] ?? ''}'.trim();
    if (token.isEmpty) {
      throw const SyncApiException('服务端没有返回同步码，确认地址指向的是同步服务');
    }
    return CreatedSpace(
      token: token,
      spaceId: '${data['spaceId'] ?? ''}',
      name: '${data['name'] ?? ''}',
    );
  }

  /// 生成一个一次性配对码，用来给另一台设备扫码。
  Future<PairTicket> createPairTicket() async {
    final data = await _post('/pair/create', const <String, dynamic>{});
    final code = '${data['code'] ?? ''}'.trim();
    if (code.isEmpty) {
      throw const SyncApiException('服务端没有返回配对码');
    }
    final expires = _asInt(data['expiresAt']);
    return PairTicket(
      code: code,
      expiresAt: expires > 0
          ? DateTime.fromMillisecondsSinceEpoch(expires)
          : DateTime.now().add(const Duration(minutes: 5)),
      url: '${data['url'] ?? _baseUrl}',
    );
  }

  /// 用配对码换一枚本设备的 token。不需要现有凭据，所以是静态方法：
  /// 新设备还没配置。
  ///
  /// [deviceId] / [deviceName] 传了的话，服务端会把新 token 记在这台设备
  /// 名下 —— 一设备一 token，以后可以单独吊销。
  static Future<ClaimedSpace> claimPairCode({
    required String baseUrl,
    required String code,
    String deviceId = '',
    String deviceName = '',
  }) async {
    final client = SyncClient(baseUrl: baseUrl, token: '');
    try {
      final data = await client._send(
        () => client._client.post(
          client._uri('/pair/claim'),
          headers: const <String, String>{
            'Content-Type': 'application/json; charset=utf-8',
            'Accept': 'application/json',
          },
          body: utf8.encode(jsonEncode(<String, String>{
            'code': code,
            if (deviceId.trim().isNotEmpty) 'deviceId': deviceId.trim(),
            if (deviceName.trim().isNotEmpty) 'deviceName': deviceName.trim(),
          })),
        ),
      );
      final token = '${data['token'] ?? ''}'.trim();
      if (token.isEmpty) {
        throw const SyncApiException('配对码无效或已过期');
      }
      return ClaimedSpace(
        token: token,
        spaceId: '${data['spaceId'] ?? ''}',
      );
    } finally {
      client.close();
    }
  }

  // ---------------------------------------------------------------- 账号

  /// 服务端是否支持 verifier 登录（`/account/kdf`）。
  /// null = 还没探测过。老服务端探测一次之后就不再试。
  bool? _kdfSupported;

  /// 账密的 PBKDF2 参数。老服务端（没有这个接口）返回 null。
  ///
  /// 传 [identifier] 查「账号或邮箱」对应的账号（含 `@` 当邮箱，由服务端
  /// 判定）；[username] 是旧叫法，保留给没改过来的调用点，两者只取一个。
  /// 都不传则查「当前 token 对应的账号」。
  Future<KdfParams?> fetchKdf({
    String identifier = '',
    String username = '',
  }) async {
    final key = identifier.trim().isNotEmpty
        ? identifier.trim()
        : username.trim();
    if (key.isEmpty && _token.trim().isEmpty) return null;
    try {
      final query = <String, String>{
        if (key.isNotEmpty) 'identifier': key,
        // 老服务端只认 username：同值再带一份，避免它在取盐这一步就回 401。
        if (key.isNotEmpty) 'username': key,
      };
      // 登录前这台客户端还没有 token：别发 `Authorization: Bearer `（空值），
      // 有的服务端会把它当成一次失败的鉴权，直接回 401。
      final data = _token.trim().isEmpty
          ? await _send(
              () => _client.get(
                _uri('/account/kdf', query),
                headers: const <String, String>{'Accept': 'application/json'},
              ),
            )
          : await _get('/account/kdf', query);
      _kdfSupported = true;
      final salt = '${data['salt'] ?? ''}'.trim();
      final iterations = _asInt(data['iterations'], fallback: 0);
      if (salt.isEmpty || iterations <= 0) return null;
      final kdfIterations = _asInt(data['kdfIterations'], fallback: 0);
      return KdfParams(
        salt: salt,
        iterations: iterations,
        e2ee: data['e2ee'] == true || data['e2ee'] == 1,
        dekWrapped: '${data['dekWrapped'] ?? ''}',
        kdfSalt: '${data['kdfSalt'] ?? ''}',
        kdfIterations: kdfIterations,
      );
    } on SyncApiException catch (error) {
      if (error.statusCode == 404) {
        _kdfSupported = false;
        return null;
      }
      rethrow;
    }
  }

  /// 用口令解出这次登录拿到的 DEK。没开加密就原样返回。
  Future<AccountSession> _unlock(AccountSession session, String password) async {
    if (!session.e2ee) return session;
    if (session.dekWrapped.isEmpty ||
        session.kdfSalt.isEmpty ||
        session.kdfIterations <= 0) {
      // 服务端说加密了但没给密钥材料（老服务端 / 邮箱重置后的新设备）：
      // 让用户先登进去，同步时会提示「需要另一台设备解锁」，不要把登录堵死。
      return session;
    }
    final dek = await SyncCrypto.unwrapDek(
      wrapped: session.dekWrapped,
      password: password,
      kdfSalt: session.kdfSalt,
      kdfIterations: session.kdfIterations,
    );
    if (dek == null) {
      throw const SyncApiException('密码验证通过，但解不开加密数据：请用另一台已登录的设备恢复');
    }
    return session.copyWith(dekBase64: base64Encode(dek));
  }

  /// 已登录状态下「解锁」这台设备：用口令解开服务端存的 wrappedDEK。
  ///
  /// 用在「换了设备 / 重装 App，登录时没拿到钥匙」的场景。
  Future<E2eeMaterial> unlockWithPassword(String password) async {
    final kdf = await fetchKdf();
    if (kdf == null) {
      throw const SyncApiException('服务端还不支持数据加密，先升级服务端再试');
    }
    if (!kdf.e2ee || kdf.dekWrapped.isEmpty) {
      throw const SyncApiException('这个账号还没有开启数据加密');
    }
    final dek = await SyncCrypto.unwrapDek(
      wrapped: kdf.dekWrapped,
      password: password,
      kdfSalt: kdf.kdfSalt,
      kdfIterations: kdf.kdfIterations,
    );
    if (dek == null) {
      throw const SyncApiException('密码不正确，解不开加密数据');
    }
    return E2eeMaterial(
      dekBase64: base64Encode(dek),
      kdfSalt: kdf.kdfSalt,
      kdfIterations: kdf.kdfIterations,
    );
  }

  /// 注册新账号。服务端会把「建空间 + 建账号 + 发第一枚 token」一次做完。
  ///
  /// 新账号**默认开启端到端加密**：客户端生成 DEK、用口令包一份给服务端，
  /// 口令本身（以及它的等价物以外的任何东西）都不上行。老服务端没有
  /// verifier 接口时退回明文口令注册（它会看到密码，但老部署也没有
  /// 加密能力，只能这样；界面随后不会显示「已加密」）。
  ///
  /// [email] / [emailCode] 是注册前通过 [sendSignupCode] 发到邮箱的验证码：
  /// 服务端核过才建号，并把邮箱一起绑上；核不过就什么都不留。绑上的邮箱
  /// 也是以后忘记密码时唯一的找回途径。
  Future<AccountSession> register({
    required String username,
    required String password,
    required String deviceId,
    required String deviceName,
    String email = '',
    String emailCode = '',
  }) async {
    final supported = _kdfSupported ??
        (await fetchKdf(username: '__probe__') != null);
    if (!supported) {
      final data = await _post('/account/register', <String, dynamic>{
        'username': username,
        'password': password,
        'deviceId': deviceId,
        'deviceName': deviceName,
        if (email.trim().isNotEmpty) 'email': email.trim(),
        if (emailCode.trim().isNotEmpty) 'emailCode': emailCode.trim(),
      });
      return AccountSession.fromJson(data);
    }

    final verifierSalt = SyncCrypto.randomSalt();
    final iterations = SyncCrypto.defaultIterations;
    final verifier = await SyncCrypto.verifier(
      password: password,
      salt: verifierSalt,
      iterations: iterations,
    );
    final dek = SyncCrypto.generateDek();
    final kdfSalt = SyncCrypto.randomSalt();
    final wrapped = await SyncCrypto.wrapDek(
      dek: dek,
      password: password,
      kdfSalt: kdfSalt,
      kdfIterations: iterations,
    );
    final data = await _post('/account/register', <String, dynamic>{
      'username': username,
      'verifier': verifier,
      'salt': verifierSalt,
      'iterations': iterations,
      'deviceId': deviceId,
      'deviceName': deviceName,
      'dekWrapped': wrapped,
      'kdfSalt': kdfSalt,
      'kdfIterations': iterations,
      if (email.trim().isNotEmpty) 'email': email.trim(),
      if (emailCode.trim().isNotEmpty) 'emailCode': emailCode.trim(),
    });
    final session = AccountSession.fromJson(data);
    if (!session.e2ee) {
      // 服务端没接受加密参数（极少见：版本不匹配或写入失败）。带着一把
      // 服务端不认识的密钥继续同步，只会让两台设备各读各的，不如当场报错。
      throw const SyncApiException('服务端没有保存加密参数，请先升级服务端再注册');
    }
    return session.copyWith(dekBase64: base64Encode(dek));
  }

  /// 注册前给邮箱发 6 位验证码。
  ///
  /// 不建账号、不动同步空间：服务端只记下这次验证码，等注册时和
  /// email + code 一起核验。
  Future<void> sendSignupCode(String email) async {
    await _post('/account/signup/code', <String, dynamic>{'email': email});
  }

  /// 登录：换一枚本设备的 token，同一设备之前那枚会被服务端作废。
  ///
  /// [identifier] 可以是用户名，也可以是注册时用的邮箱（含 `@` 由服务端
  /// 判断）—— 用户忘了用户名也能靠邮箱进来。
  ///
  /// **口令不出设备**：先向服务端要这个账号的 PBKDF2 盐（公开值），在本地
  /// 算出 verifier 再上行。服务端能验证「是不是本人」，但拿不到口令，
  /// 也就推导不出解数据的密钥。老服务端没有 `/account/kdf` 时退回明文
  /// 口令登录 —— 那种部署本来也没有加密能力。
  Future<AccountSession> login({
    required String identifier,
    required String password,
    required String deviceId,
    required String deviceName,
  }) async {
    final kdf = await fetchKdf(identifier: identifier);
    // identifier 之外再带一份 username（同值）：老服务端只读 username，
    // 新服务端优先读 identifier，两边都能落到同一个账号上。
    final credential = <String, dynamic>{
      'identifier': identifier,
      'username': identifier,
      'deviceId': deviceId,
      'deviceName': deviceName,
    };
    final AccountSession session;
    if (kdf == null) {
      final data = await _post('/account/login', <String, dynamic>{
        ...credential,
        'password': password,
      });
      session = AccountSession.fromJson(data);
    } else {
      final verifier = await SyncCrypto.verifier(
        password: password,
        salt: kdf.salt,
        iterations: kdf.iterations,
      );
      final data = await _post('/account/login', <String, dynamic>{
        ...credential,
        'verifier': verifier,
      });
      session = AccountSession.fromJson(data);
    }
    return _unlock(session, password);
  }

  /// 把当前这台设备连着的空间绑定到账号（老用户迁移）。
  ///
  /// 用的是**现有的同步码**做认证，所以不需要先登录。账号建好后请立刻
  /// 验证邮箱（[setEmail] + [verifyEmail]）—— 邮箱是忘记密码时唯一的找回
  /// 途径，绑不上就等于少一条后路。
  Future<AccountSession> bindAccount({
    required String username,
    required String password,
    required String deviceId,
    required String deviceName,
  }) async {
    final data = await _post('/account/bind', <String, dynamic>{
      'username': username,
      'password': password,
      'deviceId': deviceId,
      'deviceName': deviceName,
    });
    return AccountSession.fromJson(data);
  }

  /// 吊销当前这枚 token。服务端失败也不该拦住本地退出。
  Future<void> logout() async {
    await _post('/account/logout', const <String, dynamic>{});
  }

  /// 注销账号：连同它的同步空间一起从服务端删掉。
  ///
  /// 这是唯一能销毁云端空间的入口，所以要求再输一次密码。成功后服务端
  /// 立刻释放用户名，本地登录状态由调用方清（见账号安全页）。
  ///
  /// 支持 verifier 的服务端上只上行验证子，口令不出设备。
  Future<void> deleteAccount({required String password}) async {
    final kdf = await fetchKdf();
    if (kdf == null) {
      await _post('/account/delete', <String, dynamic>{'password': password});
      return;
    }
    await _post('/account/delete', <String, dynamic>{
      'verifier': await SyncCrypto.verifier(
        password: password,
        salt: kdf.salt,
        iterations: kdf.iterations,
      ),
    });
  }

  /// 账号信息和设备列表。
  Future<AccountInfo> me() async {
    final data = await _get('/account/me');
    return AccountInfo.fromJson(data);
  }

  /// 用兑换码开通 / 续期专业版。
  ///
  /// 一个码只能用一次；重复兑换服务端会回 409，这里直接抛出那句人话。
  /// 老部署的服务端没有这个接口（返回 404），会走通用的「找不到同步接口」。
  Future<SyncSubscription> redeem(String code) async {
    final data = await _post('/account/redeem', <String, dynamic>{
      'code': code,
    });
    final subscription = SyncSubscription.tryParse(data);
    if (subscription == null) {
      throw const SyncApiException('服务端没有返回订阅信息，确认地址指向的是新版同步服务');
    }
    return subscription;
  }

  // ---------------------------------------------------------------- 购买

  /// 价格、收款码、提示语。都从服务端拿，改价格不用发新版 App。
  Future<BillingConfig> billingConfig() async {
    return BillingConfig.fromJson(await _get('/billing/config'));
  }

  /// 下一单。
  ///
  /// 服务端可能直接复用一张还没关的单（`reused` 为 true）—— 用户重复点
  /// 「开通」不该在后台堆一屏订单。
  Future<BillingOrder> createOrder(int days) async {
    final data = await _post('/billing/order', <String, dynamic>{
      'days': days,
    });
    return BillingOrder.fromJson(data);
  }

  /// 查订单状态。购买页靠它轮询「有没有被核销」。
  Future<BillingOrder> getOrder(String id) async {
    return BillingOrder.fromJson(await _get('/billing/order/$id'));
  }

  /// 用户点「我已付款」：把单子推到 submitted，等你核对。
  Future<BillingOrder> submitOrder(String id) async {
    final data = await _post(
      '/billing/order/$id/submit',
      const <String, dynamic>{},
    );
    return BillingOrder.fromJson(data);
  }

  /// 用户点错了「我已付款」：撤回提交，退回待付款。
  ///
  /// 订单号和备注短码不变，服务端会重新给 30 分钟付款窗口；已经核销的
  /// 单返回 `paid`，由调用方切到「已开通」。
  Future<BillingOrder> reopenOrder(String id) async {
    final data = await _post(
      '/billing/order/$id/reopen',
      const <String, dynamic>{},
    );
    return BillingOrder.fromJson(data);
  }

  /// 查「我手上还有没有没结的单」，没有返回 null。
  ///
  /// 购买页重新进入时靠它接回「已付款、等确认」的状态 —— 否则用户退出页面
  /// 再进来，只会看到「账号还没开通」，像是钱被吞了。
  ///
  /// 服务端只返回 `submitted` 和未超时的 `pending`；老部署没有这个接口时
  /// 由调用方把 404 当成「没有未结的单」。
  Future<BillingOrder?> currentOrder() async {
    final data = await _get('/billing/order/current');
    final raw = data['order'];
    if (raw is! Map) return null;
    return BillingOrder.fromJson(Map<String, dynamic>.from(raw));
  }

  /// 改密码。
  ///
  /// 已登录设备**不需要**旧密码：手上这枚 token 已经是全权凭据。传了
  /// [oldPassword] 就会顺手校验一次，填错直接报「旧密码不正确」。
  ///
  /// 开了加密的空间还要把 DEK 用新口令重包一遍（[dekBase64] 传本机的
  /// DEK）。不重包的话，下次登录用新口令就打不开旧密钥了。
  Future<void> changePassword({
    required String newPassword,
    String oldPassword = '',
    String dekBase64 = '',
  }) async {
    final kdf = await fetchKdf();
    if (kdf == null) {
      await _post('/account/password', <String, dynamic>{
        'newPassword': newPassword,
        if (oldPassword.trim().isNotEmpty) 'oldPassword': oldPassword,
      });
      return;
    }

    final salt = SyncCrypto.randomSalt();
    final iterations = SyncCrypto.defaultIterations;
    final body = <String, dynamic>{
      'newVerifier': await SyncCrypto.verifier(
        password: newPassword,
        salt: salt,
        iterations: iterations,
      ),
      'newSalt': salt,
      'newIterations': iterations,
    };
    if (oldPassword.trim().isNotEmpty) {
      body['oldVerifier'] = await SyncCrypto.verifier(
        password: oldPassword,
        salt: kdf.salt,
        iterations: kdf.iterations,
      );
    }
    if (dekBase64.trim().isNotEmpty) {
      final kdfSalt = SyncCrypto.randomSalt();
      body['dekWrapped'] = await SyncCrypto.wrapDek(
        dek: base64Decode(dekBase64),
        password: newPassword,
        kdfSalt: kdfSalt,
        kdfIterations: iterations,
      );
      body['kdfSalt'] = kdfSalt;
      body['kdfIterations'] = iterations;
    }
    await _post('/account/password', body);
  }

  /// 设置 / 更换邮箱。服务端会往这个邮箱发一封 6 位验证码。
  Future<void> setEmail(String email) async {
    await _post('/account/email', <String, dynamic>{'email': email});
  }

  /// 提交邮箱验证码，绑定正式生效。
  Future<void> verifyEmail(String code) async {
    await _post('/account/email/verify', <String, dynamic>{'code': code});
  }

  /// 发送密码重置验证码。
  ///
  /// 服务端不管邮箱存不存在都回同一句，这里把这句话原样带出去即可。
  Future<String> forgotPassword(String email) async {
    final data = await _post(
      '/account/password/forgot',
      <String, dynamic>{'email': email},
    );
    final message = '${data['message'] ?? ''}'.trim();
    return message.isEmpty ? '如果这个邮箱绑定了账号，验证码已经发出' : message;
  }

  /// 邮箱 + 验证码 + 新密码 → 重设密码，并给这台设备发一枚新 token。
  ///
  /// [dekBase64] 传本机的 DEK 时，会顺手用新口令把它重包一份上行 —— 这是
  /// 「忘了密码，但这台设备还登录着」时保住数据的唯一途径。传空串就只
  /// 重置登录口令：账号能进去，旧密文仍要另一台已登录的设备才能解开。
  Future<AccountSession> resetPassword({
    required String email,
    required String code,
    required String newPassword,
    required String deviceId,
    required String deviceName,
    String dekBase64 = '',
  }) async {
    final supported = _kdfSupported ??
        (await fetchKdf(username: '__probe__') != null);
    late final Map<String, dynamic> data;
    if (!supported) {
      data = await _post('/account/password/reset', <String, dynamic>{
        'email': email,
        'code': code,
        'newPassword': newPassword,
        'deviceId': deviceId,
        'deviceName': deviceName,
      });
    } else {
      final salt = SyncCrypto.randomSalt();
      final iterations = SyncCrypto.defaultIterations;
      final body = <String, dynamic>{
        'email': email,
        'code': code,
        'newVerifier': await SyncCrypto.verifier(
          password: newPassword,
          salt: salt,
          iterations: iterations,
        ),
        'newSalt': salt,
        'newIterations': iterations,
        'deviceId': deviceId,
        'deviceName': deviceName,
      };
      if (dekBase64.trim().isNotEmpty) {
        final kdfSalt = SyncCrypto.randomSalt();
        body['dekWrapped'] = await SyncCrypto.wrapDek(
          dek: base64Decode(dekBase64),
          password: newPassword,
          kdfSalt: kdfSalt,
          kdfIterations: iterations,
        );
        body['kdfSalt'] = kdfSalt;
        body['kdfIterations'] = iterations;
      }
      data = await _post('/account/password/reset', body);
    }

    final session = AccountSession.fromJson(data);
    if (dekBase64.trim().isNotEmpty) {
      return session.copyWith(dekBase64: dekBase64);
    }
    try {
      return await _unlock(session, newPassword);
    } on SyncApiException {
      // 新设备 + 新口令解不开旧密钥是预期行为：让用户登录进去，同步时
      // 会给出「需要另一台设备」的明确提示，而不是把登录也堵死。
      return session;
    }
  }

  /// 开启端到端加密（存量账号迁移用）。
  ///
  /// 会先拿 [password] 现算一个 verifier 让服务端核对 —— 密码不对就拒绝，
  /// 否则用错误的密码包出来的 DEK 谁也打不开。成功后返回本机的 DEK 和
  /// KDF 参数，调用方存进 [SyncStore] 并把本地数据全量重推一遍。
  Future<E2eeMaterial> enableEncryption({required String password}) async {
    final kdf = await fetchKdf();
    if (kdf == null) {
      throw const SyncApiException('服务端还不支持数据加密，先升级服务端再试');
    }
    final verifier = await SyncCrypto.verifier(
      password: password,
      salt: kdf.salt,
      iterations: kdf.iterations,
    );
    final dek = SyncCrypto.generateDek();
    final kdfSalt = SyncCrypto.randomSalt();
    final iterations = SyncCrypto.defaultIterations;
    final wrapped = await SyncCrypto.wrapDek(
      dek: dek,
      password: password,
      kdfSalt: kdfSalt,
      kdfIterations: iterations,
    );
    await _post('/account/e2ee/enable', <String, dynamic>{
      'verifier': verifier,
      'dekWrapped': wrapped,
      'kdfSalt': kdfSalt,
      'kdfIterations': iterations,
    });
    return E2eeMaterial(
      dekBase64: base64Encode(dek),
      kdfSalt: kdfSalt,
      kdfIterations: iterations,
    );
  }

  /// 拉增量。
  Future<PullOutcome> pull({
    required int since,
    int limit = 200,
  }) async {
    final data = await _get(
      '/sync/pull',
      <String, String>{'since': '$since', 'limit': '$limit'},
    );
    final raw = data['changes'];
    final changes = <RemoteChange>[
      if (raw is List)
        for (final item in raw)
          if (RemoteChange.tryParse(item) case final change?) change,
    ];
    return PullOutcome(
      changes: changes,
      nextSeq: _asInt(data['nextSeq'], fallback: since),
      hasMore: data['hasMore'] == true,
    );
  }

  /// 推送本地变更。
  Future<PushOutcome> push({
    required String deviceId,
    required int lastSeq,
    required List<LocalChange> changes,
  }) async {
    final data = await _post('/sync/push', <String, dynamic>{
      'deviceId': deviceId,
      'lastSeq': lastSeq,
      'changes': [for (final change in changes) change.toJson()],
    });
    final acceptedRaw = data['accepted'];
    final conflictsRaw = data['conflicts'];
    return PushOutcome(
      accepted: <String>[
        if (acceptedRaw is List)
          for (final id in acceptedRaw)
            if (id != null) '$id',
      ],
      conflicts: <RemoteChange>[
        if (conflictsRaw is List)
          for (final item in conflictsRaw)
            if (RemoteChange.tryParse(item) case final change?) change,
      ],
      lastSeq: _asInt(data['lastSeq']),
    );
  }

  Future<Map<String, dynamic>> _get(
    String path, [
    Map<String, String>? query,
  ]) {
    return _send(() => _client.get(_uri(path, query), headers: _headers));
  }

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body,
  ) {
    return _send(
      () => _client.post(
        _uri(path),
        headers: _headers,
        body: utf8.encode(jsonEncode(body)),
      ),
    );
  }

  Future<Map<String, dynamic>> _send(
    Future<http.Response> Function() request,
  ) async {
    final http.Response response;
    try {
      response = await request().timeout(timeout);
    } on TimeoutException {
      throw const SyncApiException(
        '连接超时，检查网络或服务地址',
        retryable: true,
      );
    } on SocketException catch (error) {
      throw SyncApiException(
        '连接失败：${error.message}',
        retryable: true,
      );
    } on http.ClientException catch (error) {
      throw SyncApiException(
        '连接中断：${error.message}',
        retryable: true,
      );
    } catch (error) {
      throw SyncApiException('同步请求失败：$error', retryable: true);
    }

    final code = response.statusCode;
    if (code == 401 || code == 403) {
      // 账号接口会带一句人话（「用户名或密码不正确」）；同步接口没有，
      // 就退回「同步码不正确」。两个场景别共用一句文案。
      throw SyncApiException(
        _serverMessage(response) ?? '同步码不正确或已失效，请重新填写',
        statusCode: code,
      );
    }
    if (code == 404) {
      throw const SyncApiException(
        '服务地址不对：找不到同步接口',
        statusCode: 404,
      );
    }
    if (code < 200 || code >= 300) {
      throw SyncApiException(
        _serverMessage(response) ?? '服务端返回 $code',
        statusCode: code,
        retryable: code >= 500,
      );
    }

    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map) {
        throw const SyncApiException('服务端返回的不是 JSON 对象');
      }
      return Map<String, dynamic>.from(decoded);
    } on FormatException {
      throw const SyncApiException(
        '服务端返回的内容无法解析，确认地址指向的是同步服务',
      );
    }
  }

  /// 取服务端返回的 `message` 字段（给用户看的人话）。没有就返回 null，
  /// 由调用方决定兜底文案。
  static String? _serverMessage(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map) {
        final message = '${decoded['message'] ?? ''}'.trim();
        if (message.isNotEmpty) return message;
      }
    } catch (_) {
      // 不是 JSON 或解析失败：交给调用方的兜底文案。
    }
    return null;
  }

  static int _asInt(Object? value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? fallback;
    return fallback;
  }

  void close() => _client.close();
}
