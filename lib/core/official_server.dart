/// 官方同步服务的地址。
///
/// 用户不需要知道它：注册、登录、开通专业版默认都打这里，账号页不再要求
/// 先填地址。只有自己部署了同步服务的人才会改成别的。
///
/// 本地对着 `wrangler dev` 调试时，构建加
/// `--dart-define=OFFICIAL_SERVER=http://127.0.0.1:8787` 覆盖即可，
/// 不用改这行常量。
const String kOfficialServerUrl = String.fromEnvironment(
  'OFFICIAL_SERVER',
  defaultValue: 'https://sync.ykp957.xyz',
);

/// 官方地址去掉协议和结尾斜杠后的样子，界面上显示用（短一点）。
String get officialServerLabel => _bare(kOfficialServerUrl);

/// 某个地址是不是官方服务器。
///
/// 空串算「是」—— 用户没填，就是想用默认的那台。比较时忽略协议、
/// 大小写和结尾斜杠，免得 `https://sync.ykp957.xyz/` 被当成自建地址。
bool isOfficialServer(String url) {
  final value = url.trim();
  if (value.isEmpty) return true;
  return _bare(value) == _bare(kOfficialServerUrl);
}

String _bare(String url) {
  var value = url.trim().toLowerCase();
  value = value.replaceFirst(RegExp(r'^https?://'), '');
  while (value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  return value;
}
