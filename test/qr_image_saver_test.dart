// 收款码存图的回归测试。
//
// 用户那边的抱怨是「凭什么要我先截图，再自己打开微信从相册里翻」。
// 这条链路的重点是：长按之后（1）图确实落到了用户能找到的地方，
// （2）文件名在相册里一眼能认出是哪张。所以这里钉住落盘和命名，
// 真机上「微信扫一扫 → 相册」能不能选到，靠的是同一份文件。

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/qr_image_saver.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final pngBytes = Uint8List.fromList(<int>[
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG 文件头
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  ]);

  final jpegBytes = Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]);

  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('qr_saver_test');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  QrImageSaver saver() => QrImageSaver(saveDirectory: () async => tmp);

  test('桌面上存图：落盘、保留 PNG 扩展名、内容一个字节不差', () async {
    final result = await saver().save(pngBytes, baseName: '朝暮Todo收款码');

    expect(result.fileName, '朝暮Todo收款码.png');
    final file = File('${tmp.path}${Platform.pathSeparator}${result.fileName}');
    expect(await file.exists(), isTrue);
    expect(await file.readAsBytes(), pngBytes);
    // 位置描述要能让用户自己找过去，不能是空串。
    expect(result.location, contains(result.fileName));
  });

  test('JPEG 字节按 .jpg 存：扩展名和真实格式对不上，微信相册可能认不出', () async {
    final result = await saver().save(jpegBytes, baseName: '朝暮Todo收款码');

    expect(result.fileName, '朝暮Todo收款码.jpg');
  });

  test('重复保存覆盖同一张，不在相册里堆出「(1)」「(2)」', () async {
    await saver().save(pngBytes, baseName: '朝暮Todo收款码');
    await saver().save(jpegBytes, baseName: '朝暮Todo收款码');

    // 写入的名字不同扩展名会多一个文件，但同名同格式必须是覆盖。
    await saver().save(pngBytes, baseName: '朝暮Todo收款码');
    final files = tmp
        .listSync()
        .whereType<File>()
        .map((file) => file.uri.pathSegments.last)
        .toList()
      ..sort();
    expect(files, <String>['朝暮Todo收款码.jpg', '朝暮Todo收款码.png']);
  });

  test('远程收款码拿不到时退回打进包里的那张', () async {
    // 不传 url：直接读 assets/pay/qr.png，报错也不能是「取不到图」。
    final bytes = await saver().loadBytes(assetPath: 'assets/pay/qr.png');

    expect(bytes, isNotNull);
    expect(bytes!.length, greaterThan(0));
    // 内置那张是 PNG。
    expect(bytes[0], 0x89);
  });
}
