import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'version_check.dart';

/// 下载或安装为什么没成功。
///
/// 分得这么细是因为用户接下来的动作完全不同：没网要等网，空间不足要清
/// 空间，没授权要去设置里点一下 —— 一律回一句「更新失败」等于让他自己猜。
enum ApkUpdateError {
  /// 没网、超时、下载中途连接断了。
  network,

  /// 地址可用，但服务器给了非 200 / 非 206。
  server,

  /// 写文件失败：空间不足、目录不可写。
  storage,

  /// 系统里没有能处理 APK 的安装器（极少数定制 ROM）。
  install,

  /// 当前平台不支持应用内更新（桌面、Web）。
  unsupported,
}

/// 带着原因和一句人话的失败。
///
/// 带上 [message] 是为了让 UI 直接显示，不必自己再按 [reason] 拼一遍文案 ——
/// 同一个「网络错误」在「开始下载前」和「下到 80% 断了」两种场合说的话不一样。
class ApkUpdateFailure implements Exception {
  const ApkUpdateFailure(this.reason, this.message);

  final ApkUpdateError reason;
  final String message;

  @override
  String toString() => message;
}

/// 下载进度回调：已下载字节 + 总字节（服务器没给 Content-Length 时为 null）。
typedef ApkProgress = void Function(int received, int? total);

/// 交给系统安装器的结果。
enum InstallResult {
  /// 已经拉起系统安装器，用户随后会看到「是否安装」弹框。
  installed,

  /// 用户还没允许「安装未知应用」，界面要引导他去开。
  needPermission,

  /// 拉不起来：文件丢了、没有安装器、系统拦了。
  failed,

  /// 这个平台不走应用内安装。
  unsupported,
}

const MethodChannel _appChannel = MethodChannel('cn.lighttodo.todo/app');

/// App 内更新：把安装包下到本地，再交给系统安装器。
///
/// 为什么值得自己做：原来「立即更新」是把 GitHub 直链丢给浏览器，用户要先
/// 在浏览器里等 45 MB 下完，再从下载列表里点开、再确认未知来源 —— 中途任何
/// 一步都可能直接放弃。改成应用内下载后，用户只按一次「安装」。
///
/// **做不到的部分要说清楚**：普通 Android 设备上应用不能自己装包，系统一定
/// 会弹「是否安装此应用」让用户确认。这是 8.0 起的安全设计，换任何库都绕不过
/// 去；真要全静默只有 root / 系统签名 / 设备所有者（Device Owner）三条路。
class ApkUpdater {
  ApkUpdater({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// 下载目录名。**必须**和 res/xml/file_paths.xml 里的 `path="updates/"`
  /// 保持一致：那边是 FileProvider 的暴露范围，改了这边不改那边，安装器就会
  /// 拿不到文件，表现是「解析安装包出现问题」。
  static const String _dirName = 'updates';

  /// 当前平台能不能走应用内更新。
  static bool get supported => !kIsWeb && Platform.isAndroid;

  /// 下载安装包，返回本地文件。
  ///
  /// [shouldStop] 每收一块数据问一次，返回 true 就断开连接、停在当前进度；
  /// 下次进来会从断点接着下（[UpdateInfo.size] 已知时才会续传）。
  Future<File> download(
    UpdateInfo info, {
    ApkProgress? onProgress,
    bool Function()? shouldStop,
  }) async {
    if (!supported) {
      throw const ApkUpdateFailure(ApkUpdateError.unsupported, '这个平台不支持应用内更新');
    }

    final uri = Uri.tryParse(info.url);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      throw const ApkUpdateFailure(ApkUpdateError.server, '下载地址不可用');
    }

    final Directory dir;
    final File file;
    try {
      dir = await _updateDir();
      file = File('${dir.path}/${_fileName(info.version)}');
      // 顺手清掉别的版本：cache 里堆着几个 45 MB 的旧包，用户根本不知道能删
      await _purgeStale(dir, keep: file.path);
    } on FileSystemException catch (err) {
      throw ApkUpdateFailure(ApkUpdateError.storage, _storageMessage(err));
    }

    var existing = await _lengthOf(file);
    final expected = info.size;

    // 已经下完整了（上次装完没删，这次重新点）：直接复用，别让用户白等一遍
    if (expected != null && existing == expected) {
      onProgress?.call(existing, existing);
      return file;
    }
    // 服务器没给大小就判断不出残缺文件是否完整；比预期还大的更可疑。
    // 两种情况都从头下，宁可多花流量，也不能把半个包交给安装器。
    if (expected == null || existing > expected) {
      await _deleteQuietly(file);
      existing = 0;
    }

    final request = http.Request('GET', uri);
    if (existing > 0) request.headers['range'] = 'bytes=$existing-';

    final http.StreamedResponse response;
    try {
      response = await _client.send(request);
    } on Exception catch (err) {
      throw ApkUpdateFailure(_classify(err), _startMessage(err));
    }

    // 206 才是续传命中。服务器无视 Range 直接给 200 时，只能从零写，
    // 否则新内容和旧内容会接在一起，得到一个大小对得上但打不开的包。
    if (response.statusCode == 206) {
      // 接着写
    } else if (response.statusCode == 200) {
      existing = 0;
    } else {
      throw ApkUpdateFailure(
        ApkUpdateError.server,
        '服务器返回 ${response.statusCode}，稍后再试',
      );
    }

    final total = expected ??
        (response.contentLength == null
            ? null
            : existing + response.contentLength!);

    var received = existing;
    var lastReportAt = 0;
    var lastPercent = -1;
    void report() {
      final now = DateTime.now().millisecondsSinceEpoch;
      final percent = total == null || total <= 0 ? -1 : received * 100 ~/ total;
      // 每块都 setState 会让进度条抖成雪花：700 多次重建换不来更多信息，
      // 150 ms 或 1% 的粒度够用了。
      if (now - lastReportAt < 150 && percent == lastPercent) return;
      lastReportAt = now;
      lastPercent = percent;
      onProgress?.call(received, total);
    }

    report();

    final raf = await _openForWrite(file, append: existing > 0);
    try {
      await for (final chunk in response.stream) {
        if (shouldStop?.call() ?? false) break;
        await raf.writeFrom(chunk);
        received += chunk.length;
        report();
      }
      await raf.flush();
    } on FileSystemException catch (err) {
      // 必须排在 `on Exception` 前面：FileSystemException 也是 Exception，
      // 顺序反了会被前一个分支吃掉，把「空间不足」误报成「网络中断」。
      throw ApkUpdateFailure(ApkUpdateError.storage, _storageMessage(err));
    } on Exception {
      throw ApkUpdateFailure(
        ApkUpdateError.network,
        '下载中断（已下 ${formatUpdateSize(received)}），可以重试接着下',
      );
    } finally {
      await raf.close();
    }

    // 用户点了取消：停在这里，不报错也不装，下次从断点继续
    if (shouldStop?.call() ?? false) return file;

    // 大小对不上说明流被中间层截断了。半个 APK 交给安装器只会得到
    // 「解析安装包出现问题」，删掉重下比让用户猜更省事。
    if (total != null && received != total) {
      await _deleteQuietly(file);
      throw ApkUpdateFailure(
        ApkUpdateError.network,
        '下载不完整（${formatUpdateSize(received)} / ${formatUpdateSize(total)}），请重试',
      );
    }

    onProgress?.call(received, total);
    return file;
  }

  /// 把下载好的包交给系统安装器。
  Future<InstallResult> install(File apk) async {
    if (!supported) return InstallResult.unsupported;
    final String? result;
    try {
      result = await _appChannel
          .invokeMethod<String>('installApk', {'path': apk.path});
    } on PlatformException {
      return InstallResult.failed;
    } on MissingPluginException {
      return InstallResult.failed;
    }
    switch (result) {
      case 'installed':
        return InstallResult.installed;
      case 'need_permission':
        return InstallResult.needPermission;
      default:
        return InstallResult.failed;
    }
  }

  /// 现在是否允许安装来自本应用的未知来源安装包。
  ///
  /// 判断不了时返回 true：宁可让用户多点一次系统弹框，也别把他卡在
  /// 「请去开启权限」而其实已经开着。
  Future<bool> canInstallPackages() async {
    if (!supported) return false;
    try {
      return await _appChannel.invokeMethod<bool>('canInstallPackages') ?? true;
    } on PlatformException {
      return true;
    } on MissingPluginException {
      return true;
    }
  }

  /// 跳到「允许安装未知应用」的开关页。
  Future<bool> openInstallPermissionSettings() async {
    if (!supported) return false;
    try {
      return await _appChannel
              .invokeMethod<bool>('openInstallPermissionSettings') ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  // ---- 后台下载通知：下载在 Dart 跑，通知条由原生 UpdateDownloadService 挂 ----
  //
  // 这五个方法只是把状态转告给原生通知，任何一个失败都不该影响下载本身，
  // 所以全部静默吞掉 PlatformException / MissingPluginException（测试环境）。

  /// 挂上「正在下载」的常驻通知（进度条）。
  Future<void> notifyDownloadStart(String version) =>
      _notify('updateNotifyStart', {'version': version});

  /// 刷新通知上的进度。[total] 为 null 时通知走不确定态。
  Future<void> notifyDownloadProgress(int received, int? total) => _notify(
      'updateNotifyProgress', {'received': received, 'total': total ?? 0});

  /// 下载完成：通知换成「点此安装」，点击直接拉起系统安装界面。
  Future<void> notifyDownloadComplete(String path, String version) =>
      _notify('updateNotifyComplete', {'path': path, 'version': version});

  /// 下载失败：通知报一句原因，点开回 App。
  Future<void> notifyDownloadFail(String message, String version) =>
      _notify('updateNotifyFail', {'message': message, 'version': version});

  /// 撤掉下载通知（用户取消，或安装器已经拉起、无需再挂）。
  Future<void> notifyDownloadStop() => _notify('updateNotifyStop', {});

  Future<void> _notify(String method, Map<String, Object?> args) async {
    if (!supported) return;
    try {
      await _appChannel.invokeMethod<void>(method, args);
    } on PlatformException {
      // 原生侧的任何异常都只是通知没了，下载还要继续
    } on MissingPluginException {
      // 测试环境没有原生通道
    }
  }

  void dispose() => _client.close();

  Future<Directory> _updateDir() async {
    final base = await getTemporaryDirectory();
    final dir = Directory('${base.path}/$_dirName');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 文件名只用 ASCII：中文名进 Intent 的 `content://` 时，个别 ROM 的安装器
  /// 会把它当成乱码，然后在弹框里报「解析失败」，且没有任何可查的线索。
  String _fileName(String version) {
    final safe = version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
    return 'zhaomu-todo-$safe.apk';
  }

  Future<int> _lengthOf(File file) async {
    try {
      if (!await file.exists()) return 0;
      return await file.length();
    } on FileSystemException {
      return 0;
    }
  }

  Future<RandomAccessFile> _openForWrite(File file, {required bool append}) async {
    try {
      return await file.open(mode: append ? FileMode.append : FileMode.write);
    } on FileSystemException catch (err) {
      throw ApkUpdateFailure(ApkUpdateError.storage, _storageMessage(err));
    }
  }

  Future<void> _purgeStale(Directory dir, {required String keep}) async {
    try {
      await for (final entity in dir.list()) {
        if (entity is File && entity.path != keep) {
          await entity.delete();
        }
      }
    } on FileSystemException {
      // 清不掉就算了，不能因为缓存清理失败把这次更新也一起拦下
    }
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // 删不掉时下一轮 `_purgeStale` 还会再试一次
    }
  }

  ApkUpdateError _classify(Object err) {
    if (err is SocketException) return ApkUpdateError.network;
    if (err is TimeoutException) return ApkUpdateError.network;
    if (err is http.ClientException) return ApkUpdateError.network;
    if (err is FileSystemException) return ApkUpdateError.storage;
    return ApkUpdateError.network;
  }

  String _startMessage(Object err) {
    if (err is FileSystemException) return _storageMessage(err);
    if (err is SocketException) return '连不上服务器，检查一下网络';
    if (err is TimeoutException) return '服务器没响应，稍后再试';
    return '下载失败，稍后再试';
  }

  String _storageMessage(FileSystemException err) {
    final code = err.osError?.errorCode;
    // ENOSPC（28）：手机存储满了。这是唯一能给出确切建议的错误码。
    if (code == 28) return '存储空间不足，清理后再试';
    return '写入文件失败，清理存储空间后再试';
  }
}
