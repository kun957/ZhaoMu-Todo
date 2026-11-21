// 公共目录导出：确认备份真的落到了「应用私有目录之外」的位置。
//
// 测试跑在桌面环境，走的是 `_saveInDocuments` 分支；Android 的 MediaStore
// 分支由平台通道负责，这里只验证 Dart 侧的契约（文件名、内容、目录、错误）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/public_backup_exporter.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('qingdan_public_export_');
  });

  tearDown(() async {
    if (await temp.exists()) {
      await temp.delete(recursive: true);
    }
  });

  PublicBackupExporter exporter() =>
      PublicBackupExporter(documentsDirectory: () async => temp);

  Directory folder() =>
      Directory('${temp.path}${Platform.pathSeparator}朝暮Todo');

  test('写到「文档/朝暮Todo」，文件名和内容原样保留', () async {
    final result = await exporter().save(<String, String>{
      'qingdan-backup-20261118-093000.json': '{"app":"朝暮Todo"}',
    });

    expect(result.files, <String>[
      'qingdan-backup-20261118-093000.json',
    ]);
    expect(result.location, folder().path);
    expect(result.isEmpty, isFalse);
    expect(await folder().exists(), isTrue);

    final json = File(
      '${folder().path}${Platform.pathSeparator}qingdan-backup-20261118-093000.json',
    );
    expect(await json.readAsString(), '{"app":"朝暮Todo"}');
  });

  test('同一秒重复导出会覆盖同名文件，不会写坏目录', () async {
    final first = await exporter().save(<String, String>{'a.json': 'v1'});
    final second = await exporter().save(<String, String>{'a.json': 'v2'});

    expect(first.files, second.files);
    final file = File(
      '${folder().path}${Platform.pathSeparator}a.json',
    );
    expect(await file.readAsString(), 'v2');
  });

  test('文件名里的路径分隔符会被替换，写不出「朝暮Todo」目录', () async {
    final result = await exporter().save(<String, String>{
      '../escape.json': 'x',
    });

    expect(result.files, <String>['.._escape.json']);
    expect(
      await File('${folder().path}${Platform.pathSeparator}.._escape.json')
          .exists(),
      isTrue,
    );
    // 上一级目录里不该多出文件
    expect(
      await File('${temp.path}${Platform.pathSeparator}escape.json').exists(),
      isFalse,
    );
  });

  test('空列表直接拒绝，不创建空的朝暮Todo 目录', () async {
    await expectLater(
      exporter().save(<String, String>{}),
      throwsA(isA<PublicExportException>()),
    );
    expect(await folder().exists(), isFalse);
  });

  test('能读回自己写过的文件，不存在时返回 null', () async {
    final e = exporter();

    expect(await e.read(PublicBackupExporter.autoSaveFileName), isNull);

    await e.save(<String, String>{
      PublicBackupExporter.autoSaveFileName: '{"app":"朝暮Todo"}',
    });

    expect(
      await e.read(PublicBackupExporter.autoSaveFileName),
      '{"app":"朝暮Todo"}',
    );
    // 文件名不会越界到目录外
    expect(await e.read('../escape.json'), isNull);
  });
}
