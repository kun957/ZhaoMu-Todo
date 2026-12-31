import 'dart:async';

import 'package:drift/drift.dart' show TableUpdate;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme_controller.dart';
import '../features/tasks/task_providers.dart';
import 'database.dart';
import 'sync_client.dart';
import 'sync_service.dart';
import 'sync_store.dart';
import 'webdav_sync.dart';

/// 设置页和同步页读的状态。
class SyncState {
  const SyncState({
    this.configured = false,
    this.syncing = false,
    this.pending = 0,
    this.accountName = '',
    this.lastSyncedAt,
    this.error,
    this.message,
    this.subscription,
    this.mode = SyncMode.server,
  });

  /// 地址和同步码都填了。
  final bool configured;

  /// 正在同步（按钮转圈、禁止重复点）。
  final bool syncing;

  /// 还有多少行没推上去。
  final int pending;

  /// 已登录的账号名；空串表示这台设备是手填同步码连上的。
  final String accountName;

  /// 最近一次成功同步的时间，从本地记录里恢复。
  final DateTime? lastSyncedAt;

  /// 最近一次失败的原因。
  final String? error;

  /// 最近一次成功的提示文案。
  final String? message;

  /// 当前用哪一种同步方式。订阅、账号这些只对官方方式有意义。
  final SyncMode mode;

  /// 专业版状态。null 表示「还没同步过」或「服务端是老部署、不返回这个字段」。
  ///
  /// 内容是最后一次同步时从服务端抄下来的缓存，离线也能显示剩余天数。
  final SyncSubscription? subscription;

  bool get isWebDav => mode == SyncMode.webdav;

  SyncState copyWith({
    bool? configured,
    bool? syncing,
    int? pending,
    String? accountName,
    DateTime? lastSyncedAt,
    String? error,
    String? message,
    SyncSubscription? subscription,
    SyncMode? mode,
    bool clearError = false,
    bool clearMessage = false,
    bool clearSubscription = false,
  }) {
    return SyncState(
      configured: configured ?? this.configured,
      syncing: syncing ?? this.syncing,
      pending: pending ?? this.pending,
      accountName: accountName ?? this.accountName,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      error: clearError ? null : (error ?? this.error),
      message: clearMessage ? null : (message ?? this.message),
      mode: mode ?? this.mode,
      subscription:
          clearSubscription ? null : (subscription ?? this.subscription),
    );
  }
}

/// 云同步的调度器。
///
/// 三件事：把配置读出来给界面、手动触发完整同步、数据一改就自动推一批。
///
/// 自动同步刻意只做「推」不做「拉」：用户连续打字时，每 3 秒拉一次全量
/// 只会白白消耗往返；而「拉」在启动、回前台、手动刷新时做一次就够了。
class SyncController extends StateNotifier<SyncState> {
  SyncController({
    required SyncService service,
    required WebDavSyncService webdav,
    required SyncStore store,
    required AppDatabase db,
    this.debounce = const Duration(seconds: 3),
  })  : _service = service,
        _webdav = webdav,
        _store = store,
        _db = db,
        super(const SyncState());

  final SyncService _service;

  /// 网盘同步引擎。
  final WebDavSyncService _webdav;

  final SyncStore _store;
  final AppDatabase _db;

  /// 当前同步方式对应的后端。
  SyncBackend _backendFor(SyncConfig config) =>
      config.isWebDav ? _webdav : _service;

  /// 网盘模式下的自动上传最小间隔。
  ///
  /// 官方服务端可以「改一条推一条」：请求很轻，几毫秒就完。网盘不一样，
  /// 每次推的是**整份快照**（几十 KB 到几百 KB），所以这里攒一下再传，
  /// 免得连续编辑时把网盘的历史版本刷爆。
  ///
  /// 原来定的是 45 秒，实际用下来太保守：用户改完一条会自动上传，
  /// 但等 45 秒才上去，体验上就等于「没自动同步」。10 秒既能合并连续编辑，
  /// 又远低于坚果云每 30 分钟 600 次的限制。
  static const Duration webdavPushInterval = Duration(seconds: 10);

  /// 上一次自动上传（网盘模式算间隔用）。
  DateTime? _lastPushAt;

  /// 改动停下多久后自动推送。太短会在中文输入法连打时反复触发。
  final Duration debounce;

  StreamSubscription<Set<TableUpdate>>? _sub;
  Timer? _timer;

  /// 同步写入期间抑制自动调度。
  ///
  /// 推送成功后会写回 `rev`，那本身也是一次 UPDATE，会再触发一次自动同步；
  /// 不挡住就会自己叫自己，形成小幅度的同步风暴。
  int _suppress = 0;

  bool _watching = false;

  /// 「配置已经读出来」的信号。
  ///
  /// [startWatching] 里的 [refresh] 是异步的：控制器刚被创建时
  /// `state.configured` 还是 false，此刻外面如果正好调 [syncOnResume]，
  /// 会被误判成「还没配置」而悄悄跳过 —— 冷启动后第一次切回前台丢的那次
  /// 拉取就是这么没的。让所有自动同步先等这个 future 就不会再丢。
  Future<void>? _ready;

  /// 开始监听数据库变更，并做一次启动同步。重复调用无副作用。
  void startWatching() {
    if (_watching) return;
    _watching = true;
    _sub = _db.tableUpdates().listen(
      (_) => _schedule(),
      onError: (Object _) {
        // 自动同步是尽力而为，监听本身出错不该影响本地使用。
      },
    );
    // 只把「读配置」挂进 _ready：它很快完成，外面等它不会跟着等网络。
    _ready = refresh();
    unawaited(_bootstrapSync());
  }

  /// 启动时补一次拉取。
  ///
  /// 冷启动不会触发 `didChangeAppLifecycleState(resumed)` —— 初始状态本来
  /// 就是 resumed，没有「状态变化」这个事件。所以「打开 App 就能看到另一台
  /// 设备的改动」必须在这里主动做，光靠回前台的回调是不够的。
  Future<void> _bootstrapSync() async {
    await _ready;
    if (!mounted || !state.configured) return;
    await _syncIfStale();
  }

  /// 按节流间隔做一次完整同步：刚同步过就跳过，避免来回切窗口刷请求。
  ///
  /// 服务器是用户自建的，请求数要省着花 —— 所以不加前台定时轮询，
  /// 只在「启动」和「回到前台」这两个真实的使用时机拉增量。
  Future<void> _syncIfStale() async {
    final last = state.lastSyncedAt;
    if (last != null &&
        DateTime.now().difference(last) < _resumeSyncInterval) {
      return;
    }
    await syncNow();
  }

  /// 重新读配置和待上传条数。
  Future<void> refresh() async {
    final config = await _store.load();
    final pending = await _backendFor(config).pendingCount();
    if (!mounted) return;
    state = state.copyWith(
      configured: config.configured,
      pending: pending,
      mode: config.mode,
      lastSyncedAt: config.lastSyncedAt,
      accountName: config.accountName,
      // 网盘同步没有订阅这回事：缓存里可能还留着上一次登录账号时的到期时间，
      // 不挡住的话，切到网盘后界面上会冒出一句「专业版有效期至 …」。
      subscription: config.isWebDav ? null : _cachedSubscription(config),
      // 退出登录 / 断开连接后本地缓存已经清空，界面上的剩余天数也要跟着消失，
      // 否则会显示上一个账号的到期日。
      clearSubscription: config.isWebDav || config.subscriptionState.isEmpty,
    );
  }

  /// 用本地缓存拼一个订阅视图，供离线或还没同步时显示。
  ///
  /// 剩余天数用缓存时间现算（[SyncConfig.cachedDaysLeft]）—— 缓存里存的是
  /// 「上次同步那一刻的剩余天数」的话，放两天就会偏，现算才不会骗人。
  SyncSubscription? _cachedSubscription(SyncConfig config) {
    if (config.subscriptionState.isEmpty) return null;
    return SyncSubscription(
      plan: 'official',
      state: config.subscriptionState,
      expiresAt: config.subscriptionExpiresAt,
      daysLeft: config.cachedDaysLeft,
      // 和服务端同一个口径：只有 active / trial 能推，grace 只能拉。
      canPush: config.subscriptionState == 'active' ||
          config.subscriptionState == 'trial',
    );
  }

  /// 完整同步（拉 + 推）。手动点击、页面打开、回到前台时用。
  Future<void> syncNow() async {
    if (state.syncing) return;
    state = state.copyWith(syncing: true, clearError: true, clearMessage: true);
    _suppress++;
    try {
      final config = await _store.load();
      final backend = _backendFor(config);
      final outcome = await backend.sync();
      final pending = await backend.pendingCount();
      if (!mounted) return;
      state = state.copyWith(
        syncing: false,
        pending: pending,
        mode: config.mode,
        lastSyncedAt: outcome.completedAt,
        message: _describe(outcome),
      );
    } on SyncApiException catch (error) {
      if (!mounted) return;
      state = state.copyWith(syncing: false, error: error.message);
    } catch (error) {
      if (!mounted) return;
      state = state.copyWith(syncing: false, error: '同步失败：$error');
    } finally {
      _suppress--;
      _timer?.cancel();
      await refresh();
    }
  }

  /// 切换同步通道（服务器 ⇄ 网盘）。
  ///
  /// 顺序是刻意的：**先把当前通道完整同步一遍，再改 mode**。网盘上传的是
  /// 全量快照，所以只要切之前本地是最新的，服务器上的数据切到网盘后会自动
  /// 整份带过去；反过来也一样。没有这一步，「刚在服务器上改完就切网盘」
  /// 会漏掉最后几条，而且用户永远不知道漏了。
  ///
  /// 返回 false 有两种情况：切换前那次同步失败（网络/订阅），或者新通道
  /// 自己同步失败。前者**不改 mode** —— 宁可让用户重试，也不能让本地库
  /// 里带着没拉全的数据直接换目的地。
  Future<bool> switchChannel(SyncMode target) async {
    if (state.syncing) return false;
    final config = await _store.load();
    // 目标通道没配置就切过去，界面会停在一个连不上的状态 —— 直接拒绝，
    // 让调用方先去把地址/账号填好。
    final ready = switch (target) {
      SyncMode.server => config.serverConfigured,
      SyncMode.webdav => config.webdavConfigured,
    };
    if (!ready) return false;
    if (config.mode != target) {
      if (config.configured) {
        await syncNow();
        if (state.error != null) return false;
      }
      await _store.saveMode(target);
      await refresh();
      if (!mounted) return false;
    }
    await syncNow();
    return state.error == null;
  }

  /// 测试官方服务端的地址和同步码。
  Future<SyncServerStatus> testConnection() => _service.testConnection();

  /// 测试网盘连接：建目录、数一下网盘上有几台设备。
  Future<WebDavStatus> testWebDavConnection() => _webdav.testConnection();

  /// 用兑换码开通 / 续期专业版。成功后立刻刷新界面，不必等下一次同步。
  Future<void> redeem(String code) async {
    final subscription = await _service.redeem(code);
    if (!mounted) return;
    state = state.copyWith(subscription: subscription, clearError: true);
    // 再读一次缓存配置：refresh 会用到期时间现算剩余天数（和服务端口径
    // 一致），也顺手把待上传条数刷新一下。
    await refresh();
  }

  /// 购买页的价格、收款码和提示语。
  Future<BillingConfig> billingConfig() => _service.billingConfig();

  /// 下一单。价格和天数由服务端定。
  Future<BillingOrder> createOrder(int days) => _service.createOrder(days);

  /// 查订单状态（购买页轮询用）。
  Future<BillingOrder> getOrder(String id) => _service.getOrder(id);

  /// 用户点「我已付款」。
  Future<BillingOrder> submitOrder(String id) => _service.submitOrder(id);

  /// 用户点错了「我已付款」：撤回提交，退回待付款。
  Future<BillingOrder> reopenOrder(String id) => _service.reopenOrder(id);

  /// 查「我手上还有没有没结的单」，没有返回 null。
  Future<BillingOrder?> currentOrder() => _service.currentOrder();

  /// 拉一次订阅状态并刷新界面（购买页进入 / 核销成功后调用）。
  ///
  /// [refresh] 只读本地缓存，不请求网络 —— 所以核销后光调它界面不会变，
  /// 必须先把服务端的订阅字段抄回缓存。
  Future<void> refreshSubscription() async {
    try {
      await _service.refreshSubscription();
    } on SyncApiException {
      // 拉不到就沿用缓存；购买页上的订单状态仍能说明「在等确认」。
    }
    await refresh();
  }

  /// 距上一次成功同步不足这个间隔时，「回到前台」不再拉取。
  ///
  /// 用户在两台设备之间来回切窗口很常见，每次都发一轮请求既慢又没必要。
  ///
  /// 但不能太长：窗口焦点就是用户最常做的「我看一眼有没有新东西」的动作，
  /// 设到半分钟时，连续切几次（每次间隔十几秒）会全部落在窗口里被跳过，
  /// 表现就是「怎么切都没反应，只有点立即同步才好」。8 秒足够挡住
  /// 反复切换的抖动，又不会把正常使用中的切回吃掉。
  static const Duration _resumeSyncInterval = Duration(seconds: 8);

  /// 回到前台时调用：把另一端的改动静默拉下来。
  ///
  /// 和 [syncNow] 的区别只有节流。先等 [_ready]：控制器刚被创建那次
  /// 配置还在异步读取，不等待就会被误判成「还没配置」而白丢一次。
  Future<void> syncOnResume() async {
    await _ready;
    if (!mounted || state.syncing || !state.configured) return;
    await _syncIfStale();
  }

  void _schedule() {
    if (_suppress > 0) return;
    _timer?.cancel();
    _timer = Timer(_nextPushDelay(), _autoPush);
  }

  /// 下一次自动上传该等多久。
  ///
  /// 官方方式就是固定的 debounce；网盘方式还要再按「距上次上传」推后：
  /// 用户连续改好几条时，不该每条都整份上传一次快照。
  Duration _nextPushDelay() {
    if (state.mode != SyncMode.webdav) return debounce;
    final last = _lastPushAt;
    if (last == null) return debounce;
    final earliest = last.add(webdavPushInterval).difference(DateTime.now());
    return earliest > debounce ? earliest : debounce;
  }

  Future<void> _autoPush() async {
    if (!mounted || _suppress > 0) return;
    if (!state.configured) return;
    final config = await _store.load();
    final backend = _backendFor(config);
    final pending = await backend.pendingCount();
    if (pending == 0) {
      if (!mounted) return;
      state = state.copyWith(pending: 0);
      return;
    }

    _suppress++;
    try {
      final outcome = await backend.pushPending();
      _lastPushAt = DateTime.now();
      if (!mounted) return;
      state = state.copyWith(
        pending: await backend.pendingCount(),
        lastSyncedAt: outcome.completedAt,
        message: outcome.pushed > 0 ? '已上传 ${outcome.pushed} 条' : null,
        clearError: true,
      );
    } catch (error) {
      // 自动同步失败不弹错：网络抖动很常见，下一次改动或手动同步会重试。
      // 但要把待上传数刷新一下，用户在设置页能看到「还有 N 条没上去」。
      if (!mounted) return;
      state = state.copyWith(pending: await backend.pendingCount());
    } finally {
      _suppress--;
      _timer?.cancel();
    }
  }

  static String _describe(SyncOutcome outcome) {
    if (outcome.pulled == 0 && outcome.pushed == 0) {
      return outcome.conflicts > 0 ? '已同步，${outcome.conflicts} 条被云端版本覆盖' : '已是最新';
    }
    final parts = <String>[
      if (outcome.pushed > 0) '上传 ${outcome.pushed} 条',
      if (outcome.pulled > 0) '拉取 ${outcome.pulled} 条',
      if (outcome.conflicts > 0) '覆盖 ${outcome.conflicts} 条',
    ];
    return '同步完成：${parts.join('，')}';
  }

  @override
  void dispose() {
    _timer?.cancel();
    _sub?.cancel();
    super.dispose();
  }
}

/// 配置存储。按当前空间取：每个账号的 token、同步进度各存各的。
final syncStoreProvider = Provider<SyncStore>((ref) {
  final space = ref.watch(activeSpaceProvider);
  return SyncStore(ref.watch(sharedPreferencesProvider), space: space);
});

/// 同步引擎。
final syncServiceProvider = Provider<SyncService>((ref) {
  final service = SyncService(
    db: ref.watch(databaseProvider),
    store: ref.watch(syncStoreProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});

/// 网盘同步引擎。
///
/// 和官方引擎各建各的：两套连接的鉴权方式完全不同，复用一个实例反而要
/// 在每次调用时判断「现在用的是哪套」。
final webDavSyncServiceProvider = Provider<WebDavSyncService>((ref) {
  final service = WebDavSyncService(
    db: ref.watch(databaseProvider),
    store: ref.watch(syncStoreProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});

/// 全局同步状态。第一次被读到时开始监听数据库。
final syncControllerProvider =
    StateNotifierProvider<SyncController, SyncState>((ref) {
  final controller = SyncController(
    service: ref.watch(syncServiceProvider),
    webdav: ref.watch(webDavSyncServiceProvider),
    store: ref.watch(syncStoreProvider),
    db: ref.watch(databaseProvider),
  );
  controller.startWatching();
  return controller;
});
