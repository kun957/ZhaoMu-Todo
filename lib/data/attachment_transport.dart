import 'dart:typed_data';

import 'attachment_blob_client.dart';
import 'sync_exception.dart';
import 'webdav_client.dart';

/// 图片通道的抽象。
///
/// 为什么把「上传/下载一张图」单独抽一层：官方同步的图片存在对象存储里
/// （`/blob/<id>`，由 Worker 兜底），网盘同步的图片就是网盘上的
/// `attachments/<id>.jpg`。两个后端协议完全不同，但 `AttachmentSync` 里
/// 「什么时候传、失败怎么退避、本地缺了怎么补」这套逻辑一模一样，不该写两遍。
///
/// 方法签名刻意和 [AttachmentBlobClient] 一一对应，好让老的后端直接套一层。
abstract class AttachmentTransport {
  /// 后端能不能用。老版本 Worker 没有 `/blob` 路由时要返回
  /// [BlobSupport.unsupported]，界面据此把图片功能整块藏起来，不报错。
  Future<BlobSupport> probe();

  /// 云端有没有这张图，有就返回字节数。
  Future<int?> sizeOf(String id);

  /// 下载一张图；云端没有返回 null（可能还没传上去，不是错误）。
  Future<Uint8List?> download(String id);

  /// 上传一张图。覆盖写，幂等。
  ///
  /// [encrypted] 表示字节是客户端加密后的密文：服务端在加密空间上会据此
  /// 拒绝明文上传（老版本 App 的图会被挡下，而不是混进加密空间）。
  Future<void> upload(String id, Uint8List bytes, {bool encrypted = false});

  /// 登记「这几张图不要了」。
  Future<void> scheduleDelete(Iterable<String> ids);

  void close();
}

/// 官方图片通道（对象存储 + Worker）。
class BlobAttachmentTransport implements AttachmentTransport {
  BlobAttachmentTransport(this._client);

  final AttachmentBlobClient _client;

  @override
  Future<BlobSupport> probe() => _client.probe();

  @override
  Future<int?> sizeOf(String id) => _client.sizeOf(id);

  @override
  Future<Uint8List?> download(String id) => _client.download(id);

  @override
  Future<void> upload(String id, Uint8List bytes, {bool encrypted = false}) =>
      _client.upload(id, bytes, encrypted: encrypted);

  @override
  Future<void> scheduleDelete(Iterable<String> ids) =>
      _client.scheduleDelete(ids);

  @override
  void close() => _client.close();
}

/// 网盘图片通道：每张图就是网盘上的一个 JPEG 文件。
///
/// 和官方通道最大的区别是「没有服务端逻辑」，所以：
/// * 不能靠服务端延迟清理 —— [scheduleDelete] 什么都不做，孤儿文件留着；
/// * 探测就是「目录建不建得出来」，建不出来就按不支持处理（例如填的地址
///   根本不是 WebDAV，PUT/PROPFIND 一律 404/405）。
class WebDavAttachmentTransport implements AttachmentTransport {
  WebDavAttachmentTransport({
    required WebDavClient client,
    required String dir,
  })  : _client = client,
        _dir = dir;

  final WebDavClient _client;

  /// `attachments` 目录相对同步目录的路径。
  final String _dir;

  @override
  Future<BlobSupport> probe() async {
    try {
      // 建目录本身就把「地址对不对、有没有写权限」验了一遍。
      await _client.ensureDirectories();
      return BlobSupport.supported;
    } on SyncApiException {
      // 认证错误要往上抛，让界面提示重新填密码；其余情况当作不支持。
      rethrow;
    } catch (_) {
      return BlobSupport.unsupported;
    }
  }

  @override
  Future<int?> sizeOf(String id) async {
    final entry = await _client.stat(_path(id), directory: false);
    return entry?.size;
  }

  @override
  Future<Uint8List?> download(String id) async {
    final result = await _client.getBytes(_path(id));
    return result.bytes;
  }

  @override
  Future<void> upload(String id, Uint8List bytes, {bool encrypted = false}) async {
    await _client.putBytes(_path(id), bytes, contentType: 'image/jpeg');
  }

  @override
  Future<void> scheduleDelete(Iterable<String> ids) async {
    // 刻意不删：删除这个动作本身也要传播，立刻删会让还没同步到的设备看到
    // 空图。网盘没有「延迟清理」这种服务端能力，所以选择留着 —— 孤儿图片
    // 只占网盘空间，不影响任何正确性；真嫌占地方，用户可以在网盘里自己清。
  }

  /// 关掉底层连接池。外部传进来的 client 由调用方负责（[WebDavClient]
  /// 内部会判断所有权，这里直接关不会误伤）。
  @override
  void close() => _client.close();

  String _path(String id) =>
      _dir.isEmpty ? '$id.jpg' : '$_dir/$id.jpg';
}
