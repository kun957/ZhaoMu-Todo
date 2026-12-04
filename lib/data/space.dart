import 'package:flutter/foundation.dart' show immutable;

/// 空间类型。
///
/// * [local]：不登录时用的「本机空间」。老版本只有一个库，升级后它就是本机空间；
/// * [account]：登录某个账号后切换过去的独立空间，一个账号一份。
enum SpaceKind { local, account }

/// 一个「空间」= 一份独立的本地数据库 + 一份独立的同步配置 + 一份独立的备份目录。
///
/// 为什么要有它：以前全机只有一个库，退出账号再登录另一个账号时，两边的数据
/// 会混在同一个库里，没推完的改动还会跟着新账号上传。拆成空间以后，换账号
/// 等于换了一份库，物理上就不可能串。
///
/// 三个位置都由它决定，改这里之前先看 [SpaceStore] 的说明：
/// * [dbName]：drift 的数据库文件名（`qingdan` / `qingdan_local` / `qingdan_s_xxx`）；
/// * [backupSubdir]：公共备份目录 `文档/朝暮Todo/` 下的子目录，空串表示根目录；
/// * [attachmentsSubdir]：应用私有图片目录下的子目录，空串表示老位置。
@immutable
class Space {
  const Space({
    required this.id,
    required this.label,
    required this.kind,
    this.accountName = '',
    required this.dbName,
    required this.backupSubdir,
    this.attachmentsSubdir = '',
  });

  /// 本机空间的固定 id。
  static const String localId = 'local';

  /// 默认的本机空间：测试、兜底和「从没登录过」的新用户都用它。
  ///
  /// `qingdan` 是老版本唯一的库名，保持它就能让老用户升级后打开即是原数据。
  static const Space local = Space(
    id: localId,
    label: '本机',
    kind: SpaceKind.local,
    dbName: 'qingdan',
    backupSubdir: '本机',
  );

  /// 空间 id：本机是 `local`，账号是 `acct-<8 位>`。
  ///
  /// 它只用于文件名和 SharedPreferences 的 key，必须稳定、不能含中文和空格；
  /// 给人看的名字是 [label]。
  final String id;

  /// 给人看的名字：「本机」或账号用户名。也是备份目录名，创建时已清洗过。
  final String label;

  final SpaceKind kind;

  /// 绑定到这个空间的账号名；本机空间为空串。
  final String accountName;

  /// drift 的库名（不带 `.sqlite`）。
  ///
  /// 本机空间默认 `qingdan` —— 那是老版本唯一的库，升级后原地继续用；
  /// 只有「老用户已经登录过账号」时，才把老库归给那个账号、本机另起 `qingdan_local`。
  final String dbName;

  /// `文档/朝暮Todo/` 下的子目录名；空串表示直接写在根目录。
  ///
  /// 老版本把备份写在根目录，所以从老版本迁移过来的那个空间仍然是空串，
  /// 保证升级后还能读到老备份；之后新建的空间一律用自己的文件夹。
  final String backupSubdir;

  /// 应用私有图片目录 `attachments/` 下的子目录；空串表示老位置。
  ///
  /// 本机空间沿用老位置（零迁移），账号空间放到 `attachments/spaces/<id>/`。
  final String attachmentsSubdir;

  bool get isLocal => kind == SpaceKind.local;

  /// 备份目录的描述，设置页直接显示。
  String get backupLocationLabel =>
      backupSubdir.isEmpty ? '文档/朝暮Todo' : '文档/朝暮Todo/$backupSubdir';

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'label': label,
        'kind': kind.name,
        'accountName': accountName,
        'dbName': dbName,
        'backupSubdir': backupSubdir,
        'attachmentsSubdir': attachmentsSubdir,
      };

  /// 从存储里读回来。字段缺失时按本机空间兜底，保证老记录也能读。
  factory Space.fromJson(Map<String, dynamic> map) {
    final kind = SpaceKind.values.firstWhere(
      (value) => value.name == '${map['kind']}',
      orElse: () => SpaceKind.local,
    );
    return Space(
      id: '${map['id'] ?? localId}',
      label: '${map['label'] ?? '本机'}',
      kind: kind,
      accountName: '${map['accountName'] ?? ''}',
      dbName: '${map['dbName'] ?? 'qingdan'}',
      backupSubdir: '${map['backupSubdir'] ?? ''}',
      attachmentsSubdir: '${map['attachmentsSubdir'] ?? ''}',
    );
  }

  /// 目录名清洗：去掉文件系统不认的字符，并避开会和备份结构撞名的名字。
  ///
  /// 账号名允许中文，所以这里不能直接拿它当数据库文件名（那是 [id] 的活），
  /// 只当同名文件夹用。
  static String sanitizeLabel(String raw) {
    var value = raw.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    if (value.isEmpty) value = '账号';
    // 备份目录里 `attachments` 是图片子目录、`本机` 是本机空间的默认名，
    // 账号叫这两个名字会互相踩，加个后缀避开。
    const reserved = <String>{'attachments', '本机', '朝暮Todo'};
    if (reserved.contains(value.toLowerCase()) ||
        reserved.contains(value)) {
      value = '${value}_账号';
    }
    if (value.length > 40) value = value.substring(0, 40);
    return value;
  }
}
