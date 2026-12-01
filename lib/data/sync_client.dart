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

/// 服务端概况，设置页用来显示「云端有多少条」。
class SyncServerStatus {
  const SyncServerStatus({
    required this.records,
    required this.changes,
    required this.devices,
    required this.lastSeq,
  });

  final int records;
  final int changes;
  final int devices;
  final int lastSeq;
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
    );
  }

  /// 新建一个空间，拿回同步码。
  ///
  /// 这是不需要现有同步码的接口，所以 [inviteCode] 是给自建服务端留的口子：
  /// 只要服务端配了 `INVITE_CODE`，没带对的邀请码就会被拒。
  Future<CreatedSpace> createSpace({
    String name = '',
    String inviteCode = '',
  }) async {
    final headers = <String, String>{
      'Content-Type': 'application/json; charset=utf-8',
      'Accept': 'application/json',
      if (inviteCode.trim().isNotEmpty) 'x-invite-code': inviteCode.trim(),
    };
    final data = await _send(
      () => _client.post(
        _uri('/space/create'),
        headers: headers,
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

  /// 用配对码换同步码。不需要现有凭据，所以是静态方法：新设备还没配置。
  static Future<ClaimedSpace> claimPairCode({
    required String baseUrl,
    required String code,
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
          body: utf8.encode(jsonEncode(<String, String>{'code': code})),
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
      throw const SyncApiException(
        '同步码不正确或已失效，请重新填写',
        statusCode: 401,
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
        '服务端返回 $code',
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

  static int _asInt(Object? value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? fallback;
    return fallback;
  }

  void close() => _client.close();
}
