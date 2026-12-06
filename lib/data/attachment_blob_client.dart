import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// 图片通道的调用失败。
///
/// [retryable] 和 `SyncApiException` 的口径一致：网络抖动、服务端 5xx 可以
/// 退避重试；token 失效、id 非法重试也没用，直接把原因给用户看。
class BlobException implements Exception {
  const BlobException(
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

/// 服务端对图片通道的支持情况。
enum BlobSupport {
  /// 还没探测过。
  unknown,

  /// 支持：`GET /blob` 返回了 `{blobs: true}`。
  supported,

  /// 不支持：多半连的是老版本 Worker，没有 `/blob` 路由。
  ///
  /// 这种情况必须**静默降级**：关掉图片同步、不报错、不重试。
  /// 否则老部署的用户会看到满屏「同步失败」。
  unsupported,
}

/// 图片通道的 HTTP 客户端。
///
/// 刻意**不复用** `SyncClient._send`：那个方法强制按 JSON 解响应、固定
/// `Content-Type: application/json`，还把 404 翻译成「服务地址不对：找不到
/// 同步接口」。图片要的是字节流和「404 就是没有这张图」，语义完全不同。
///
/// 但复用同一个 `http.Client` 仍然重要：到 Cloudflare 的握手要几百毫秒，
/// 每张图新开一条连接会让翻笔记慢到没法用。
class AttachmentBlobClient {
  AttachmentBlobClient({
    required String baseUrl,
    required String token,
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
  })  : _baseUrl = baseUrl,
        _token = token,
        _client = client ?? http.Client(),
        _ownsClient = client == null;

  final String _baseUrl;
  final String _token;
  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;

  Uri _uri(String path) {
    final base = Uri.parse(_baseUrl);
    return base.replace(path: '${base.path}$path');
  }

  Map<String, String> get _authHeaders =>
      <String, String>{'Authorization': 'Bearer $_token'};

  /// 探测服务端是否支持图片通道。
  ///
  /// 只有明确拿到 `{blobs: true}` 才算支持；其余情况（404、非 JSON、超时）
  /// 一律返回 [BlobSupport.unsupported]，由上层关闭图片功能。
  ///
  /// 例外：401/403 说明 token 有问题，那是另一回事，照常抛出去让界面提示。
  Future<BlobSupport> probe() async {
    final http.Response response;
    try {
      response = await _client
          .get(_uri('/blob'), headers: _authHeaders)
          .timeout(timeout);
    } on TimeoutException {
      return BlobSupport.unsupported;
    } on SocketException {
      return BlobSupport.unsupported;
    } on http.ClientException {
      return BlobSupport.unsupported;
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw BlobException(
        '登录状态已失效，请重新登录',
        statusCode: response.statusCode,
      );
    }
    if (response.statusCode != 200) return BlobSupport.unsupported;

    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map && decoded['blobs'] == true) {
        return BlobSupport.supported;
      }
    } catch (_) {
      // 不是 JSON：多半是别的服务或代理页面，按不支持处理。
    }
    return BlobSupport.unsupported;
  }

  /// 云端有没有这张图。有则返回字节数，没有返回 null。
  Future<int?> sizeOf(String attachmentId) async {
    final response = await _send(
      () => _client.head(
        _uri('/blob/$attachmentId'),
        headers: _authHeaders,
      ),
    );
    if (response.statusCode == 404) return null;
    _ensureOk(response);
    return int.tryParse(response.headers['content-length'] ?? '') ?? 0;
  }

  /// 下载一张图。云端没有返回 null（不是错误：可能还没传上去）。
  Future<Uint8List?> download(String attachmentId) async {
    final response = await _send(
      () => _client.get(
        _uri('/blob/$attachmentId'),
        headers: _authHeaders,
      ),
    );
    if (response.statusCode == 404) return null;
    _ensureOk(response);
    return response.bodyBytes;
  }

  /// 上传一张图。覆盖写，幂等。
  ///
  /// [encrypted] 为 true 时带 `X-Encrypted: 1`：服务端在已开启加密的空间
  /// 会用这个头区分「客户端加密的新图」和「老版本直接传的明文图」。
  Future<void> upload(
    String attachmentId,
    Uint8List bytes, {
    bool encrypted = false,
  }) async {
    final response = await _send(
      () => _client.put(
        _uri('/blob/$attachmentId'),
        headers: <String, String>{
          ..._authHeaders,
          'Content-Type': 'image/jpeg',
          if (encrypted) 'X-Encrypted': '1',
        },
        body: bytes,
      ),
    );
    _ensureOk(response);
  }

  /// 登记「这几张图不要了」，由服务端延迟清理。
  ///
  /// 只登记、不立即删：删除这个动作本身也要传播，立刻删会让还没同步到的
  /// 设备看到空图。详细理由见 docs/attachment-sync-design.md 的 §9。
  Future<void> scheduleDelete(Iterable<String> attachmentIds) async {
    final ids = attachmentIds.toList(growable: false);
    if (ids.isEmpty) return;
    final response = await _send(
      () => _client.post(
        _uri('/blob/gc'),
        headers: <String, String>{
          ..._authHeaders,
          'Content-Type': 'application/json; charset=utf-8',
        },
        body: utf8.encode(jsonEncode(<String, Object>{'ids': ids})),
      ),
    );
    _ensureOk(response);
  }

  Future<http.Response> _send(
    Future<http.Response> Function() request,
  ) async {
    try {
      return await request().timeout(timeout);
    } on TimeoutException {
      throw const BlobException('连接超时，检查网络', retryable: true);
    } on SocketException catch (error) {
      throw BlobException('连接失败：${error.message}', retryable: true);
    } on http.ClientException catch (error) {
      throw BlobException('连接中断：${error.message}', retryable: true);
    } catch (error) {
      throw BlobException('请求失败：$error', retryable: true);
    }
  }

  void _ensureOk(http.Response response) {
    final code = response.statusCode;
    if (code >= 200 && code < 300) return;
    if (code == 401 || code == 403) {
      throw BlobException(
        '登录状态已失效，请重新登录',
        statusCode: code,
      );
    }
    if (code == 400) {
      throw BlobException('这张图的数据不合法，已跳过', statusCode: code);
    }
    if (code == 413) {
      throw BlobException('图片太大，服务端拒收', statusCode: code);
    }
    if (code == 411) {
      throw BlobException('上传缺少长度信息', statusCode: code);
    }
    throw BlobException(
      '图片服务返回 $code',
      statusCode: code,
      retryable: code >= 500,
    );
  }

  /// 关闭底层连接池。只在自建 client 时关闭，外部传进来的由调用方负责。
  void close() {
    if (_ownsClient) _client.close();
  }
}
