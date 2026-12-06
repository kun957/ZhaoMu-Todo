import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'changelog.dart';
import 'official_server.dart';
import 'theme_controller.dart';

/// 更新说明里的一段。
///
/// 服务端把 Release 正文切成这几类，App 按顺序往下画，用户往下滑就能读完
/// 整篇说明 —— 不必再点链接去浏览器，那个链接在手机上还要重新登录、重新
/// 找位置，多数人根本不会点。
enum UpdateNoteKind {
  /// `## 新功能` 这种分组标题。
  section,

  /// 分组里的小标题（Release 正文里整行加粗的那种）。
  heading,

  /// 一条具体改动。
  item,

  /// 普通段落。
  text,
}

/// 说明里的一段：类型 + 文字。
class UpdateNoteBlock {
  const UpdateNoteBlock(this.kind, this.text);

  final UpdateNoteKind kind;
  final String text;

  /// 宽容读法：认不出类型就当普通段落，别因为服务端多一种类型就整段丢掉。
  static UpdateNoteBlock? tryParse(Object? json) {
    if (json is! Map) return null;
    final text = (json['text'] as String?)?.trim() ?? '';
    if (text.isEmpty) return null;
    return UpdateNoteBlock(_kindOf(json['kind']), text);
  }

  static UpdateNoteKind _kindOf(Object? raw) {
    final value = raw?.toString().trim() ?? '';
    if (value == 'section') return UpdateNoteKind.section;
    if (value == 'heading') return UpdateNoteKind.heading;
    if (value == 'item') return UpdateNoteKind.item;
    return UpdateNoteKind.text;
  }

  Map<String, dynamic> toJson() => {'kind': kind.name, 'text': text};
}

/// 服务端告诉我们的「当前最新版本」。
///
/// 只保留客户端真正会用的字段：版本号、装哪个文件、多大、几条说明。
/// 解析失败一律返回 null —— 宁可这次不提示，也不能把半截数据当新版本推给用户。
class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.url,
    this.size,
    this.notes = const [],
    this.detail = const [],
    this.page = '',
    this.force = false,
    this.publishedAt,
  });

  /// 最新版本号，形如 `0.19.9`（服务端已去掉 tag 的 `v` 前缀）。
  final String version;

  /// 安装包直链。Android 是 .apk，Windows 是 -setup.exe。
  final String url;

  /// 安装包字节数；服务端没给就是 null。
  final int? size;

  /// 这一版的几行说明，用于横幅和设置页副标题。
  final List<String> notes;

  /// 这一版的完整说明，按段落切好，供更新橱窗滚动展示。
  ///
  /// 空列表表示服务端只给了 [notes]（或什么都没给），此时橱窗回退成
  /// 几条摘要 + 「在浏览器里看完整说明」。
  final List<UpdateNoteBlock> detail;

  /// 完整说明里一共有多少条具体改动（不含分组标题）。
  int get detailItemCount =>
      detail.where((block) => block.kind == UpdateNoteKind.item).length;

  /// Release 页面地址，用户想看完整说明时打开它。
  final String page;

  /// 是否强制更新。只有 Release 正文写了 `[force]` 才为 true。
  final bool force;

  final DateTime? publishedAt;

  /// 从服务端 JSON 读一份；关键字段缺失就返回 null。
  static UpdateInfo? tryParse(Map<String, dynamic> json) {
    final version = (json['version'] as String?)?.trim() ?? '';
    final url = (json['url'] as String?)?.trim() ?? '';
    if (version.isEmpty || url.isEmpty) return null;

    final notes = <String>[];
    final rawNotes = json['notes'];
    if (rawNotes is List) {
      for (final item in rawNotes) {
        final text = item?.toString().trim() ?? '';
        if (text.isNotEmpty) notes.add(text);
      }
    }

    final detail = <UpdateNoteBlock>[];
    final rawDetail = json['detail'];
    if (rawDetail is List) {
      for (final item in rawDetail) {
        final block = UpdateNoteBlock.tryParse(item);
        if (block != null) detail.add(block);
      }
    }

    final rawSize = json['size'];
    return UpdateInfo(
      version: version,
      url: url,
      size: rawSize is int && rawSize > 0 ? rawSize : null,
      notes: notes,
      detail: detail,
      page: (json['page'] as String?)?.trim() ?? '',
      force: json['force'] == true,
      publishedAt: DateTime.tryParse((json['publishedAt'] as String?) ?? ''),
    );
  }

  /// 存进本地缓存用；字段与 [tryParse] 对称。
  Map<String, dynamic> toJson() => {
        'version': version,
        'url': url,
        if (size != null) 'size': size,
        if (notes.isNotEmpty) 'notes': notes,
        if (detail.isNotEmpty)
          'detail': [for (final block in detail) block.toJson()],
        if (page.isNotEmpty) 'page': page,
        'force': force,
        if (publishedAt != null) 'publishedAt': publishedAt!.toIso8601String(),
      };
}

/// 比较两个「点分数字」版本号：a 比 b 新返回正数，相同返回 0，更旧返回负数。
///
/// 必须按数字比而不是按字符串比：`0.19.10` 字符串上小于 `0.19.9`，
/// 数字上才是新版本。缺的段按 0 补（`0.19` == `0.19.0`），
/// 带后缀的段只取开头数字（`8-beta` 当 8）。
int compareVersions(String a, String b) {
  final left = _versionSegments(a);
  final right = _versionSegments(b);
  final length = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    final l = i < left.length ? left[i] : 0;
    final r = i < right.length ? right[i] : 0;
    if (l != r) return l > r ? 1 : -1;
  }
  return 0;
}

List<int> _versionSegments(String raw) {
  var value = raw.trim().replaceFirst(RegExp(r'^[vV]'), '');
  // `1.2.3+build.4` 的 build 号不参与比较：语义化版本规定它只是元数据，
  // 不影响先后。不先切掉的话它会被当成第 4 段，凭空比出「更新」。
  final plus = value.indexOf('+');
  if (plus >= 0) value = value.substring(0, plus);
  return value.split('.').map((part) {
    final digits = RegExp(r'^\d+').firstMatch(part)?.group(0);
    return digits == null ? 0 : (int.tryParse(digits) ?? 0);
  }).toList();
}

/// 安装包大小，给设置页副标题用。拿不到就返回空串，不显示「0 MB」。
String formatUpdateSize(int? bytes) {
  if (bytes == null || bytes <= 0) return '';
  final mb = bytes / (1024 * 1024);
  if (mb >= 1) return '${mb.toStringAsFixed(mb >= 10 ? 0 : 1)} MB';
  return '${(bytes / 1024).toStringAsFixed(0)} KB';
}

/// 上次检查为什么没查成。
///
/// 分开说不是为了好看：用户手动点「检查更新」后必须知道下一步该做什么 ——
/// 是去连网，还是等一会儿再试，还是干脆这个平台不支持应用内更新。
/// 一律回一句「查不到」等于让用户自己猜。
enum UpdateCheckError {
  /// 没网、DNS 解析不了、请求超时。
  network,

  /// 网络是通的，但服务器给了非 200，或返回的内容读不懂。
  server,

  /// 这个平台不走应用内更新（Web、Linux 等），应该去商店或包管理器。
  unsupported,
}

/// 把异常归到 [UpdateCheckError] 上。
///
/// `http` 包里连接层面的错误统一包成 `ClientException`，底层原因（含
/// `SocketException`）只留在 message 里，所以类型判断不能只认 `SocketException`。
UpdateCheckError classifyCheckFailure(Object error) {
  if (error is TimeoutException) return UpdateCheckError.network;
  if (error is SocketException) return UpdateCheckError.network;
  if (error is http.ClientException) return UpdateCheckError.network;
  return UpdateCheckError.server;
}

/// 本地日期键，形如 `2026-12-06`。
///
/// 只用于「今天不再提醒」这种按天判定的开关。用自然日而不是 24 小时窗口：
/// 用户点「今天不再提醒」时期望的是到第二天零点就恢复，而不是「从此刻起
/// 二十四小时」—— 早上点掉的提示，第二天早上打开还压着，会被当成坏了。
String dayKey(DateTime at) => '${at.year}-${at.month.toString().padLeft(2, '0')}'
    '-${at.day.toString().padLeft(2, '0')}';

/// 「刚刚 / 3 分钟前 / 昨天」这种给人看的时间。
///
/// 设置页那一行要回答的是「自动检查到底还在不在跑」，所以越近越要说得具体，
/// 越远越可以糊一点。传入 [now] 只是为了测试，正常用当前时间。
String formatCheckedAgo(DateTime? at, {DateTime? now}) {
  if (at == null) return '';
  final current = now ?? DateTime.now();
  final diff = current.difference(at);
  // 手机时钟往回跳过：不显示「-3 分钟前」这种怪话
  if (diff.isNegative || diff.inMinutes < 1) return '刚刚';
  if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
  if (diff.inHours < 24) return '${diff.inHours} 小时前';
  if (diff.inDays == 1) return '昨天';
  if (diff.inDays < 30) return '${diff.inDays} 天前';
  return '${at.year}-${at.month.toString().padLeft(2, '0')}'
      '-${at.day.toString().padLeft(2, '0')}';
}

/// 版本检查的状态。
///
/// [latest] 是「服务端说的最新版」，未必比当前版本新（用户可能已经在用
/// 预览版），是否要提示一律走 [hasUpdate]。
class UpdateCheckState {
  const UpdateCheckState({
    this.latest,
    this.checking = false,
    this.checkedAt,
    this.error,
    this.dismissed = false,
    this.mutedOn,
    this.snoozed = false,
    this.skippedVersion,
  });

  final UpdateInfo? latest;
  final bool checking;
  final DateTime? checkedAt;

  /// 上次检查的失败原因；null 表示上次是成功的（或还没查过）。
  final UpdateCheckError? error;

  /// 最近一次检查失败了（没网、接口 503、平台不支持都算）。
  bool get failed => error != null;

  /// 用户把首页横幅关掉了。只影响横幅，设置页里仍然看得到新版本。
  final bool dismissed;

  /// 用户点过「今天不再提醒」的那一天，[dayKey] 格式；null 表示没点过。
  final String? mutedOn;

  /// 用户点了「稍后更新」。只活在这一个进程里 —— 重启 App 该再提醒一次，
  /// 否则「稍后」会变成「永远不再提」，用户就真的把更新忘了。
  final bool snoozed;

  /// 用户点过「忽略此版本」的那一个版本号；null 表示没点过。
  ///
  /// 只认「这一版」：服务端发了更新的版本（版本号对不上）就自动恢复提醒，
  /// 不会把「忽略」变成「以后都不更新」。
  final String? skippedVersion;

  /// 有比当前版本更新的版本。
  bool get hasUpdate =>
      latest != null && compareVersions(latest!.version, kAppVersion) > 0;

  /// 当前这版正好是用户说「忽略」的那一版。
  bool get skipped => latest != null && skippedVersion == latest!.version;

  /// 「有新版本」的主动提示（红点、绿字、「新」徽章）要不要显示。
  ///
  /// 和 [hasUpdate] 的区别：忽略只收掉催更新的展示，事实本身不否认 ——
  /// 手动「检查更新」仍然如实报告这一版，想装随时能装。
  bool get showUpdateHint => hasUpdate && !skipped;

  /// 今天已经被要求过「别再提醒」。
  bool get mutedToday {
    final key = mutedOn;
    if (key == null || key.isEmpty) return false;
    return key == dayKey(DateTime.now());
  }

  /// 首页顶部要不要挂横幅。
  ///
  /// 「今天不再提醒」会一起把横幅收起来：用户点那个按钮的意思是「今天别
  /// 主动提醒我」，横幅紧接着又挂在页顶上，等于没听他的。「忽略此版本」
  /// 同理且更进一步 —— 那一版的横幅直接不挂。
  bool get showBanner => hasUpdate && !dismissed && !mutedToday && !skipped;

  /// 该不该自动弹出更新橱窗。
  ///
  /// 只在「启动时自动查到」这条路上看这个；用户自己点「检查更新」时不看 ——
  /// 他刚要求看结果，没有再压着的道理。
  bool get shouldAutoPrompt =>
      hasUpdate && !mutedToday && !snoozed && !skipped;

  UpdateCheckState copyWith({
    UpdateInfo? latest,
    bool? checking,
    DateTime? checkedAt,
    bool? dismissed,
    String? mutedOn,
    bool? snoozed,
    String? skippedVersion,
    UpdateCheckError? error,
    bool clearError = false,
  }) {
    return UpdateCheckState(
      latest: latest ?? this.latest,
      checking: checking ?? this.checking,
      checkedAt: checkedAt ?? this.checkedAt,
      dismissed: dismissed ?? this.dismissed,
      mutedOn: mutedOn ?? this.mutedOn,
      snoozed: snoozed ?? this.snoozed,
      skippedVersion: skippedVersion ?? this.skippedVersion,
      // `error ?? this.error` 清不掉旧值，所以清空要单独说一声
      error: clearError ? null : (error ?? this.error),
    );
  }
}

final updateCheckProvider =
    StateNotifierProvider<UpdateCheckController, UpdateCheckState>((ref) {
  return UpdateCheckController(ref.watch(sharedPreferencesProvider));
});

/// 版本检查。
///
/// 设计上的三条硬约束：
///
/// 1. **自动检查最多 6 小时一次**。比一天一次短，是因为「发完版自己手机上
///    半天没动静」太容易被当成功能坏了；6 小时也远没到费电的程度（一个
///    1KB 的请求），接口那侧还有 10 分钟边缘缓存挡着。
/// 2. **失败绝不打扰**。没网、接口挂了、JSON 变了，一律静默忽略；只有用户
///    自己在设置页点「检查更新」时才把失败说出来。
/// 3. **结果要能离线显示**。上次查到的版本缓存在本地，用户第二天断网启动
///    也照样看到「有新版本」，不用等网络。
class UpdateCheckController extends StateNotifier<UpdateCheckState> {
  UpdateCheckController(this._prefs) : super(_restore(_prefs));

  final SharedPreferences _prefs;

  static const String _checkedAtKey = 'update_checked_at_ms';
  static const String _resultKey = 'update_latest_result';
  static const String _ignoredKey = 'update_ignored_version';
  static const String _mutedOnKey = 'update_muted_on';
  static const String _skippedKey = 'update_skipped_version';

  static const Duration _interval = Duration(hours: 6);
  static const Duration _timeout = Duration(seconds: 6);

  static UpdateCheckState _restore(SharedPreferences prefs) {
    final checkedMs = prefs.getInt(_checkedAtKey);
    final checkedAt = checkedMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(checkedMs);

    UpdateInfo? latest;
    final raw = prefs.getString(_resultKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          latest = UpdateInfo.tryParse(decoded);
        }
      } catch (_) {
        // 缓存坏了就当没查过：下次联网会覆盖掉它
      }
    }

    final ignored = prefs.getString(_ignoredKey);
    return UpdateCheckState(
      latest: latest,
      checkedAt: checkedAt,
      dismissed: latest != null && ignored == latest.version,
      mutedOn: prefs.getString(_mutedOnKey),
      skippedVersion: prefs.getString(_skippedKey),
    );
  }

  /// 启动时调用：距上次检查不到 [_interval] 就跳过。
  Future<void> checkIfDue() async {
    if (state.checking) return;
    final last = state.checkedAt;
    if (last != null && DateTime.now().difference(last) < _interval) return;
    await check();
  }

  /// 设置页手动点「检查更新」：不管节流，失败要给出反馈。
  Future<void> checkNow() => check(manual: true);

  Future<void> check({bool manual = false}) async {
    if (state.checking) return;

    final platform = _platformKey();
    if (platform == null) {
      // iOS / Web / Linux：更新走各自的商店或包管理器，这里不猜。
      if (manual) {
        state = state.copyWith(
            checking: false, error: UpdateCheckError.unsupported);
      }
      return;
    }

    state = state.copyWith(checking: true, clearError: true);
    final uri = Uri.parse('$kOfficialServerUrl/app/latest')
        .replace(queryParameters: {'platform': platform});

    try {
      final response = await http.get(uri,
          headers: const {'accept': 'application/json'}).timeout(_timeout);
      if (response.statusCode != 200) {
        throw FormatException('status ${response.statusCode}');
      }
      // 用 bodyBytes 自己解码：说明里有中文，不能依赖 response.body 猜编码
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('not an object');
      }
      final info = UpdateInfo.tryParse(decoded);
      if (info == null) throw const FormatException('missing fields');

      final now = DateTime.now();
      await _prefs.setInt(_checkedAtKey, now.millisecondsSinceEpoch);
      await _prefs.setString(_resultKey, jsonEncode(info.toJson()));

      final ignored = _prefs.getString(_ignoredKey);
      state = UpdateCheckState(
        latest: info,
        checkedAt: now,
        dismissed: ignored == info.version,
        mutedOn: _prefs.getString(_mutedOnKey),
        skippedVersion: _prefs.getString(_skippedKey),
        // 「稍后」只压住那一次的提醒：查出来的还是同一版就保持沉默，
        // 真发了新版（版本号变了）就该重新弹一次。
        snoozed: state.latest?.version == info.version && state.snoozed,
      );
    } catch (err) {
      // 保留上一轮查到的 latest：断网时用户仍该看得到「有新版本」，
      // 只是同时要说明这次没连上，别让旧结果冒充刚查到的。
      state = state.copyWith(
        checking: false,
        error: classifyCheckFailure(err),
      );
    }
  }

  /// 用户关掉首页横幅：这一版不再自动弹，设置页里仍然能看到。
  Future<void> dismissBanner() async {
    final info = state.latest;
    if (info == null) return;
    state = state.copyWith(dismissed: true);
    await _prefs.setString(_ignoredKey, info.version);
  }

  /// 用户点了「今天不再提醒」：今天不再自动弹橱窗，首页横幅也一起收起。
  ///
  /// 只静默「主动提醒」—— 设置 tab 上的红点和「关于」页里那句「有新版本」
  /// 照旧显示。用户说的是「今天别烦我」，不是「我对新版本没兴趣了」。
  Future<void> muteToday() async {
    final key = dayKey(DateTime.now());
    state = state.copyWith(mutedOn: key);
    await _prefs.setString(_mutedOnKey, key);
  }

  /// 用户点了「稍后更新」：本次使用内不再弹橱窗，横幅照常保留。
  ///
  /// 不落盘是有意的：这是「待会儿再说」，不是「以后都别提醒」。
  void snoozeThisSession() => state = state.copyWith(snoozed: true);

  /// 用户点了「忽略此版本」：这一版不再主动提醒 —— 不弹橱窗、不挂首页横幅、
  /// 红点绿字也一起收掉，到下一版发布才恢复。
  ///
  /// 和「今天不再提醒」的区别是范围：那个只管当天，这个认版本号。手动
  /// 「检查更新」不受影响 —— 用户自己问的，照样如实回答。
  Future<void> ignoreThisVersion() async {
    final info = state.latest;
    if (info == null) return;
    state = state.copyWith(skippedVersion: info.version);
    await _prefs.setString(_skippedKey, info.version);
  }

  /// 当前平台在检查接口里的名字；不支持的平台返回 null。
  static String? _platformKey() {
    if (kIsWeb) return null;
    if (Platform.isAndroid) return 'android';
    if (Platform.isWindows) return 'windows';
    return null;
  }
}

const MethodChannel _appChannel = MethodChannel('cn.lighttodo.todo/app');

/// 打开下载页。
///
/// 只在真的把链接交给系统时返回 true：Android 走原生 Intent 唤起浏览器，
/// 桌面用各自的默认程序。返回 false 时调用方应提示用户手动复制链接 ——
/// 「点了没反应」比「告诉用户怎么做」更糟。
///
/// 这里没有引 url_launcher：需求只有「打开一个 https」，多背一个原生依赖
/// 不划算；而且个别定制 ROM 找不到默认浏览器时插件会抛异常，直接调
/// Intent 能干净地兜回 false。
Future<bool> openDownloadPage(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  if (uri.scheme != 'https' && uri.scheme != 'http') return false;
  if (kIsWeb) return false;

  try {
    if (Platform.isAndroid || Platform.isIOS) {
      final opened = await _appChannel
          .invokeMethod<bool>('openUrl', {'url': uri.toString()});
      return opened ?? false;
    }
    if (Platform.isWindows) {
      await Process.start(
        'rundll32',
        ['url.dll,FileProtocolHandler', uri.toString()],
        mode: ProcessStartMode.detached,
      );
      return true;
    }
    if (Platform.isMacOS) {
      await Process.start('open', [uri.toString()],
          mode: ProcessStartMode.detached);
      return true;
    }
    if (Platform.isLinux) {
      await Process.start('xdg-open', [uri.toString()],
          mode: ProcessStartMode.detached);
      return true;
    }
  } catch (_) {
    // 没有默认浏览器、系统拦了、原生通道没注册：都只是「没打开」
  }
  return false;
}
