import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'sync_exception.dart';

/// 云同步的客户端加密。
///
/// 方案见 `docs/e2ee-design.md`。一句话：**口令永远不出设备**，服务端只存
/// 「登录用的验证子」和「被口令包裹的数据密钥（DEK）」，内容全部 AES-256-GCM
/// 加密后才上行。服务端照旧做不透明中转，拿到的都是密文。
///
/// 密钥结构：
/// ```
/// 口令 ──PBKDF2(salt, iters)──→ verifier ──上送──→ 服务端比对登录
///      └──PBKDF2(kdfSalt, kdfIters)──→ KEK ──包裹──→ wrappedDEK ──上送──→ 服务端存
///
/// 随机 DEK ──AES-GCM──→ 每行 payload / 每张附件
/// ```
///
/// 两个 PBKDF2 用**不同的盐**做域分离：拿到 verifier（服务端有的那个值）
/// 推不出 KEK。老账号零迁移 —— 服务端存的 `password_hash` 本来就是
/// `base64(PBKDF2(password, salt, iters))`，和 [verifier] 逐字节一致。
class SyncCrypto {
  SyncCrypto(this.dek);

  /// 从 base64 恢复（存在 SharedPreferences 里的形态）。
  factory SyncCrypto.fromBase64(String encoded) =>
      SyncCrypto(base64Decode(encoded));

  /// 数据密钥。32 字节，随机生成，只在设备上和服务端那两份「包裹」里。
  final Uint8List dek;

  /// 默认 PBKDF2 迭代次数，和 Worker 的 `PASSWORD_ITERATIONS` 默认值一致。
  static const int defaultIterations = 100000;

  /// 服务端接受的迭代次数范围。太低等于没迭代，太高会把登录拖成分钟级。
  static const int minIterations = 50000;
  static const int maxIterations = 1000000;

  /// DEK 长度。
  static const int dekLength = 32;

  /// payload 封套的版本号。`{"v":2,"d":"..."}`，没有 v 字段的就是老明文行。
  static const int envelopeVersion = 2;

  /// 附件密文的魔数：前 4 字节。没有它的一律当老明文图片（迁移期兼容）。
  static const String _attachmentMagic = 'ZMA1';

  /// 包裹 DEK 的文本前缀。
  static const String _wrapPrefix = 'v1';

  static final AesGcm _aes = AesGcm.with256bits();
  static final Hmac _hmac = Hmac.sha256();
  static final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  static final Random _random = Random.secure();

  static Uint8List randomBytes(int length) {
    final bytes = Uint8List(length);
    for (var i = 0; i < length; i++) {
      bytes[i] = _random.nextInt(256);
    }
    return bytes;
  }

  /// 新账号 / 开启加密时生成一把 DEK。
  static Uint8List generateDek() => randomBytes(dekLength);

  /// 16 字节随机盐，base64 存储（和服务端的 `randomSalt` 同格式）。
  static String randomSalt() => base64Encode(randomBytes(16));

  // ------------------------------------------------------------ 口令 → 密钥

  /// 登录验证子。
  ///
  /// 和服务端 `derivePassword` 的输出**逐字节一致**（PBKDF2-SHA256、
  /// 32 字节、base64 编码），所以老账号不需要重置密码就能直接用它登录。
  ///
  /// 迭代次数**必须原样使用服务端给的值**：老账号是按当时的
  /// `PASSWORD_ITERATIONS` 算出来的，这里擅自四舍五入到 50000 会让它们
  /// 全部登录失败。KEK 那边才是我们自己的参数、可以设下限。
  static Future<String> verifier({
    required String password,
    required String salt,
    required int iterations,
  }) async {
    final rounds = iterations < 1 ? 1 : iterations;
    final key = await Pbkdf2(
      macAlgorithm: _hmac,
      iterations: rounds,
      bits: 256,
    ).deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: base64Decode(salt),
    );
    return base64Encode(await key.extractBytes());
  }

  /// KEK：包裹 DEK 的口令密钥。和 verifier 用不同的盐，域分离。
  static Future<SecretKey> _deriveKek({
    required String password,
    required String kdfSalt,
    required int kdfIterations,
  }) {
    return Pbkdf2(
      macAlgorithm: _hmac,
      iterations: _clampIterations(kdfIterations),
      bits: 256,
    ).deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: base64Decode(kdfSalt),
    );
  }

  static int _clampIterations(int value) {
    if (value < minIterations) return minIterations;
    if (value > maxIterations) return maxIterations;
    return value;
  }

  /// 用口令把 DEK 包起来，结果上送服务端持久化。
  ///
  /// 输出 `v1.<nonce>.<mac+ciphertext>`，base64 各段。
  static Future<String> wrapDek({
    required Uint8List dek,
    required String password,
    required String kdfSalt,
    required int kdfIterations,
  }) async {
    final kek = await _deriveKek(
      password: password,
      kdfSalt: kdfSalt,
      kdfIterations: kdfIterations,
    );
    final box = await _aes.encrypt(dek, secretKey: kek);
    return <String>[
      _wrapPrefix,
      base64Encode(box.nonce),
      base64Encode(<int>[...box.mac.bytes, ...box.cipherText]),
    ].join('.');
  }

  /// 解包 DEK。口令不对（或数据被改过）返回 null，由调用方报「密码不对」。
  static Future<Uint8List?> unwrapDek({
    required String wrapped,
    required String password,
    required String kdfSalt,
    required int kdfIterations,
  }) async {
    final parts = wrapped.split('.');
    if (parts.length != 3 || parts[0] != _wrapPrefix) return null;
    try {
      final nonce = base64Decode(parts[1]);
      final body = base64Decode(parts[2]);
      if (body.length < 16) return null;
      final mac = Mac(body.sublist(0, 16));
      final cipherText = body.sublist(16);
      final kek = await _deriveKek(
        password: password,
        kdfSalt: kdfSalt,
        kdfIterations: kdfIterations,
      );
      final clear = await _aes.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: mac),
        secretKey: kek,
      );
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      return null;
    } on FormatException {
      return null;
    }
  }

  // ------------------------------------------------------------ payload 封套

  /// 这一行的载荷是不是加密封套。
  static bool isSealedPayload(Object? payload) =>
      payload is Map &&
      payload['v'] == envelopeVersion &&
      payload['d'] is String &&
      (payload['d'] as String).isNotEmpty;

  /// 明文载荷 → 封套。服务端不知道里面是什么。
  Future<Map<String, dynamic>> sealPayload(Map<String, dynamic> payload) async {
    final box = await _aes.encrypt(
      utf8.encode(jsonEncode(payload)),
      secretKey: SecretKey(dek),
    );
    return <String, dynamic>{
      'v': envelopeVersion,
      'd': base64Encode(<int>[
        ...box.nonce,
        ...box.mac.bytes,
        ...box.cipherText,
      ]),
    };
  }

  /// 封套 → 明文载荷。解不开抛 [SyncDecryptException]（密钥不对或数据损坏）。
  Future<Map<String, dynamic>> openPayload(
    Map<String, dynamic> envelope,
  ) async {
    try {
      final body = base64Decode(envelope['d'] as String);
      if (body.length < 12 + 16) {
        throw const SyncDecryptException('加密数据不完整');
      }
      final nonce = body.sublist(0, 12);
      final mac = Mac(body.sublist(12, 28));
      final cipherText = body.sublist(28);
      final clear = await _aes.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: mac),
        secretKey: SecretKey(dek),
      );
      final decoded = jsonDecode(utf8.decode(clear));
      if (decoded is! Map) {
        throw const SyncDecryptException('加密数据的格式不对');
      }
      return Map<String, dynamic>.from(decoded);
    } on SecretBoxAuthenticationError {
      throw const SyncDecryptException('解不开这份加密数据（密钥不匹配或数据损坏）');
    } on FormatException {
      throw const SyncDecryptException('加密数据的格式不对');
    }
  }

  // ------------------------------------------------------------ 附件

  /// 每张图一个子密钥：`HKDF(DEK, info="zhaomu/att/v1/<id>")`。
  /// 单张密钥泄漏不波及别的图；服务端看不到 id 之外的信息。
  Future<SecretKey> _attachmentKey(String id) => _hkdf.deriveKey(
        secretKey: SecretKey(dek),
        info: utf8.encode('zhaomu/att/v1/$id'),
        nonce: const <int>[],
      );

  /// 图片字节 → 密文（魔数 + nonce + mac + 密文）。
  Future<Uint8List> sealAttachment(String id, Uint8List bytes) async {
    final key = await _attachmentKey(id);
    final box = await _aes.encrypt(bytes, secretKey: key);
    return Uint8List.fromList(<int>[
      ...utf8.encode(_attachmentMagic),
      ...box.nonce,
      ...box.mac.bytes,
      ...box.cipherText,
    ]);
  }

  /// 密文 → 图片字节。
  ///
  /// 不带魔数的返回 **null**：那是加密开启之前上传的老明文图片。迁移期
  /// 必须容忍 —— 否则用户升级后打开旧笔记，满屏「图片缺失」。
  Future<Uint8List?> openAttachment(String id, Uint8List bytes) async {
    final magic = utf8.encode(_attachmentMagic);
    if (bytes.length < magic.length + 12 + 16) return null;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) return null;
    }
    try {
      final body = bytes.sublist(magic.length);
      final nonce = body.sublist(0, 12);
      final mac = Mac(body.sublist(12, 28));
      final cipherText = body.sublist(28);
      final key = await _attachmentKey(id);
      final clear = await _aes.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: mac),
        secretKey: key,
      );
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      throw const SyncDecryptException('解不开这张加密图片（密钥不匹配或数据损坏）');
    }
  }

  /// 存进 SharedPreferences 的形态。
  String toBase64() => base64Encode(dek);
}
