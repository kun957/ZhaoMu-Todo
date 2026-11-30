import 'dart:io';
import 'dart:typed_data';

import 'public_backup_exporter.dart';

/// 一次图片同步的结果。
class AttachmentSyncResult {
  const AttachmentSyncResult({
    this.uploaded = 0,
    this.deleted = 0,
    this.total = 0,
    this.error,
  });

  /// 本次新写/覆盖到公共目录的图片数。
  final int uploaded;

  /// 本次从公共目录清掉的失效图片数。
  final int deleted;

  /// 公共目录里最终留着的图片数。
  final int total;

  /// 失败原因；null 表示成功。失败不影响 JSON 备份。
  final String? error;

  bool get failed => error != null;
}

/// 从公共目录恢复回来的图片。
class RestoredAttachments {
  const RestoredAttachments({this.files = const <String, int>{}, this.error});

  /// 文件名 → 字节数。
  final Map<String, int> files;

  /// 失败原因；null 表示成功。
  final String? error;

  bool get failed => error != null;
}

/// 笔记图片的旁挂备份。
///
/// 图片不写进 JSON（会让备份膨胀十倍，而自动备份每次改动都写一遍），
/// 而是同步到「文档/朝暮Todo/attachments/」。这样：
/// * 手动备份只要把整个「朝暮Todo」目录拷走，图片自然跟着走；
/// * 卸载重装后恢复笔记，图片能一起找回来；
/// * JSON 格式和私有目录结构完全不变，旧备份照常能导入。
///
/// 同步方向只有两条：[syncOut] 是日常增量上传，[restoreInto] 是恢复时读回。
class NoteAttachmentBackup {
  const NoteAttachmentBackup(this._exporter);

  final PublicBackupExporter _exporter;

  /// 只认插入图片时产出的 `.jpg`。
  static const String _extension = '.jpg';

  /// 把私有目录里的图片增量同步到公共目录。
  ///
  /// [keep] 是「笔记正文里还引用着的图片」。传了就按它决定公共目录该留哪些：
  /// 恢复不完整、本地暂时缺图时，只要正文还引用着，就绝不删公共目录那份。
  /// 不传则按本地文件集合判断（离线场景）。
  ///
  /// [pruneRemote] 控制是否删除公共目录里多余的图片。
  /// **库是空的时候必须传 false**：全新安装 / 待恢复的空库如果传 true，
  /// 会把上一份备份里的图片当成「失效」清掉，那就真丢数据了。
  Future<AttachmentSyncResult> syncOut(
    Directory privateDir, {
    Set<String>? keep,
    bool pruneRemote = true,
  }) async {
    try {
      final local = await localSizes(privateDir);
      final remote = await _exporter.listAttachments();

      // 只传「公共目录没有」或「大小不一样」的：绝大多数时候这里是空的，
      // 自动备份每次改动只多一次目录列举。
      final upload = <String, Uint8List>{};
      for (final entry in local.entries) {
        final remoteSize = remote[entry.key];
        if (remoteSize != null && remoteSize == entry.value) continue;
        final file = File('${privateDir.path}${Platform.pathSeparator}'
            '${entry.key}');
        if (!await file.exists()) continue;
        upload[entry.key] = await file.readAsBytes();
      }
      if (upload.isNotEmpty) {
        await _exporter.writeAttachments(upload);
      }

      var deleted = 0;
      if (pruneRemote) {
        final desired = keep ?? local.keys.toSet();
        final stale = <String>[
          for (final name in remote.keys)
            if (!desired.contains(name)) name,
        ];
        if (stale.isNotEmpty) {
          await _exporter.deleteAttachments(stale);
          deleted = stale.length;
        }
      }

      return AttachmentSyncResult(
        uploaded: upload.length,
        deleted: deleted,
        total: local.length,
      );
    } catch (error) {
      // 图片同步失败不能影响文字备份：调用方只把它当成「图片没跟上」。
      return AttachmentSyncResult(error: '$error');
    }
  }

  /// 把公共目录里的图片写回私有目录。
  ///
  /// [only] 非空时只处理这些文件名（通常传「笔记正文里还引用着的图片」），
  /// 这样已删图片的残留不会被重新拷回来。
  ///
  /// 同名文件大小一致就跳过；不一致时以备份为准覆盖 —— 恢复的意义就是
  /// 把数据变回备份那一刻，本地那份可能是卸载前写坏的。
  Future<RestoredAttachments> restoreInto(
    Directory privateDir, {
    Set<String>? only,
  }) async {
    try {
      var remote = await _exporter.listAttachments();
      if (only != null) {
        remote = <String, int>{
          for (final entry in remote.entries)
            if (only.contains(entry.key)) entry.key: entry.value,
        };
      }
      if (remote.isEmpty) return const RestoredAttachments();

      final bytes = await _exporter.readAttachments(remote.keys);
      if (bytes.isEmpty) return const RestoredAttachments();

      if (!await privateDir.exists()) {
        await privateDir.create(recursive: true);
      }

      final restored = <String, int>{};
      for (final entry in bytes.entries) {
        final file = File(
          '${privateDir.path}${Platform.pathSeparator}${entry.key}',
        );
        final existingSize = await file.exists() ? await file.length() : -1;
        if (existingSize != entry.value.length) {
          await file.writeAsBytes(entry.value, flush: true);
        }
        restored[entry.key] = entry.value.length;
      }
      return RestoredAttachments(files: restored);
    } catch (error) {
      return RestoredAttachments(error: '$error');
    }
  }

  /// 私有目录里现有的图片：文件名 → 字节数。
  Future<Map<String, int>> localSizes(Directory privateDir) async {
    if (!await privateDir.exists()) return const <String, int>{};
    final sizes = <String, int>{};
    await for (final entity in privateDir.list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (!name.toLowerCase().endsWith(_extension)) continue;
      sizes[name] = await entity.length();
    }
    return sizes;
  }
}
