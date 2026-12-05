import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'sync_exception.dart';

/// 网盘（WebDAV）连接配置。
///
/// 和官方同步的 [baseUrl] + `token` 是两套东西：网盘用的是**用户自己的账号
/// 密码**，服务端那一套 token、同步码、订阅它都不认识。所以单独一个值对象，
/// 不去硬塞进 `SyncConfig` 的语义里。
class WebDavEndpoint {
  const WebDavEndpoint({
    required this.baseUrl,
    required this.username,
    required this.password,
    this.rootPath = '',
    this.insecureTls = false,
  });

  /// 网盘根地址，例如 `https://dav.jianguoyun.com/dav/`。
  final String baseUrl;

  final String username;
  final String password;

  /// 在网盘里用的目录名，空串表示直接放在根目录下。
  ///
  /// 不写死成中文：部分网盘对非 ASCII 路径支持得不好（要两次编码、或者
  /// 直接把路径写坏），`zhaomu` 这种纯 ASCII 名字最省事。
  final String rootPath;

  /// 忽略证书错误。
  ///
  /// 自建 Nextcloud / 群晖常常用自签证书，不放过期或域名不匹配就根本连不上。
  /// 默认关，用户自己勾。
  final bool insecureTls;

  bool get configured =>
      baseUrl.trim().isNotEmpty &&
      username.trim().isNotEmpty &&
      password.isNotEmpty;

  /// 同步目录。空串时就是根目录。
  String get syncDir => rootPath.trim().replaceAll(RegExp(r'^/+|/+$'), '');

  static String normalizeBaseUrl(String raw) {
    var value = raw.trim();
    if (value.isEmpty) return '';
    if (!value.startsWith('http://') && !value.startsWith('https://')) {
      value = 'https://$value';
    }
    if (!value.endsWith('/')) value = '$value/';
    return value;
  }
}

/// 网盘上的一个条目（文件或目录）。
class WebDavEntry {
  const WebDavEntry({
    required this.path,
    required this.isDirectory,
    this.etag = '',
    this.size = 0,
    this.modifiedAt,
  });

  /// 服务器上的绝对路径（已解码），例如 `/dav/zhaomu/devices/a.json.gz`。
  final String path;

  final bool isDirectory;

  /// ETag；有的网盘不给（空串），那就只能靠大小和时间戳判断变没变。
  final String etag;

  final int size;
  final DateTime? modifiedAt;

  /// 文件名（最后一段）。
  String get name {
    final trimmed = path.endsWith('/') && path.length > 1
        ? path.substring(0, path.length - 1)
        : path;
    final slash = trimmed.lastIndexOf('/');
    return slash < 0 ? trimmed : trimmed.substring(slash + 1);
  }
}

/// GET 的结果。
///
/// 「304 没变化」和「404 不存在」都是正常情况，不该当异常抛 —— 调用方要
/// 分别处理：前者用本地缓存，后者当作还没传上去。
class WebDavDownload {
  const WebDavDownload._({
    this.bytes,
    this.etag = '',
    this.notModified = false,
    this.missing = false,
  });

  const WebDavDownload.notModified({String etag = ''})
      : this._(notModified: true, etag: etag);

  const WebDavDownload.missing() : this._(missing: true);

  WebDavDownload.ok(Uint8List bytes, {String etag = ''})
      : this._(bytes: bytes, etag: etag);

  final Uint8List? bytes;
  final String etag;
  final bool notModified;
  final bool missing;

  bool get hasBytes => bytes != null;
}

/// 极简 WebDAV 客户端。
///
/// 只做协议这一层：发请求、拼路径、解析 XML、把状态码翻译成人话。**不含**
/// 任何同步策略 —— 存几个文件、怎么合并、什么时候该传，都在
/// `webdav_sync.dart` 里。
///
/// 用 Basic 认证：坚果云、Nextcloud、群晖、Alist 这些主流 WebDAV 都支持，
/// 而且用户在客户端里填的本来就是「地址 + 账号 + 密码」。
class WebDavClient {
  WebDavClient({
    required WebDavEndpoint endpoint,
    http.Client? client,
    this.timeout = const Duration(seconds: 25),
    this.uploadTimeout = const Duration(minutes: 3),
  })  : _endpoint = endpoint,
        _client = client ?? _buildClient(endpoint),
        _ownsClient = client == null;

  final WebDavEndpoint _endpoint;
  final http.Client _client;
  final bool _ownsClient;

  final Duration timeout;

  /// 上传给的时间更宽：一张图、或者一份几百 KB 的快照，在手机上行会慢不少。
  final Duration uploadTimeout;

  static http.Client _buildClient(WebDavEndpoint endpoint) {
    if (!endpoint.insecureTls) return http.Client();
    final inner = HttpClient()
      ..badCertificateCallback = (cert, host, port) => true;
    return IOClient(inner);
  }

  Uri get _baseUri => Uri.parse(WebDavEndpoint.normalizeBaseUrl(_endpoint.baseUrl));

  /// 请求的绝对地址。
  ///
  /// 路径段交给 [Uri] 自己编码：网盘目录名可能是中文，自己拼 `%E4%...` 容易
  /// 漏编码（`Uri.replace(path:)` 会再编一次，那就成了 `%25`）。
  ///
  /// [directory] 为 true 时补上结尾斜杠：坚果云、Nextcloud 这类网盘对
  /// 「不带斜杠的目录路径」会回 301 跳到带斜杠的地址，而 http 包不会为
  /// 非 GET/HEAD 方法自动跟随重定向，PROPFIND 就会直接拿到一个 301。
  Uri _uri(String path, {bool directory = false}) {
    final base = _baseUri;
    final basePath = base.path.endsWith('/')
        ? base.path.substring(0, base.path.length - 1)
        : base.path;
    final segments = path
        .split('/')
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
    var full = segments.isEmpty
        ? '$basePath/'
        : '$basePath/${segments.join('/')}';
    if (directory && !full.endsWith('/')) full = '$full/';
    return Uri(
      scheme: base.scheme,
      userInfo: base.userInfo.isEmpty ? null : base.userInfo,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: full,
    );
  }

  Map<String, String> get _authHeaders => <String, String>{
        'Authorization':
            'Basic ${base64Encode(utf8.encode('${_endpoint.username}:${_endpoint.password}'))}',
        // 有些网关默认只回 HTML 错误页，明确要 XML 好定位问题。
        'Accept': '*/*',
      };

  /// 建好 `<root>`、`<root>/devices`、`<root>/attachments` 三级目录。
  Future<void> ensureDirectories() async {
    final root = _endpoint.syncDir;
    final dirs = <String>[
      if (root.isNotEmpty) root,
      if (root.isNotEmpty) '$root/devices' else 'devices',
      if (root.isNotEmpty) '$root/attachments' else 'attachments',
    ];
    for (final dir in dirs) {
      await _ensureDir(dir);
    }
  }

  /// 逐级 MKCOL。
  ///
  /// 有些网盘不支持递归建目录（`MKCOL` 父目录不存在会返回 409），所以
  /// 这里一段一段建，而不是一口气 MKCOL 一个三级路径。
  ///
  /// **先问一声再建**：对已经存在的目录再发 MKCOL，各家返回值并不统一
  /// （405 / 403 / 409 都见过）。坚果云上如果用户自己在网页端先建好了
  /// `zhaomu`，再收到一个 403 就会表现成「目录没有权限」—— 明明是自己建的
  /// 目录，很费解。先 PROPFIND 确认存在就跳过，完全不依赖 405 的语义。
  Future<void> _ensureDir(String path) async {
    final segments =
        path.split('/').where((part) => part.isNotEmpty).toList(growable: false);
    for (var i = 0; i < segments.length; i++) {
      final target = segments.sublist(0, i + 1).join('/');
      if (_createdDirs.contains(target)) continue;
      final existing = await stat(target);
      if (existing?.isDirectory ?? false) {
        _createdDirs.add(target);
        continue;
      }
      if (existing != null && !existing.isDirectory) {
        // 同名的是一个文件而不是文件夹：继续下去只会一直 409，早点说清楚。
        throw SyncApiException(
          '网盘上的「$target」已经是个文件，不是文件夹，'
          '换个同步目录名，或者先在网盘里把它挪走',
        );
      }
      // 405 = 已经存在（绕过了上面的 stat，说明是并发或服务器不返回子项）。
      await _send('MKCOL', target, allowStatus: const <int>{405, 301});
      _createdDirs.add(target);
    }
  }

  final Set<String> _createdDirs = <String>{};

  /// 列目录（Depth: 1）。目录本身会从结果里去掉。
  Future<List<WebDavEntry>> list(String path) async {
    final body = '<?xml version="1.0" encoding="utf-8"?>'
        '<d:propfind xmlns:d="DAV:"><d:prop>'
        '<d:resourcetype/><d:getcontentlength/><d:getetag/><d:getlastmodified/>'
        '</d:prop></d:propfind>';
    final response = await _send(
      'PROPFIND',
      path,
      headers: <String, String>{
        'Depth': '1',
        'Content-Type': 'application/xml; charset=utf-8',
      },
      body: utf8.encode(body),
      allowStatus: const <int>{207, 404},
      directory: true,
    );
    if (response.statusCode == 404) {
      throw SyncApiException('网盘上找不到目录：$path', statusCode: 404);
    }
    final entries = _parseMultistatus(
      utf8.decode(response.bodyBytes, allowMalformed: true),
    );
    // 剔除「目录自身」：PROPFIND 的结果里第一条总是被请求的那一级。
    //
    // 比较时必须用**绝对路径**：服务器返回的 href 是 `/dav/...` 这种带
    // basePath 的完整路径，而我们请求时用的是 `zhaomu/devices` 这样的
    // 相对路径，直接比永远不相等（目录会被当成子项返回）。
    final self = _normalizePath(_uri(path, directory: true).path);
    return <WebDavEntry>[
      for (final entry in entries)
        if (_normalizePath(entry.path) != self) entry,
    ];
  }

  /// 单个文件/目录的信息。不存在返回 null。
  ///
  /// [directory] 默认按目录拼地址（带结尾斜杠）。查文件时必须传 false：
  /// 给文件路径加斜杠，多数网盘会当成不存在的目录，直接回 404。
  Future<WebDavEntry?> stat(String path, {bool directory = true}) async {
    final body = '<?xml version="1.0" encoding="utf-8"?>'
        '<d:propfind xmlns:d="DAV:"><d:prop>'
        '<d:resourcetype/><d:getcontentlength/><d:getetag/><d:getlastmodified/>'
        '</d:prop></d:propfind>';
    final response = await _send(
      'PROPFIND',
      path,
      headers: <String, String>{
        'Depth': '0',
        'Content-Type': 'application/xml; charset=utf-8',
      },
      body: utf8.encode(body),
      allowStatus: const <int>{207, 404},
      directory: directory,
    );
    if (response.statusCode == 404) return null;
    final entries = _parseMultistatus(
      utf8.decode(response.bodyBytes, allowMalformed: true),
    );
    if (entries.isEmpty) return null;
    return entries.first;
  }

  /// 下载文件。给了 [etag] 时带上 `If-None-Match`，没变化就返回 304。
  Future<WebDavDownload> getBytes(String path, {String etag = ''}) async {
    final response = await _send(
      'GET',
      path,
      headers: <String, String>{
        if (etag.isNotEmpty) 'If-None-Match': etag,
        'Accept-Encoding': 'identity',
      },
      allowStatus: const <int>{200, 206, 304, 404},
      timeout: uploadTimeout,
    );
    if (response.statusCode == 404) return const WebDavDownload.missing();
    if (response.statusCode == 304) {
      return WebDavDownload.notModified(etag: etag);
    }
    return WebDavDownload.ok(
      response.bodyBytes,
      etag: response.headers['etag'] ?? '',
    );
  }

  /// 覆盖写一个文件，返回服务器给的新 ETag（有的网盘不给，返回空串）。
  Future<String> putBytes(
    String path,
    List<int> bytes, {
    String contentType = 'application/octet-stream',
  }) async {
    final response = await _send(
      'PUT',
      path,
      headers: <String, String>{
        'Content-Type': contentType,
        'Content-Length': '${bytes.length}',
      },
      body: bytes,
      timeout: uploadTimeout,
    );
    return response.headers['etag'] ?? '';
  }

  /// 删文件。不存在（404）当成功。
  Future<void> delete(String path) async {
    await _send('DELETE', path, allowStatus: const <int>{204, 200, 404});
  }

  /// 发一个 WebDAV 方法。
  ///
  /// 用 [http.Request] 而不是 `client.get/post`：WebDAV 的 PROPFIND、MKCOL
  /// 不在 http 包的便捷方法里，但底层 `send` 接受任意方法名。
  ///
  /// 只做「协议层的失败翻译」，业务含义交给调用方：[allowStatus] 里的状态码
  /// 原样返回（例如 404 表示「还没有这个文件」），其余非 2xx 一律抛
  /// [SyncApiException]，文案直接可展示给用户。
  Future<http.Response> _send(
    String method,
    String path, {
    Map<String, String> headers = const <String, String>{},
    List<int>? body,
    Set<int>? allowStatus,
    Duration? timeout,
    bool directory = false,
  }) async {
    final request = http.Request(method, _uri(path, directory: directory));
    request.headers.addAll(_authHeaders);
    request.headers.addAll(headers);
    if (body != null) request.bodyBytes = body;

    final wait = timeout ?? this.timeout;
    final http.Response response;
    try {
      final streamed = await _client.send(request).timeout(wait);
      response = await http.Response.fromStream(streamed).timeout(wait);
    } on TimeoutException {
      throw const SyncApiException('连接网盘超时，检查网络或地址', retryable: true);
    } on HandshakeException {
      throw const SyncApiException(
        '证书校验没通过：自建网盘如果用的是自签证书，在设置里勾上「忽略证书错误」',
        retryable: false,
      );
    } on SocketException catch (error) {
      throw SyncApiException('连不上网盘：${error.message}', retryable: true);
    } on http.ClientException catch (error) {
      throw SyncApiException('连接网盘中断：${error.message}', retryable: true);
    } catch (error) {
      throw SyncApiException('网盘请求失败：$error', retryable: true);
    }

    final code = response.statusCode;
    if (allowStatus != null && allowStatus.contains(code)) return response;
    if (code >= 200 && code < 300) return response;

    if (code == 301 || code == 302 || code == 307 || code == 308) {
      throw SyncApiException(
        '这个地址被重定向了：多半是把网页地址填了进来，或者地址末尾少了 /',
        statusCode: code,
      );
    }
    if (code == 401) {
      throw SyncApiException(
        '账号或密码不对。坚果云、Nextcloud 这类网盘要用「应用密码」，'
        '不是登录密码（坚果云：账户信息 → 安全选项 → 第三方应用管理 → 添加应用密码）',
        statusCode: code,
      );
    }
    if (code == 403) {
      throw SyncApiException(
        '没有权限（403）：登录可能成功了，但这个目录不让写。'
        '如果是别人共享给你的文件夹，需要对方给「可编辑」权限；'
        '账号密码不确定的话，重新生成一次应用密码',
        statusCode: code,
      );
    }
    if (code == 404) {
      throw SyncApiException(
        '网盘上找不到这个地址：确认填的是 WebDAV 地址（通常以 /dav 结尾）',
        statusCode: 404,
      );
    }
    if (code == 409) {
      throw SyncApiException('网盘上父目录不存在', statusCode: 409);
    }
    if (code == 413) {
      throw SyncApiException('文件太大，网盘拒收', statusCode: 413);
    }
    if (code == 507) {
      throw SyncApiException('网盘空间不足', statusCode: 507);
    }
    if (code == 423) {
      throw SyncApiException('这个文件被网盘锁住了，稍后再试', statusCode: 423, retryable: true);
    }
    throw SyncApiException(
      '网盘返回 $code',
      statusCode: code,
      retryable: code >= 500,
    );
  }

  /// 把路径规范化成「没有末尾斜杠、没有重复斜杠」的形式，用来比较。
  static String _normalizePath(String path) {
    var value = path;
    final uri = Uri.tryParse(value);
    if (uri != null && uri.hasScheme) {
      value = uri.path;
    }
    try {
      value = Uri.decodeFull(value);
    } catch (_) {
      // 已经是明文路径，忽略。
    }
    value = value.replaceAll(RegExp(r'/+'), '/');
    if (value.length > 1 && value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  /// 解析 207 Multi-Status。
  ///
  /// 手写正则而不是引一个 XML 库：WebDAV 的响应结构非常固定，只要不把
  /// 命名空间前缀写死（`d:` / `D:` / 无前缀都要认），正则足够稳，省一个依赖。
  static List<WebDavEntry> _parseMultistatus(String xml) {
    final entries = <WebDavEntry>[];
    final responseRe = RegExp(
      r'<(?:(?:[A-Za-z0-9_-]+):)?response\b[^>]*>([\s\S]*?)</(?:(?:[A-Za-z0-9_-]+):)?response>',
      caseSensitive: false,
    );
    for (final match in responseRe.allMatches(xml)) {
      final block = match.group(1) ?? '';
      final href = _tag(block, 'href');
      if (href == null || href.isEmpty) continue;
      final decodedHref = _unescape(href);
      final isDir =
          RegExp(r'<(?:(?:[A-Za-z0-9_-]+):)?collection\b', caseSensitive: false)
              .hasMatch(block);
      final etag = _tag(block, 'getetag') ?? '';
      final length = int.tryParse((_tag(block, 'getcontentlength') ?? '').trim());
      final modified = _parseHttpDate(_tag(block, 'getlastmodified'));
      entries.add(
        WebDavEntry(
          path: decodedHref,
          isDirectory: isDir,
          etag: _unescape(etag).trim(),
          size: length ?? 0,
          modifiedAt: modified,
        ),
      );
    }
    return entries;
  }

  /// 取一个标签的文本内容。支持 `<x:tag>值</x:tag>` 和自闭合 `<x:tag/>`。
  static String? _tag(String xml, String name) {
    final paired = RegExp(
      '<(?:(?:[A-Za-z0-9_-]+):)?$name\\b[^>]*>([\\s\\S]*?)'
      '</(?:(?:[A-Za-z0-9_-]+):)?$name>',
      caseSensitive: false,
    ).firstMatch(xml);
    if (paired != null) return paired.group(1) ?? '';
    final selfClosing = RegExp(
      '<(?:(?:[A-Za-z0-9_-]+):)?$name\\b[^>]*/>',
      caseSensitive: false,
    ).hasMatch(xml);
    return selfClosing ? '' : null;
  }

  static String _unescape(String value) => value
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");

  static DateTime? _parseHttpDate(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    try {
      return HttpDate.parse(value.trim());
    } catch (_) {
      return DateTime.tryParse(value.trim());
    }
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}
