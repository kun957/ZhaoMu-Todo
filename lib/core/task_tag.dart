/// 待办标签的规范化与比较。
///
/// 一条待办最多一个标签：存的是标签名本身，空（null）表示未分类。
/// 比较不区分大小写，避免 `Work` 和 `work` 被当成两个标签。
library;

/// 单个标签的最大长度（按 Unicode 码点算，中文一个字算一个）。
const int kTagMaxLength = 20;

/// 规范化用户输入：去首尾空白、把连续空白折成一个空格、空串归一成 null。
String? normalizeTag(String? raw) {
  final text = (raw ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
  if (text.isEmpty) return null;
  final runes = text.runes;
  if (runes.length <= kTagMaxLength) return text;
  return String.fromCharCodes(runes.take(kTagMaxLength));
}

/// 两个标签是否指同一个（忽略大小写；null/空串都算未分类）。
bool sameTag(String? a, String? b) {
  final left = normalizeTag(a);
  final right = normalizeTag(b);
  if (left == null || right == null) return left == right;
  return left.toLowerCase() == right.toLowerCase();
}

/// 把输入解析成可写入的标签：已有同名标签（忽略大小写）就沿用它的写法，
/// 否则返回规范化后的新名字。
String? resolveTag(String? raw, Iterable<String> existing) {
  final normalized = normalizeTag(raw);
  if (normalized == null) return null;
  for (final tag in existing) {
    if (sameTag(tag, normalized)) return tag;
  }
  return normalized;
}
