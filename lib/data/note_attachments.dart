import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

/// 笔记里插的图片：落盘、压缩、回收。
///
/// 图片存在应用私有目录的 `attachments/` 下，文件名就是 uuid。笔记正文里
/// 只写相对路径 `![](attachments/<id>.jpg)`，这样：
/// * 正文是纯 Markdown，导出成 `.md` 或贴到别的编辑器里路径含义不变；
/// * App 不用把图片塞进数据库（那会把列表查询拖死）。
class NoteAttachments {
  const NoteAttachments._();

  /// 私有目录下的子目录名，同时也是正文里的路径前缀。
  static const String folderName = 'attachments';

  /// 长边上限。手机原图动辄 4000px / 4MB，压到这个尺寸后一张约 200~400KB。
  static const int maxLongSide = 1600;

  static const int jpegQuality = 85;

  /// 拿（必要时创建）图片目录。
  ///
  /// [subdir] 是「空间」的私有子目录：本机空间传空串，继续用老的
  /// `attachments/`（升级零迁移）；账号空间传 `spaces/<空间 id>`，
  /// 两个人的图片各放各的，互不覆盖。
  static Future<Directory> root({String subdir = ''}) async {
    final base = await getApplicationSupportDirectory();
    final segments = <String>[folderName];
    final trimmed = subdir.trim();
    if (trimmed.isNotEmpty) {
      segments.addAll(
        trimmed.split(RegExp(r'[/\\]')).where((part) => part.isNotEmpty),
      );
    }
    final dir = Directory(
      [base.path, ...segments].join(Platform.pathSeparator),
    );
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static File fileFor(Directory root, String fileName) =>
      File('${root.path}/$fileName');

  /// 压缩后写盘，返回落盘结果。
  ///
  /// 解码/缩放/重编码都在独立 isolate 里做：一张 4000px 的照片在主 isolate
  /// 上压要一秒多，界面会明显卡一下。
  static Future<SavedAttachment> save(Directory root, File source) async {
    final raw = await source.readAsBytes();
    final result = await Isolate.run(() => compress(raw));
    final id = const Uuid().v4();
    final fileName = '$id.jpg';
    final file = File('${root.path}/$fileName');
    await file.writeAsBytes(result.bytes, flush: true);
    return SavedAttachment(
      id: id,
      fileName: fileName,
      byteSize: result.bytes.length,
      width: result.width,
      height: result.height,
    );
  }

  /// 删掉不再被引用的图片文件。找不到或删不掉都静默跳过——
  /// 多留一个文件只是占点空间，不该让保存笔记失败。
  static Future<void> deleteFiles(
    Directory root,
    Iterable<String> fileNames,
  ) async {
    for (final name in fileNames) {
      try {
        final file = File('${root.path}/$name');
        if (await file.exists()) await file.delete();
      } catch (_) {
        // 忽略
      }
    }
  }

  /// 从 Markdown 正文里抠出所有 `attachments/xxx` 引用。
  ///
  /// 用来和数据库里登记的附件做差集：正文里已经删掉的那些就是孤儿。
  static Set<String> referencedFiles(String markdown) {
    final re = RegExp(r'!\[[^\]]*\]\(attachments/([^)\s]+)\)');
    return {
      for (final m in re.allMatches(markdown)) m.group(1)!,
    };
  }
}

/// 一张压好的图。
class SavedAttachment {
  const SavedAttachment({
    required this.id,
    required this.fileName,
    required this.byteSize,
    required this.width,
    required this.height,
  });

  final String id;
  final String fileName;
  final int byteSize;
  final int width;
  final int height;
}

/// 压缩结果。要在 isolate 之间传，所以只放基本类型。
class CompressedImage {
  const CompressedImage({
    required this.bytes,
    required this.width,
    required this.height,
  });

  final Uint8List bytes;
  final int width;
  final int height;
}

/// 顶层函数：`Isolate.run` 只能跑顶层/静态函数。
CompressedImage compress(Uint8List raw) {
  final decoded = img.decodeImage(raw);
  if (decoded == null) {
    throw const FormatException('这个文件不是图片');
  }

  final longSide = math.max(decoded.width, decoded.height);
  final resized = longSide > NoteAttachments.maxLongSide
      ? img.copyResize(
          decoded,
          width: decoded.width >= decoded.height
              ? NoteAttachments.maxLongSide
              : null,
          height: decoded.height > decoded.width
              ? NoteAttachments.maxLongSide
              : null,
          interpolation: img.Interpolation.linear,
        )
      : decoded;

  return CompressedImage(
    bytes: Uint8List.fromList(
      img.encodeJpg(resized, quality: NoteAttachments.jpegQuality),
    ),
    width: resized.width,
    height: resized.height,
  );
}
