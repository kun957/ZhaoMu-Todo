/// 混合逻辑时钟（Hybrid Logical Clock）。
///
/// 云同步需要一个**跨设备可比**的版本戳来裁决冲突。直接用 `updatedAt`
/// 有两个问题：
/// * 设备时钟不一定准（差几分钟很正常），谁后改说不清；
/// * 同一毫秒内的两次修改无法区分先后。
///
/// HLC 把「物理时间」和「逻辑计数」拼在一起：正常情况下用物理时间，
/// 一旦发现时钟倒退、或者同一微秒内连续生成，就把计数器 +1。这样生成的
/// 戳一定严格单调递增，同时贴近真实时间。
///
/// 格式固定成 `000001791234567890123-00000-node`：
/// * wall 16 位（微秒时间戳，够用到 2286 年）；
/// * counter 5 位；
/// * node 是设备短标识。
///
/// 三段都是定长或只在最后，所以**字符串字典序 == 时间序**，
/// 可以直接当 TEXT 列比较、排序，SQL 里 `WHERE rev > ?` 就能用。
class Hlc {
  Hlc._();

  /// 全局唯一实例。同步层和仓储层都用它生成版本戳。
  static final Hlc instance = Hlc._();

  static const int _wallDigits = 16;
  static const int _counterDigits = 5;

  /// 允许的最大计数器；真到这一步说明时钟彻底停了，把 wall 硬推一微秒。
  static const int _maxCounter = 99999;

  int _wall = 0;
  int _counter = 0;
  String _node = 'local';

  /// 最近一次生成的戳。持久化之后重启也能接着单调。
  String _last = '';

  /// 最近一次生成的戳（空串表示还没生成过）。
  String get last => _last;

  /// 配置设备标识，并接上一次持久化的戳。
  ///
  /// 传 [lastSeen] 时会把时钟校准到「至少比它大」，所以**必须先调它再生成**，
  /// 否则重启后的第一枚戳可能比库里已有的还小，同步时会被对端判成旧版本。
  void configure({required String node, String? lastSeen}) {
    _node = _sanitizeNode(node);
    if (lastSeen != null && lastSeen.isNotEmpty) {
      observe(lastSeen);
      _last = lastSeen;
    }
  }

  /// 生成下一个版本戳。
  String next() {
    final now = DateTime.now().microsecondsSinceEpoch;
    if (now > _wall) {
      _wall = now;
      _counter = 0;
    } else {
      _counter++;
      if (_counter > _maxCounter) {
        _wall++;
        _counter = 0;
      }
    }
    _last = _compose(_wall, _counter, _node);
    return _last;
  }

  /// 收到对端的戳时校准本地时钟，保证本地下一次一定比它大。
  ///
  /// 解析不了就忽略：一个格式不对的戳不该让整次同步失败。
  void observe(String remote) {
    final parsed = _parse(remote);
    if (parsed == null) return;
    final wall = parsed.wall;
    final counter = parsed.counter;
    if (wall > _wall) {
      _wall = wall;
      _counter = counter;
    } else if (wall == _wall && counter > _counter) {
      _counter = counter;
    }
    if (remote.compareTo(_last) > 0) _last = remote;
  }

  /// 比较两个戳：小于 0 表示 [a] 更旧。
  static int compare(String a, String b) => a.compareTo(b);

  /// [a] 是不是比 [b] 新。
  static bool isNewer(String a, String b) => a.compareTo(b) > 0;

  static String _compose(int wall, int counter, String node) =>
      '${wall.toString().padLeft(_wallDigits, '0')}-'
      '${counter.toString().padLeft(_counterDigits, '0')}-'
      '$node';

  static ({int wall, int counter, String node})? _parse(String value) {
    final first = value.indexOf('-');
    if (first <= 0) return null;
    final second = value.indexOf('-', first + 1);
    if (second <= first) return null;
    final wall = int.tryParse(value.substring(0, first));
    final counter = int.tryParse(value.substring(first + 1, second));
    if (wall == null || counter == null) return null;
    return (wall: wall, counter: counter, node: value.substring(second + 1));
  }

  /// 设备标识不能含 `-`，否则拆段会错位。
  static String _sanitizeNode(String node) {
    final cleaned = node.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '');
    if (cleaned.isEmpty) return 'local';
    return cleaned.length > 16 ? cleaned.substring(0, 16) : cleaned;
  }
}
