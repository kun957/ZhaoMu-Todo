// 笔记图片的旁挂备份：同步到「文档/朝暮Todo/attachments」，恢复时读回。
//
// 图片不放进 JSON，而是和 JSON 一起放在同一个目录里。这里在临时目录上
// 模拟「应用私有目录 → 公共文档目录」的往返，重点验证三件事：
// 1. 只上传新增/变化的文件，不重复搬同样的图；
// 2. 本地删掉的图会从公共目录清走（空库时必须能关掉这个行为）；
// 3. 恢复时按文件名读回，内容一个字节都不能变。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/note_attachment_backup.dart';
import 'package:todo/data/public_backup_exporter.dart';

void main() {
  late Directory docs;
  late Directory privateDir;
  late PublicBackupExporter exporter;
  late NoteAttachmentBackup backup;

  setUp(() async {
    docs = await Directory.systemTemp.createTemp('qingdan_attach_');
    privateDir = await Directory('${docs.path}${Platform.pathSeparator}private')
        .create(recursive: true);
    exporter = PublicBackupExporter(documentsDirectory: () async => docs);
    backup = NoteAttachmentBackup(exporter);
  });

  tearDown(() async {
    if (await docs.exists()) await docs.delete(recursive: true);
  });

  Future<void> writeLocal(String name, List<int> bytes) async {
    await File('${privateDir.path}${Platform.pathSeparator}$name')
        .writeAsBytes(bytes);
  }

  Uint8List bytesOf(int seed, {int length = 64}) =>
      Uint8List.fromList(List<int>.generate(length, (i) => (seed + i) % 256));

  test('私有目录里的图片会同步到公共目录，内容原样', () async {
    await writeLocal('a.jpg', bytesOf(1));
    await writeLocal('b.jpg', bytesOf(2, length: 128));

    final result = await backup.syncOut(privateDir);

    expect(result.failed, isFalse);
    expect(result.uploaded, 2);
    expect(result.total, 2);

    final remote = await exporter.listAttachments();
    expect(remote.keys.toSet(), {'a.jpg', 'b.jpg'});
    expect(remote['b.jpg'], 128);

    final readBack = await exporter.readAttachments(['a.jpg']);
    expect(readBack['a.jpg'], bytesOf(1));
  });

  test('第二次同步不会重复上传没变化的图', () async {
    await writeLocal('a.jpg', bytesOf(3));
    await backup.syncOut(privateDir);

    final again = await backup.syncOut(privateDir);
    expect(again.uploaded, 0);
    expect(again.deleted, 0);
    expect(again.total, 1);
  });

  test('本地删掉的图会从公共目录清走', () async {
    await writeLocal('a.jpg', bytesOf(4));
    await writeLocal('b.jpg', bytesOf(5));
    await backup.syncOut(privateDir);

    await File('${privateDir.path}${Platform.pathSeparator}b.jpg').delete();
    final result = await backup.syncOut(privateDir);

    expect(result.deleted, 1);
    final remote = await exporter.listAttachments();
    expect(remote.keys.toSet(), {'a.jpg'});
  });

  test('pruneRemote 为 false 时绝不删公共目录 —— 空库恢复的保险', () async {
    await writeLocal('a.jpg', bytesOf(6));
    await backup.syncOut(privateDir);

    // 模拟「全新安装 / 空库」：私有目录是空的
    await File('${privateDir.path}${Platform.pathSeparator}a.jpg').delete();
    final result = await backup.syncOut(privateDir, pruneRemote: false);

    expect(result.deleted, 0);
    expect((await exporter.listAttachments()).keys.toSet(), {'a.jpg'});
  });

  test('keep 里的图即使本地暂时缺失，也不从公共目录删掉', () async {
    await writeLocal('a.jpg', bytesOf(13));
    await backup.syncOut(privateDir);

    // 恢复不完整：正文还引用着 a.jpg，但私有目录里暂时没有这个文件
    await File('${privateDir.path}${Platform.pathSeparator}a.jpg').delete();
    final result = await backup.syncOut(
      privateDir,
      keep: {'a.jpg'},
      pruneRemote: true,
    );

    expect(result.deleted, 0);
    expect((await exporter.listAttachments()).keys.toSet(), {'a.jpg'});
  });

  test('只同步 .jpg，临时文件之类不会混进去', () async {
    await writeLocal('a.jpg', bytesOf(7));
    await writeLocal('notes.txt', [1, 2, 3]);

    final result = await backup.syncOut(privateDir);
    expect(result.total, 1);
    expect((await exporter.listAttachments()).keys.toSet(), {'a.jpg'});
  });

  test('恢复：清空的私有目录能按备份读回图片', () async {
    await writeLocal('a.jpg', bytesOf(8));
    await writeLocal('b.jpg', bytesOf(9, length: 200));
    await backup.syncOut(privateDir);

    // 模拟卸载重装：私有目录整个没了
    await privateDir.delete(recursive: true);
    expect(await privateDir.exists(), isFalse);

    final restored = await backup.restoreInto(privateDir);

    expect(restored.failed, isFalse);
    expect(restored.files.keys.toSet(), {'a.jpg', 'b.jpg'});
    expect(
      await File('${privateDir.path}${Platform.pathSeparator}a.jpg').readAsBytes(),
      bytesOf(8),
    );
    expect(
      await File('${privateDir.path}${Platform.pathSeparator}b.jpg').length(),
      200,
    );
  });

  test('恢复时只处理笔记还引用着的图片', () async {
    await writeLocal('kept.jpg', bytesOf(10));
    await writeLocal('dropped.jpg', bytesOf(11));
    await backup.syncOut(privateDir);

    await privateDir.delete(recursive: true);
    final restored = await backup.restoreInto(
      privateDir,
      only: {'kept.jpg'},
    );

    expect(restored.files.keys.toSet(), {'kept.jpg'});
    expect(
      await File('${privateDir.path}${Platform.pathSeparator}kept.jpg').exists(),
      isTrue,
    );
    expect(
      await File('${privateDir.path}${Platform.pathSeparator}dropped.jpg').exists(),
      isFalse,
    );
  });

  test('公共目录里没有图时恢复是空操作，不报错', () async {
    final restored = await backup.restoreInto(privateDir);
    expect(restored.failed, isFalse);
    expect(restored.files, isEmpty);
  });

  test('本地已有同尺寸文件时跳过重写', () async {
    await writeLocal('a.jpg', bytesOf(12));
    await backup.syncOut(privateDir);

    final before = await File(
      '${privateDir.path}${Platform.pathSeparator}a.jpg',
    ).lastModified();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await backup.restoreInto(privateDir);
    final after = await File(
      '${privateDir.path}${Platform.pathSeparator}a.jpg',
    ).lastModified();

    expect(after, before);
  });
}
