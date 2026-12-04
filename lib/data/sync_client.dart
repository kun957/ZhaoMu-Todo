import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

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
  });

  final String username;
  final String spaceId;
  final String token;

  static AccountSession fromJson(Map<String, dynamic> data) {
    final username = '${data['username'] ?? ''}'.trim();
    final token = '${data['token'] ?? ''}'.trim();
    if (username.isEmpty || token.isEmpty) {
      throw const SyncApiException('服务端没有返回账号信息，确认地址指向的是同步服务');
    }
    return AccountSession(
      username: username,
      spaceId: '${data['spaceId'] ?? ''}',
      token: token,
    );
  }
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

/// 同步接口调用失败。
///
/// [retryable] 区分「网络抖动、稍后重试可能成功」和「地址错了、token 不对，
/// 重试也没用」—— 前者自动退避重试，后者直接把原因展示给用户。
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

  /// 注册新账号。服务端会把「建空间 + 建账号 + 发第一枚 token」一次做完。
  ///
  /// 注册**不需要邀请码，也不送任何天数**：新账号默认未开通，之后用兑换码
  /// 或付费订单才会写入订阅。注册只要求邮箱验证码。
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
    final data = await _send(
      () => _client.post(
        _uri('/account/register'),
        headers: const <String, String>{
          'Content-Type': 'application/json; charset=utf-8',
          'Accept': 'application/json',
        },
        body: utf8.encode(jsonEncode(<String, String>{
          'username': username,
          'password': password,
          'deviceId': deviceId,
          'deviceName': deviceName,
          if (email.trim().isNotEmpty) 'email': email.trim(),
          if (emailCode.trim().isNotEmpty) 'emailCode': emailCode.trim(),
        })),
      ),
    );
    return AccountSession.fromJson(data);
  }

  /// 注册前给邮箱发 6 位验证码。
  ///
  /// 不建账号、不动同步空间：服务端只记下这次验证码，等注册时和
  /// email + code 一起核验。
  Future<void> sendSignupCode(String email) async {
    await _post('/account/signup/code', <String, dynamic>{'email': email});
  }

  /// 登录：换一枚本设备的 token，同一设备之前那枚会被服务端作废。
  Future<AccountSession> login({
    required String username,
    required String password,
    required String deviceId,
    required String deviceName,
  }) async {
    final data = await _send(
      () => _client.post(
        _uri('/account/login'),
        headers: <String, String>{
          'Content-Type': 'application/json; charset=utf-8',
          'Accept': 'application/json',
        },
        body: utf8.encode(jsonEncode(<String, String>{
          'username': username,
          'password': password,
          'deviceId': deviceId,
          'deviceName': deviceName,
        })),
      ),
    );
    return AccountSession.fromJson(data);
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
  Future<void> deleteAccount({required String password}) async {
    await _post('/account/delete', <String, dynamic>{'password': password});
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
  Future<void> changePassword({
    required String newPassword,
    String oldPassword = '',
  }) async {
    await _post('/account/password', <String, dynamic>{
      'newPassword': newPassword,
      if (oldPassword.trim().isNotEmpty) 'oldPassword': oldPassword,
    });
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
  Future<AccountSession> resetPassword({
    required String email,
    required String code,
    required String newPassword,
    required String deviceId,
    required String deviceName,
  }) async {
    final data = await _send(
      () => _client.post(
        _uri('/account/password/reset'),
        headers: <String, String>{
          'Content-Type': 'application/json; charset=utf-8',
          'Accept': 'application/json',
        },
        body: utf8.encode(jsonEncode(<String, String>{
          'email': email,
          'code': code,
          'newPassword': newPassword,
          'deviceId': deviceId,
          'deviceName': deviceName,
        })),
      ),
    );
    return AccountSession.fromJson(data);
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
