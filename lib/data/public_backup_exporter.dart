import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// 备份写到「应用私有目录之外」的结果。
///
/// 私有目录（`/data/data/<包名>/`）在卸载时会被系统整个删掉，公共目录不会。
/// 这个类负责把导出好的 JSON 备份再放一份到那个安全的地方。
class PublicExportResult {
  const PublicExportResult({
    required this.location,
    required this.files,
    this.note,
  });

  /// 给人看的位置描述。Android 是「文档/朝暮Todo」，桌面是绝对路径。
  final String location;

  /// 实际写出去的文件名，按写入顺序。
  final List<String> files;

  /// 平台特有的补充说明（比如 iOS 沙盒的情况），没有则为 null。
  final String? note;

  bool get isEmpty => files.isEmpty;

  /// 一句话摘要，用于 Snackbar / 列表副标题。
  String describe() => files.isEmpty ? '没有写入任何文件' : '已自动保存到「$location」';
}

/// 写公共目录失败时抛出，[message] 已经是能直接给用户看的文案。
class PublicExportException implements Exception {
  const PublicExportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 把备份文件放到卸载 App 不会被删的位置。
///
/// * Android 10+：通过平台通道走 MediaStore，落到公共「文档/朝暮Todo」，
///   不需要任何存储权限；
/// * Android 9 及以下：平台通道直接写外部存储的公共文档目录
///   （需要 `WRITE_EXTERNAL_STORAGE`，Manifest 里已限定 maxSdkVersion=28）；
/// * iOS：写沙盒内的 Documents/朝暮Todo，配合 Info.plist 的文件共享让用户能在
///   「文件」App 里看到并拷走 —— iOS 沙盒本身卸载也会删，只能靠用户取走；
/// * 桌面：写用户的「文档」目录，程序被删掉也不影响。
class PublicBackupExporter {
  const PublicBackupExporter({Future<Directory> Function()? documentsDirectory})
      : _documentsDirectory = documentsDirectory;

  /// 测试注入用；为 null 时用 path_provider 的标准文档目录。
  final Future<Directory> Function()? _documentsDirectory;

  static const MethodChannel _channel =
      MethodChannel('cn.lighttodo.todo/public_storage');

  /// 公共目录下的子文件夹名。
  static const String folderName = '朝暮Todo';

  /// 自动备份的固定文件名。
  ///
  /// 固定名字有两个好处：每次覆盖写，不会堆出一堆文件；
  /// 重装后也能按名字直接找到它，不用让用户挑文件。
  static const String autoSaveFileName = 'qingdan-autosave.json';

  /// 把 [files]（文件名 → 文本内容）写出去。
  ///
  /// 同名文件会被**覆盖**，不是追加。
  Future<PublicExportResult> save(Map<String, String> files) async {
    if (kIsWeb) {
      throw const PublicExportException('网页版没有可以持久保存的外部目录');
    }
    if (files.isEmpty) {
      throw const PublicExportException('没有需要写入的备份文件');
    }
    if (Platform.isAndroid) {
      return _saveOnAndroid(files);
    }
    return _saveInDocuments(files);
  }

  Future<PublicExportResult> _saveOnAndroid(Map<String, String> files) async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'saveToDocuments',
        <String, dynamic>{'files': files},
      );
      if (raw == null) {
        throw const PublicExportException('系统没有返回保存结果');
      }
      final written = <String>[
        for (final name
            in (raw['files'] as List<Object?>? ?? const <Object?>[]))
          '$name',
      ];
      return PublicExportResult(
        location: '${raw['location'] ?? '文档/$folderName'}',
        files: written,
      );
    } on MissingPluginException {
      throw const PublicExportException('这个安装包没有内置公共目录写入能力');
    } on PlatformException catch (error) {
      throw PublicExportException(
        error.message ?? '写入公共目录失败（${error.code}）',
      );
    }
  }

  /// 读回公共目录里的某个文件；不存在或读不到时返回 null。
  ///
  /// 只用于「重装后找回自动备份」这类可降级场景，所以失败一律返回 null，
  /// 不抛异常打断启动流程。
  Future<String?> read(String fileName) async {
    if (kIsWeb) return null;
    // 和写入保持一致：文件名里不允许出现路径分隔符
    final safeName = fileName.replaceAll(RegExp(r'[/\\]'), '_');
    if (Platform.isAndroid) {
      try {
        return await _channel.invokeMethod<String>(
          'readFromDocuments',
          <String, dynamic>{'name': safeName},
        );
      } on MissingPluginException {
        return null;
      } on PlatformException {
        return null;
      }
    }

    try {
      final base =
          await (_documentsDirectory ?? getApplicationDocumentsDirectory)();
      final file = File(
        '${base.path}${Platform.pathSeparator}$folderName'
        '${Platform.pathSeparator}$safeName',
      );
      if (!await file.exists()) return null;
      return await file.readAsString();
    } on FileSystemException {
      return null;
    }
  }

  /// 请求用户授权「文档」目录（或其中的「朝暮Todo」）。
  ///
  /// 授权成功后，自动备份改用 SAF 直接管理那个文件夹：能覆盖同名文件、
  /// 清理被系统改名出来的 `qingdan-autosave (1).json`，不会再越堆越多。
  ///
  /// 返回 true 表示拿到授权，false 表示用户取消。
  Future<bool> requestFolderAccess() async {
    if (kIsWeb) return false;
    // 桌面端本来就能直接读写「文档」，不存在授权问题。
    if (!Platform.isAndroid) return true;
    try {
      final granted = await _channel.invokeMethod<bool>('pickBackupFolder');
      return granted ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (error) {
      throw PublicExportException(error.message ?? '授权失败（${error.code}）');
    }
  }

  /// 当前是否已经拿到目录授权。
  Future<bool> hasFolderAccess() async {
    if (kIsWeb) return false;
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('hasFolderAccess') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 撤销目录授权。
  Future<void> releaseFolderAccess() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('releaseFolderAccess');
    } on MissingPluginException {
      // 老安装包没有这个能力，忽略。
    } on PlatformException {
      // 用户可能已经在系统设置里撤销过了，这里失败也无所谓。
    }
  }

  Future<PublicExportResult> _saveInDocuments(
    Map<String, String> files,
  ) async {
    final base =
        await (_documentsDirectory ?? getApplicationDocumentsDirectory)();
    final separator = Platform.pathSeparator;
    final dir = Directory('${base.path}$separator$folderName');
    try {
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final written = <String>[];
      for (final entry in files.entries) {
        // 文件名里不该出现路径分隔符，避免写到目录外
        final name = entry.key.replaceAll(RegExp(r'[/\\]'), '_');
        final file = File('${dir.path}$separator$name');
        await file.writeAsString(entry.value, flush: true);
        written.add(name);
      }
      return PublicExportResult(
        location: dir.path,
        files: written,
        note: Platform.isIOS
            ? 'iOS 的「文档」位于应用沙盒内，卸载同样会清掉。'
                '请用系统「文件」App 进入「我的 iPhone → 朝暮Todo」，'
                '把备份拷到 iCloud 云盘或别的设备上。'
            : null,
      );
    } on FileSystemException catch (error) {
      throw PublicExportException(
        '写入「${dir.path}」失败：${error.osError?.message ?? error.message}',
      );
    }
  }
}
