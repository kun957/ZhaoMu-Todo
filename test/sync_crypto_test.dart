import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/sync_crypto.dart';
import 'package:todo/data/sync_exception.dart';

void main() {
  group('verifier', () {
    test('SHA-256 标准向量（1 次迭代）', () async {
      // PBKDF2-HMAC-SHA256("password", "salt", 1, 32) 的标准结果。
      // 逐字节对上的意义：和服务端 WebCrypto 的输出格式一致 —— salt 是
      // 原始字节、结果 base64 编码，老账号不用改密码就能登录。
      final value = await SyncCrypto.verifier(
        password: 'password',
        salt: base64Encode(utf8.encode('salt')),
        iterations: 1,
      );
      expect(value, 'Eg+2z/z4syxD5yJSVsT4N6hlSMkszDVICAWYfLcL4Xs=');
    });

    test('同一个盐和密码稳定，不同盐不同结果', () async {
      final salt = SyncCrypto.randomSalt();
      final a = await SyncCrypto.verifier(
        password: 'correct horse',
        salt: salt,
        iterations: 1,
      );
      final b = await SyncCrypto.verifier(
        password: 'correct horse',
        salt: salt,
        iterations: 1,
      );
      final c = await SyncCrypto.verifier(
        password: 'correct horse',
        salt: SyncCrypto.randomSalt(),
        iterations: 1,
      );
      expect(a, b);
      expect(a, isNot(c));
      expect(base64Decode(a).length, 32);
    });
  });

  group('DEK 包裹', () {
    test('口令包起来，再用同一口令解开', () async {
      final dek = SyncCrypto.generateDek();
      const password = 'a-strong-password';
      final kdfSalt = SyncCrypto.randomSalt();
      final wrapped = await SyncCrypto.wrapDek(
        dek: dek,
        password: password,
        kdfSalt: kdfSalt,
        kdfIterations: SyncCrypto.minIterations,
      );
      expect(wrapped.startsWith('v1.'), isTrue);

      final opened = await SyncCrypto.unwrapDek(
        wrapped: wrapped,
        password: password,
        kdfSalt: kdfSalt,
        kdfIterations: SyncCrypto.minIterations,
      );
      expect(opened, isNotNull);
      expect(opened, dek);
    });

    test('口令不对解不开，且不抛异常（交给界面提示）', () async {
      final dek = SyncCrypto.generateDek();
      final kdfSalt = SyncCrypto.randomSalt();
      final wrapped = await SyncCrypto.wrapDek(
        dek: dek,
        password: 'right-password',
        kdfSalt: kdfSalt,
        kdfIterations: SyncCrypto.minIterations,
      );
      final opened = await SyncCrypto.unwrapDek(
        wrapped: wrapped,
        password: 'wrong-password',
        kdfSalt: kdfSalt,
        kdfIterations: SyncCrypto.minIterations,
      );
      expect(opened, isNull);
    });

    test('脏数据返回 null，不崩', () async {
      final opened = await SyncCrypto.unwrapDek(
        wrapped: 'not-a-wrapped-key',
        password: 'x',
        kdfSalt: SyncCrypto.randomSalt(),
        kdfIterations: SyncCrypto.minIterations,
      );
      expect(opened, isNull);
    });
  });

  group('payload 封套', () {
    final crypto = SyncCrypto(SyncCrypto.generateDek());

    test('加密 → 封套 → 解密，内容一致', () async {
      final payload = <String, dynamic>{
        'id': 'task-1',
        'title': '明天交报告',
        'notes': '包含一些私密内容',
        'dueAt': '2026-12-07T09:00:00.000',
      };
      final sealed = await crypto.sealPayload(payload);

      // 服务端能看到的只有版本号和密文，没有任何原文。
      expect(SyncCrypto.isSealedPayload(sealed), isTrue);
      expect(sealed['v'], SyncCrypto.envelopeVersion);
      expect(jsonEncode(sealed), isNot(contains('报告')));

      final opened = await crypto.openPayload(sealed);
      expect(opened, payload);
    });

    test('同一份内容每次加密结果不同（随机 nonce）', () async {
      final payload = <String, dynamic>{'id': 'task-1', 'title': '重复内容'};
      final a = await crypto.sealPayload(payload);
      final b = await crypto.sealPayload(payload);
      expect(a['d'], isNot(b['d']));
    });

    test('换一把 DEK 解不开，抛 SyncDecryptException', () async {
      final sealed = await crypto.sealPayload(<String, dynamic>{'x': 1});
      final other = SyncCrypto(SyncCrypto.generateDek());
      expect(
        () => other.openPayload(sealed),
        throwsA(isA<SyncDecryptException>()),
      );
    });

    test('明文载荷不会被当成封套', () {
      expect(SyncCrypto.isSealedPayload(<String, dynamic>{'id': 'x'}), isFalse);
      expect(SyncCrypto.isSealedPayload(<String, dynamic>{'v': 1}), isFalse);
      expect(
        SyncCrypto.isSealedPayload(<String, dynamic>{'v': 2, 'd': 'abc'}),
        isTrue,
      );
    });
  });

  group('附件', () {
    final crypto = SyncCrypto(SyncCrypto.generateDek());

    test('加密 → 解密，字节一致，且密文里没有明文痕迹', () async {
      final bytes = Uint8List.fromList(utf8.encode('这是一张 JPEG 的正文'));
      final sealed = await crypto.sealAttachment('att-1', bytes);
      expect(sealed.length, greaterThan(bytes.length));
      expect(utf8.decode(sealed.sublist(0, 4)), 'ZMA1');

      final opened = await crypto.openAttachment('att-1', sealed);
      expect(opened, bytes);
    });

    test('换一张图（id 不同）的子密钥解不开', () async {
      final bytes = Uint8List.fromList(<int>[1, 2, 3, 4, 5]);
      final sealed = await crypto.sealAttachment('att-1', bytes);
      expect(
        () => crypto.openAttachment('att-2', sealed),
        throwsA(isA<SyncDecryptException>()),
      );
    });

    test('没有魔数的老明文图返回 null（迁移期兼容）', () async {
      final legacy = Uint8List.fromList(<int>[0xff, 0xd8, 0xff, 0xe0, 1, 2, 3]);
      final opened = await crypto.openAttachment('att-1', legacy);
      expect(opened, isNull);
    });
  });
}
