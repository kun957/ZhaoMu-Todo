import 'dart:convert';

/// 配对二维码里装的内容。
///
/// 只放两样东西：服务地址和一次性配对码。不放同步码本身 —— 二维码可能被
/// 拍照、被投屏、被截图，配对码 5 分钟就失效且只能用一次，而同步码是长期凭据。
///
/// 字段名压到 `u` / `c` 两个字母，是为了让二维码更小、更容易扫。
class PairPayload {
  const PairPayload({required this.baseUrl, required this.code});

  final String baseUrl;
  final String code;

  String encode() => jsonEncode(<String, String>{'u': baseUrl, 'c': code});

  /// 解析失败返回 null：扫到别的二维码（支付码、网址）时应该安静地忽略。
  static PairPayload? tryParse(String raw) {
    try {
      final decoded = jsonDecode(raw.trim());
      if (decoded is! Map) return null;
      final url = '${decoded['u'] ?? ''}'.trim();
      final code = '${decoded['c'] ?? ''}'.trim().toUpperCase();
      if (url.isEmpty || code.isEmpty) return null;
      if (!url.startsWith('http://') && !url.startsWith('https://')) return null;
      return PairPayload(baseUrl: url, code: code);
    } catch (_) {
      return null;
    }
  }
}
