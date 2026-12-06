import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// 存图的结果。
class QrSaveResult {
  const QrSaveResult({required this.location, required this.fileName});

  /// 给人看的位置：Android 是「相册/朝暮Todo」，桌面是文件的绝对路径。
  final String location;

  /// 实际写出去的文件名，提示语里要告诉用户在相册里挑哪一张。
  final String fileName;
}

/// 存图失败，[message] 已经是能直接给用户看的文案。
class QrSaveException implements Exception {
  const QrSaveException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 收款码的「长按 → 存相册 / 拉起微信扫一扫」。
///
/// 为什么不能像微信里那样「长按直接付」：微信没有向第三方 App 开放
/// 「识别这张图里的二维码」，任何 App 都做不到在自己界面里一步跳到付款页。
/// 能做的是把中间那步「截图 → 打开微信 → 扫一扫 → 从相册选图」压成两步：
///
/// 1. 直接把二维码存进系统相册（不用用户再截图）；
/// 2. 顺手把微信的扫一扫界面拉起来，用户点右上角「相册」就能选到刚存的那张。
///
/// Android 走平台通道（Android 10+ 用 MediaStore.Images，不需要任何权限），
/// 桌面写到「下载」目录。
class QrImageSaver {
  const QrImageSaver({Future<Directory> Function()? saveDirectory})
      : _saveDirectory = saveDirectory;

  /// 测试注入用；为 null 时桌面走 path_provider 的「下载」目录。
  final Future<Directory> Function()? _saveDirectory;

  static const MethodChannel _storage =
      MethodChannel('cn.lighttodo.todo/public_storage');
  static const MethodChannel _app = MethodChannel('cn.lighttodo.todo/app');

  /// 取二维码的原始字节：优先远程那张（服务端配了 PAY_QR_URL，换码不用发版），
  /// 拿不到就退回打进安装包的 `assetPath`，和界面上 `errorBuilder` 的退让一致。
  Future<Uint8List?> loadBytes({
    required String assetPath,
    String url = '',
  }) async {
    if (url.isNotEmpty && !kIsWeb) {
      try {
        final response =
            await http.get(Uri.parse(url)).timeout(const Duration(seconds: 8));
        if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
          return response.bodyBytes;
        }
      } catch (_) {
        // 图床挂了 / 断网：继续往下走，用内置那张。
      }
    }
    try {
      final data = await rootBundle.load(assetPath);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } catch (_) {
      return null;
    }
  }

  /// 存图。Android 落到相册的 `Pictures/朝暮Todo`，桌面落到「下载」目录。
  Future<QrSaveResult> save(Uint8List bytes, {required String baseName}) async {
    final name = '$baseName.${_extensionOf(bytes)}';
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final saved = await _storage.invokeMapMethod<String, dynamic>(
          'saveImageToPictures',
          {'bytes': bytes, 'name': name},
        );
        return QrSaveResult(
          location: saved?['location'] as String? ?? '相册/朝暮Todo',
          fileName: saved?['name'] as String? ?? name,
        );
      } on PlatformException catch (error) {
        // 通道里抛的 message 已经是中文文案（「系统拒绝在…创建」之类），
        // 只有极少数情况才是技术报错，这种情况给一句能自己重试的话。
        throw QrSaveException(
          error.message?.isNotEmpty == true ? error.message! : '保存到相册失败，请稍后再试',
        );
      }
    }

    // 桌面：写到用户能找到的地方，测试和实际使用都走这条。
    final dir = await (_saveDirectory?.call() ?? _desktopSaveDirectory());
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    await file.writeAsBytes(bytes, flush: true);
    return QrSaveResult(location: file.path, fileName: name);
  }

  /// 拉起微信的扫一扫。返回 false 表示没装微信、或者系统拦了。
  Future<bool> openWechatScanner() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      return await _app.invokeMethod<bool>('openWechatScan') ?? false;
    } on PlatformException {
      return false;
    }
  }

  Future<Directory> _desktopSaveDirectory() async {
    try {
      final downloads = await getDownloadsDirectory();
      if (downloads != null) return downloads;
    } catch (_) {
      // 个别平台没有「下载」目录，退回应用文档目录。
    }
    return getApplicationDocumentsDirectory();
  }

  /// 按文件头判断格式。扩展名和 MIME 对不上时，微信相册里可能直接认不出这张图。
  String _extensionOf(Uint8List bytes) {
    if (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
      return 'jpg';
    }
    return 'png';
  }
}
