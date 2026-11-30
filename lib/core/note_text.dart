/// 把 Markdown 压成一行纯文本，给列表卡片做预览用。
///
/// 这里刻意**不**用 markdown 包建 AST：列表滚动时这个函数每秒会被调用
/// 几百次，建语法树太贵。用正则按从「结构」到「行内」的顺序剥，够用且快。
///
/// 只处理列表预览需要的：标题井号、列表/清单/引用前缀、粗体星号、行内
/// 代码反引号、链接（留文字）、图片（折成 [图片]）。表格的竖线会保留，
/// 因为把一个表格压成一行本来就没有好答案，留竖线至少能看出是表格。
String plainNotePreview(String markdown, {int maxChars = 120}) {
  var text = markdown;

  // 图片折成标记，多张写 [图片×N]。
  // 标记只插在**第一张**图片的位置，其余位置留空格——否则两张图会变成
  // 两个「[图片×2]」。
  final images = RegExp(r'!\[[^\]]*\]\([^)]*\)');
  final imageCount = images.allMatches(text).length;
  if (imageCount > 0) {
    final marker = imageCount > 1 ? ' [图片×$imageCount] ' : ' [图片] ';
    var inserted = false;
    text = text.replaceAllMapped(images, (_) {
      if (inserted) return ' ';
      inserted = true;
      return marker;
    });
  }

  // 链接只留文字
  text = text.replaceAllMapped(
    RegExp(r'\[([^\]]+)\]\([^)]*\)'),
    (m) => m.group(1)!,
  );

  // 代码围栏那一行（```dart）整行去掉，代码内容留着
  text = text.replaceAll(RegExp(r'^\s*```.*$', multiLine: true), '');

  // 行首结构标记
  text = text.replaceAll(RegExp(r'^\s*#{1,6}\s+', multiLine: true), '');
  text = text.replaceAll(
    RegExp(r'^\s*[-*+]\s+\[[ xX]\]\s*', multiLine: true),
    '',
  );
  text = text.replaceAll(RegExp(r'^\s*>\s?', multiLine: true), '');
  text = text.replaceAll(RegExp(r'^\s*[-*+]\s+', multiLine: true), '');
  text = text.replaceAll(RegExp(r'^\s*\d+\.\s+', multiLine: true), '');

  // 行内标记。下划线只处理成对的双下划线（`__粗__`），单个 `_` 故意不碰：
  // 中文笔记里 `_` 更多是标识符（foo_bar），当成斜体标记抹掉反而把内容改坏了。
  text = text.replaceAllMapped(RegExp(r'__([^_]+)__'), (m) => m.group(1)!);
  text = text.replaceAll(RegExp(r'(\*\*|~~|`)'), '');

  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.length > maxChars) {
    return '${text.substring(0, maxChars)}…';
  }
  return text;
}
