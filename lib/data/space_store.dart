import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'space.dart';

const Uuid _uuid = Uuid();

/// 空间的持久化：有哪几个空间、现在是哪个、每个账号对应哪个空间。
///
/// 只存元数据，不动数据库文件本身。库文件由 [Space.dbName] 交给 drift 创建，
/// 所以「老用户升级」这件事完全靠这里分配库名来完成，不需要移动任何文件：
/// * 从没登录过：老库 `qingdan` 继续当本机空间；
/// * 已经登录过账号 A：老库 `qingdan` 归给 A 的空间，本机另起 `qingdan_local`。
///
/// 后者的判断依据是老版本的 `sync_token` —— 有 token 就说明这台设备的库
/// 已经在和某个账号同步，把它留给那个账号才符合用户的预期。
class SpaceStore {
  SpaceStore(this._prefs);

  final SharedPreferences _prefs;

  static const String _indexKey = 'spaces_index';
  static const String _activeKey = 'space_active_id';

  /// 老版本（单库时代）里同步配置用的 key 后缀。
  ///
  /// 升级时要把它们整体搬到「原来那个账号」的空间下，否则用户升级后会
  /// 突然变成未登录。`last_rev` 不在列表里：HLC 的版本戳必须全局单调，
  /// 留在全局 key 上，不跟着空间走。
  static const List<String> _legacySyncSuffixes = <String>[
    'base_url',
    'token',
    'device_id',
    'device_name',
    'account_name',
    'last_seq',
    'last_synced_at',
    'subscription_state',
    'subscription_expires_at',
  ];

  /// 本机空间的兜底定义（索引还没建出来时用）。
  static Space defaultLocal() => Space.local;

  /// 读所有空间；存储损坏时返回空表，由 [bootstrap] 重建。
  List<Space> loadAll() {
    final raw = _prefs.getStringList(_indexKey);
    if (raw == null || raw.isEmpty) return <Space>[];
    final out = <Space>[];
    for (final item in raw) {
      try {
        final decoded = jsonDecode(item);
        if (decoded is Map<String, dynamic>) {
          out.add(Space.fromJson(decoded));
        }
      } catch (_) {
        // 单条坏掉不该让整个列表消失，跳过继续读。
      }
    }
    return out;
  }

  /// 当前空间；active 指向一个不存在的 id 时退回本机空间。
  Space loadActive() {
    final id = _prefs.getString(_activeKey);
    final all = loadAll();
    for (final space in all) {
      if (space.id == id) return space;
    }
    for (final space in all) {
      if (space.isLocal) return space;
    }
    return all.isEmpty ? defaultLocal() : all.first;
  }

  Future<void> saveActive(Space space) =>
      _prefs.setString(_activeKey, space.id);

  /// 确保存储里至少有一个本机空间，并把老版本的同步配置归位。
  ///
  /// 必须在**任何数据库被打开之前**调用（main 里 runApp 之前），这样分配
  /// 库名和搬 key 都不会和正在跑的读写打架。
  Future<void> bootstrap() async {
    final existing = loadAll();
    if (existing.isNotEmpty) {
      // 已有索引：只保证 active 指向存在的空间。
      await saveActive(loadActive());
      return;
    }

    final legacyToken = _prefs.getString('sync_token')?.trim() ?? '';
    final legacyAccount = _prefs.getString('sync_account_name')?.trim() ?? '';

    final spaces = <Space>[];
    final Space active;

    if (legacyToken.isNotEmpty && legacyAccount.isNotEmpty) {
      // 老用户已经登录过账号：把老库和老的登录状态一起归给那个账号。
      final id = _newAccountId(spaces);
      final label = _uniqueLabel(Space.sanitizeLabel(legacyAccount), spaces);
      final account = Space(
        id: id,
        label: label,
        kind: SpaceKind.account,
        accountName: legacyAccount,
        // 老库原地给账号用，一个字节都不用搬。
        dbName: 'qingdan',
        // 老备份都在根目录，账号空间继续读写根目录。
        backupSubdir: '',
        attachmentsSubdir: 'spaces/$id',
      );
      spaces.add(account);
      spaces.add(
        Space(
          id: Space.localId,
          label: '本机',
          kind: SpaceKind.local,
          // 本机另起一个空库；老数据已经归上面那个账号了。
          dbName: 'qingdan_local',
          backupSubdir: '本机',
        ),
      );
      for (final suffix in _legacySyncSuffixes) {
        await _move('sync_$suffix', 'sync_${id}_$suffix');
      }
      active = account;
    } else {
      // 从没登录过：老库就是本机空间。
      final local = defaultLocal();
      spaces.add(local);
      active = local;
    }

    await _writeIndex(spaces);
    await saveActive(active);
  }

  /// 找某个账号已经建好的空间；没登录过返回 null。
  ///
  /// 登录时用它判断「这是不是第一次在这台设备上登录这个账号」——
  /// 第一次才需要问「本机数据要不要带进来」，老账号不该反复被打扰。
  Space? findAccount(String username) {
    final lower = username.trim().toLowerCase();
    if (lower.isEmpty) return null;
    for (final space in loadAll()) {
      if (!space.isLocal && space.accountName.toLowerCase() == lower) {
        return space;
      }
    }
    return null;
  }

  /// 取某个账号的空间；没有就按账号名新建一个。
  ///
  /// 同一个账号在第二次登录时拿到的是同一个空间 —— 靠 `accountName` 匹配，
  /// 所以退出再登录不会多出一份空库。
  Future<Space> ensureAccount(String username) async {
    final name = username.trim();
    final lower = name.toLowerCase();
    final all = loadAll();
    for (final space in all) {
      if (!space.isLocal && space.accountName.toLowerCase() == lower) {
        return space;
      }
    }

    final id = _newAccountId(all);
    final label = _uniqueLabel(Space.sanitizeLabel(name), all);
    final space = Space(
      id: id,
      label: label,
      kind: SpaceKind.account,
      accountName: name,
      dbName: 'qingdan_s_${id.substring('acct-'.length)}',
      backupSubdir: label,
      attachmentsSubdir: 'spaces/$id',
    );
    all.add(space);
    await _writeIndex(all);
    return space;
  }

  /// 把「本机空间」原地升级成账号空间（老版本的「绑定账号」用）。
  ///
  /// 同步码时代的数据就在本机库里，绑定账号不应该换库，只是把它登记成
  /// 「某个账号的空间」：库名、备份目录、图片目录全部沿用，一个字节不搬。
  Future<Space> promoteLocalToAccount(String username) async {
    final name = username.trim();
    final all = loadAll();
    final local = all.firstWhere(
      (space) => space.isLocal,
      orElse: defaultLocal,
    );
    final account = Space(
      id: _newAccountId(all),
      label: _uniqueLabel(Space.sanitizeLabel(name), all),
      kind: SpaceKind.account,
      accountName: name,
      dbName: local.dbName,
      backupSubdir: local.backupSubdir,
      attachmentsSubdir: local.attachmentsSubdir,
    );
    final next = <Space>[
      for (final space in all)
        if (space.id != local.id) space,
      account,
    ];
    await _writeIndex(next);
    return account;
  }

  Future<void> _writeIndex(List<Space> spaces) async {
    final items = <String>[
      for (final space in spaces) jsonEncode(space.toJson()),
    ];
    await _prefs.setStringList(_indexKey, items);
  }

  /// 生成本机之外的空间 id。前 8 位足够，且会现有 id 查重。
  String _newAccountId(List<Space> spaces) {
    final used = <String>{for (final space in spaces) space.id};
    while (true) {
      final id = 'acct-${_uuid.v4().replaceAll('-', '').substring(0, 8)}';
      if (!used.contains(id)) return id;
    }
  }

  /// 备份目录名唯一化：两个账号叫同一个名字时加序号，避免备份互相覆盖。
  String _uniqueLabel(String base, List<Space> spaces) {
    final used = <String>{
      for (final space in spaces) space.backupSubdir.toLowerCase(),
    };
    if (base.isEmpty || !used.contains(base.toLowerCase())) return base;
    var index = 2;
    while (used.contains('${base}_$index'.toLowerCase())) {
      index++;
    }
    return '${base}_$index';
  }

  /// 把老 key 的值搬到新 key 上，并删掉老 key。
  Future<void> _move(String from, String to) async {
    final value = _prefs.get(from);
    if (value == null) return;
    if (value is String) {
      await _prefs.setString(to, value);
    } else if (value is int) {
      await _prefs.setInt(to, value);
    } else if (value is bool) {
      await _prefs.setBool(to, value);
    } else if (value is double) {
      await _prefs.setDouble(to, value);
    } else if (value is List<String>) {
      await _prefs.setStringList(to, value);
    } else {
      return;
    }
    await _prefs.remove(from);
  }
}
