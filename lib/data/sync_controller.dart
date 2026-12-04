import 'dart:async';

import 'package:drift/drift.dart' show TableUpdate;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme_controller.dart';
import '../features/tasks/task_providers.dart';
import 'database.dart';
import 'sync_client.dart';
import 'sync_service.dart';
import 'sync_store.dart';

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

  /// 专业版状态。null 表示「还没同步过」或「服务端是老部署、不返回这个字段」。
  ///
  /// 内容是最后一次同步时从服务端抄下来的缓存，离线也能显示剩余天数。
  final SyncSubscription? subscription;

  SyncState copyWith({
    bool? configured,
    bool? syncing,
    int? pending,
    String? accountName,
    DateTime? lastSyncedAt,
    String? error,
    String? message,
    SyncSubscription? subscription,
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
    required SyncStore store,
    required AppDatabase db,
    this.debounce = const Duration(seconds: 3),
  })  : _service = service,
        _store = store,
        _db = db,
        super(const SyncState());

  final SyncService _service;
  final SyncStore _store;
  final AppDatabase _db;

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
    final pending = await _service.pendingCount();
    if (!mounted) return;
    state = state.copyWith(
      configured: config.configured,
      pending: pending,
      lastSyncedAt: config.lastSyncedAt,
      accountName: config.accountName,
      subscription: _cachedSubscription(config),
      // 退出登录 / 断开连接后本地缓存已经清空，界面上的剩余天数也要跟着消失，
      // 否则会显示上一个账号的到期日。
      clearSubscription: config.subscriptionState.isEmpty,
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
      final outcome = await _service.sync();
      final pending = await _service.pendingCount();
      if (!mounted) return;
      state = state.copyWith(
        syncing: false,
        pending: pending,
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

  /// 测试地址和同步码是否可用。
  Future<SyncServerStatus> testConnection() => _service.testConnection();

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
    _timer = Timer(debounce, _autoPush);
  }

  Future<void> _autoPush() async {
    if (!mounted || _suppress > 0) return;
    if (!state.configured) return;
    final pending = await _service.pendingCount();
    if (pending == 0) {
      if (!mounted) return;
      state = state.copyWith(pending: 0);
      return;
    }

    _suppress++;
    try {
      final outcome = await _service.pushPending();
      if (!mounted) return;
      state = state.copyWith(
        pending: await _service.pendingCount(),
        lastSyncedAt: outcome.completedAt,
        message: outcome.pushed > 0 ? '已上传 ${outcome.pushed} 条' : null,
        clearError: true,
      );
    } catch (error) {
      // 自动同步失败不弹错：网络抖动很常见，下一次改动或手动同步会重试。
      // 但要把待上传数刷新一下，用户在设置页能看到「还有 N 条没上去」。
      if (!mounted) return;
      state = state.copyWith(pending: await _service.pendingCount());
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

/// 全局同步状态。第一次被读到时开始监听数据库。
final syncControllerProvider =
    StateNotifierProvider<SyncController, SyncState>((ref) {
  final controller = SyncController(
    service: ref.watch(syncServiceProvider),
    store: ref.watch(syncStoreProvider),
    db: ref.watch(databaseProvider),
  );
  controller.startWatching();
  return controller;
});
