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
  const PublicBackupExporter({
    Future<Directory> Function()? documentsDirectory,
    this.subdir = '',
    this.fallbackToRoot = false,
  }) : _documentsDirectory = documentsDirectory;

  /// 测试注入用；为 null 时用 path_provider 的标准文档目录。
  final Future<Directory> Function()? _documentsDirectory;

  /// 当前空间在「朝暮Todo」下的子目录；空串表示直接写根目录。
  ///
  /// 本机空间和老版本迁移过来的账号空间用根目录或 `本机/`，账号空间用
  /// 自己的账号名，这样两个人的备份永远不会互相覆盖。
  final String subdir;

  /// 读不到自己的子目录时，是否回退去老版本的根目录找。
  ///
  /// 只给本机空间开：老版本把备份直接写在根目录，升级后本机空间第一次
  /// 读不到 `本机/`，需要回退才不会让用户以为备份丢了。账号空间不开，
  /// 否则会把本机（或别的账号）的备份当成自己的数据恢复进来。
  final bool fallbackToRoot;

  /// 过通道用的安全子目录名：不允许出现路径分隔符。
  String get _safeSubdir => subdir.replaceAll(RegExp(r'[/\\]'), '_').trim();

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
        <String, dynamic>{'files': files, 'subdir': _safeSubdir},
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
    final primary = await _readInDir(safeName, _safeSubdir);
    if (primary != null || !fallbackToRoot || _safeSubdir.isEmpty) {
      return primary;
    }
    // 老版本的备份写在根目录，本机空间升级后第一次读不到自己的子目录。
    return _readInDir(safeName, '');
  }

  /// 在指定子目录里读一个文件（空串 = 根目录）。
  Future<String?> _readInDir(String safeName, String dir) async {
    final safeDir = dir.replaceAll(RegExp(r'[/\\]'), '_').trim();
    if (Platform.isAndroid) {
      try {
        return await _channel.invokeMethod<String>(
          'readFromDocuments',
          <String, dynamic>{'name': safeName, 'subdir': safeDir},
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
        '${_dirFor(base, safeDir).path}${Platform.pathSeparator}$safeName',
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

  // ------------------------------------------------------------ 笔记图片
  //
  // 图片不塞进 JSON：一张压缩后的照片 200~400KB，几十张就会把备份撑到几十 MB，
  // 而自动备份是每次改动都写一遍。这里改成旁挂在同一个「朝暮Todo」目录下的
  // `attachments/` 里 —— 手动备份时把整个目录拷走，图片自然跟着走；恢复时
  // 再按文件名从那里读回来。JSON 的格式、私有目录的结构都不用变。

  /// 公共备份目录里存笔记图片的子目录名。
  static const String attachmentsFolderName = 'attachments';

  /// 公共目录里已备份的图片：文件名 → 字节数。
  ///
  /// 目录不存在、平台不支持（网页版）、通道缺失时都返回空表 ——
  /// 图片同步是尽力而为，不能因此让文字备份失败。
  ///
  /// 本机空间会额外合并老版本根目录 `attachments/` 里的图片（[fallbackToRoot]），
  /// 同名以子目录那份为准。
  Future<Map<String, int>> listAttachments() async {
    final primary = await _listAttachmentsIn(_safeSubdir);
    if (!fallbackToRoot || _safeSubdir.isEmpty) return primary;
    final legacy = await _listAttachmentsIn('');
    if (legacy.isEmpty) return primary;
    return <String, int>{...legacy, ...primary};
  }

  Future<Map<String, int>> _listAttachmentsIn(String dir) async {
    final safeDir = dir.replaceAll(RegExp(r'[/\\]'), '_').trim();
    if (kIsWeb) return const <String, int>{};
    if (Platform.isAndroid) {
      try {
        final raw = await _channel.invokeMethod<List<Object?>>(
          'listAttachments',
          <String, dynamic>{'subdir': safeDir},
        );
        final out = <String, int>{};
        for (final row in raw ?? const <Object?>[]) {
          if (row is! Map) continue;
          final name = '${row['name'] ?? ''}'.trim();
          if (name.isEmpty) continue;
          out[name] = int.tryParse('${row['size'] ?? 0}') ?? 0;
        }
        return out;
      } on MissingPluginException {
        return const <String, int>{};
      } on PlatformException {
        return const <String, int>{};
      }
    }
    final folder = await _attachmentsDirectory(create: false, dir: safeDir);
    if (folder == null) return const <String, int>{};
    final out = <String, int>{};
    await for (final entity in folder.list()) {
      if (entity is File) {
        out[_baseName(entity.path)] = await entity.length();
      }
    }
    return out;
  }

  /// 把图片写进公共目录的 `attachments/`，同名覆盖。
  ///
  /// Android 上按 4MB 分批过通道，避免一次传太多字节把内存顶起来。
  Future<void> writeAttachments(Map<String, Uint8List> files) async {
    final safe = <String, Uint8List>{};
    for (final entry in files.entries) {
      final name = _safeName(entry.key);
      if (name.isEmpty) continue;
      safe[name] = entry.value;
    }
    if (safe.isEmpty) return;

    if (Platform.isAndroid) {
      var batch = <String, Uint8List>{};
      var bytes = 0;
      Future<void> flush() async {
        if (batch.isEmpty) return;
        await _channel.invokeMethod<void>(
          'writeAttachments',
          <String, dynamic>{'files': batch, 'subdir': _safeSubdir},
        );
        batch = <String, Uint8List>{};
        bytes = 0;
      }

      for (final entry in safe.entries) {
        batch[entry.key] = entry.value;
        bytes += entry.value.length;
        if (bytes >= 4 * 1024 * 1024) await flush();
      }
      await flush();
      return;
    }

    final dir = (await _attachmentsDirectory(create: true))!;
    final separator = Platform.pathSeparator;
    for (final entry in safe.entries) {
      final file = File('${dir.path}$separator${entry.key}');
      await file.writeAsBytes(entry.value, flush: true);
    }
  }

  /// 删除公共目录里的若干图片。
  ///
  /// 本机空间会连老版本根目录 `attachments/` 里的同名文件一起删（[fallbackToRoot]），
  /// 否则升级后旧图片会一直留在根目录里。
  Future<void> deleteAttachments(Iterable<String> names) async {
    await _deleteAttachmentsIn(names, _safeSubdir);
    if (fallbackToRoot && _safeSubdir.isNotEmpty) {
      await _deleteAttachmentsIn(names, '');
    }
  }

  Future<void> _deleteAttachmentsIn(
    Iterable<String> names,
    String dir,
  ) async {
    final safeDir = dir.replaceAll(RegExp(r'[/\\]'), '_').trim();
    final safe = <String>[];
    for (final name in names) {
      final cleaned = _safeName(name);
      if (cleaned.isNotEmpty) safe.add(cleaned);
    }
    if (safe.isEmpty) return;

    if (Platform.isAndroid) {
      await _channel.invokeMethod<void>(
        'deleteAttachments',
        <String, dynamic>{'names': safe, 'subdir': safeDir},
      );
      return;
    }

    final folder = await _attachmentsDirectory(create: false, dir: safeDir);
    if (folder == null) return;
    final separator = Platform.pathSeparator;
    for (final name in safe) {
      try {
        final file = File('${folder.path}$separator$name');
        if (await file.exists()) await file.delete();
      } on FileSystemException {
        // 删不掉就留着，下次同步再试；不能因此打断恢复流程。
      }
    }
  }

  /// 读回公共目录里的图片，只返回真实存在的。
  ///
  /// 一张一张读：恢复时没必要把几十 MB 一次性读进内存。
  /// 本机空间在主目录里找不到的图片会再去老根目录找一次（[fallbackToRoot]）。
  Future<Map<String, Uint8List>> readAttachments(Iterable<String> names) async {
    final primary = await _readAttachmentsIn(names, _safeSubdir);
    if (!fallbackToRoot || _safeSubdir.isEmpty) return primary;

    final missing = <String>[
      for (final raw in names)
        if (!primary.containsKey(_safeName(raw))) raw,
    ];
    if (missing.isEmpty) return primary;
    final legacy = await _readAttachmentsIn(missing, '');
    if (legacy.isEmpty) return primary;
    return <String, Uint8List>{...legacy, ...primary};
  }

  Future<Map<String, Uint8List>> _readAttachmentsIn(
    Iterable<String> names,
    String dir,
  ) async {
    final safeDir = dir.replaceAll(RegExp(r'[/\\]'), '_').trim();
    final out = <String, Uint8List>{};
    final android = Platform.isAndroid;
    // 桌面/iOS 只需定位一次目录，别在循环里反复 stat。
    final folder =
        android ? null : await _attachmentsDirectory(create: false, dir: safeDir);
    for (final raw in names) {
      final name = _safeName(raw);
      if (name.isEmpty) continue;
      try {
        if (android) {
          final bytes = await _channel.invokeMethod<Uint8List>(
            'readAttachment',
            <String, dynamic>{'name': name, 'subdir': safeDir},
          );
          if (bytes != null && bytes.isNotEmpty) out[name] = bytes;
          continue;
        }
        if (folder == null) return out;
        final file = File('${folder.path}${Platform.pathSeparator}$name');
        if (!await file.exists()) continue;
        out[name] = await file.readAsBytes();
      } on Exception {
        // 单张读失败不影响其它图片
        continue;
      }
    }
    return out;
  }

  /// 公共目录下的 `attachments/`。桌面/iOS 直接建目录，Android 走平台通道。
  ///
  /// [dir] 为空时用当前空间的子目录；传空串表示老版本的根目录。
  Future<Directory?> _attachmentsDirectory({
    required bool create,
    String? dir,
  }) async {
    final base =
        await (_documentsDirectory ?? getApplicationDocumentsDirectory)();
    final separator = Platform.pathSeparator;
    final spaceDir = _dirFor(base, dir ?? _safeSubdir);
    final folder = Directory(
      '${spaceDir.path}$separator$attachmentsFolderName',
    );
    if (await folder.exists()) return folder;
    if (!create) return null;
    await folder.create(recursive: true);
    return folder;
  }

  /// 备份目录：`文档/朝暮Todo` 或 `文档/朝暮Todo/<子目录>`。
  ///
  /// 子目录为空表示老版本的位置（根目录），从老版本迁移过来的账号空间还在用，
  /// 这样升级后第一份备份仍然写回原处，不会突然找不到。
  Directory _dirFor(Directory base, String dir) {
    final safe = dir.replaceAll(RegExp(r'[/\\]'), '_').trim();
    final separator = Platform.pathSeparator;
    if (safe.isEmpty) {
      return Directory('${base.path}$separator$folderName');
    }
    return Directory('${base.path}$separator$folderName$separator$safe');
  }

  /// 文件名里不允许出现路径分隔符，避免写到目录外。
  ///
  /// 和 [save] 的处理保持一致：替换而不是拒绝，这样旧备份里的怪名字也能对上。
  static String _safeName(String raw) =>
      raw.replaceAll(RegExp(r'[/\\]'), '_').trim();

  static String _baseName(String path) => path.split(Platform.pathSeparator).last;

  Future<PublicExportResult> _saveInDocuments(
    Map<String, String> files,
  ) async {
    final base =
        await (_documentsDirectory ?? getApplicationDocumentsDirectory)();
    final separator = Platform.pathSeparator;
    final dir = _dirFor(base, _safeSubdir);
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
