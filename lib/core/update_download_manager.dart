import 'dart:io';

import 'package:flutter/widgets.dart';

import 'apk_updater.dart';
import 'version_check.dart';

/// 更新流程走到哪一步了。
///
/// 状态的主人是 [UpdateDownloadManager]（下载不随弹窗生死），弹窗只是它
/// 的一个视图 —— 所以枚举放在这里，弹窗文件 re-export 出去给测试和展示层用。
enum InstallPhase {
  /// 空闲：没在更新（弹窗不会渲染这个状态）。
  idle,

  /// 正在查「能不能装」（要不要用户先去开权限）。
  checking,

  /// 用户还没允许「安装未知应用」，等他去设置里打开。
  needPermission,

  /// 正在下载安装包。
  downloading,

  /// 安装包已下好，等着交给系统安装器（自动 / 点按钮 / 点通知都可以）。
  ready,

  /// 已交给系统安装器，等用户在系统弹框里点「安装」。
  installing,

  /// 没成：网络、空间、安装器任何一个环节挂了。
  failed,
}

/// 一次更新下载的全部状态，弹窗和通知都从这里取数。
@immutable
class UpdateDownloadState {
  const UpdateDownloadState({
    this.phase = InstallPhase.idle,
    this.version = '',
    this.received = 0,
    this.total,
    this.message = '',
    this.startedAt,
  });

  final InstallPhase phase;
  final String version;
  final int received;
  final int? total;

  /// 失败原因或一句提示，人话。
  final String message;

  /// 本轮下载开始时间，弹窗拿它算平均速度。
  final DateTime? startedAt;

  UpdateDownloadState copyWith({
    InstallPhase? phase,
    String? version,
    int? received,
    int? total,
    bool clearTotal = false,
    String? message,
    DateTime? startedAt,
  }) {
    return UpdateDownloadState(
      phase: phase ?? this.phase,
      version: version ?? this.version,
      received: received ?? this.received,
      total: clearTotal ? null : (total ?? this.total),
      message: message ?? this.message,
      startedAt: startedAt ?? this.startedAt,
    );
  }
}

/// 更新下载的全局协调器：下载在这里跑，弹窗开开关关都影响不到它。
///
/// 为什么要有这一层：原来下载是弹窗 State 里的一个 Future，弹窗一关
/// （误触返回键、来电话切走、系统回收）下载就断了，用户回来只看到残影。
/// 现在弹窗只负责显示和接按钮，下载归这个单例管：
///
/// - 弹窗关掉 → 下载继续，进度挂在通知栏（原生 UpdateDownloadService）；
/// - 下载完成 → 在前台就直接拉起系统安装界面，在后台就等回到 App 再拉起
///   （Android 10+ 禁止后台启动 Activity，这是系统限制，不是偷懒）；
/// - 通知点「安装」→ 原生直接拉起安装器，不经过 Dart。
///
/// 测试用 `UpdateDownloadManager(...)` 自建实例注入假的 [ApkUpdater]，
/// 不碰单例。
class UpdateDownloadManager with WidgetsBindingObserver {
  UpdateDownloadManager({ApkUpdater? updater})
      : _updater = updater ?? ApkUpdater() {
    WidgetsBinding.instance.addObserver(this);
  }

  /// 全局实例：App 里所有「立即更新」入口共用一次下载。
  static final UpdateDownloadManager instance = UpdateDownloadManager();

  final ApkUpdater _updater;
  final ValueNotifier<UpdateDownloadState> state =
      ValueNotifier(const UpdateDownloadState());

  UpdateInfo? _info;
  File? _file;
  bool _stopped = false;

  /// 通知进度比 UI 更金贵：每 500 ms 或每 1% 刷一次就够，别把通知栏刷成跑马灯。
  int _lastNotifiedAt = 0;

  /// 已经拉起过系统安装界面，别 resume 时再拉一次。
  bool _installLaunched = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 在后台下完的包，回到 App 时自动交给安装器 —— 用户不用点通知也能装。
    if (state == AppLifecycleState.resumed &&
        this.state.value.phase == InstallPhase.ready) {
      installNow();
    }
  }

  /// 开始一次更新。同一个版本正在下 / 已下好 / 安装器已拉起，都幂等返回；
  /// 换了版本则先停旧的。
  Future<void> start(UpdateInfo info) async {
    final current = state.value.phase;
    if (_info?.version == info.version &&
        (current == InstallPhase.downloading ||
            current == InstallPhase.ready ||
            current == InstallPhase.installing)) {
      return;
    }
    if (current == InstallPhase.downloading) {
      cancel();
    }
    _info = info;
    _file = null;
    _stopped = false;
    _installLaunched = false;
    _lastNotifiedAt = 0;
    state.value = UpdateDownloadState(
      phase: InstallPhase.checking,
      version: info.version,
      total: info.size,
    );

    // 先问权限再下载：下完 45 MB 才发现装不了，白等一场。
    final allowed = await _updater.canInstallPackages();
    if (_stopped) return;
    if (!allowed) {
      state.value = state.value.copyWith(phase: InstallPhase.needPermission);
      return;
    }
    await _download();
  }

  /// 失败后重试：同一个 [UpdateInfo] 从断点接着下。
  Future<void> retry() async {
    final info = _info;
    if (info == null) return;
    _stopped = false;
    _installLaunched = false;
    state.value = state.value.copyWith(
      phase: InstallPhase.downloading,
      message: '',
      startedAt: DateTime.now(),
    );
    final allowed = await _updater.canInstallPackages();
    if (_stopped) return;
    if (!allowed) {
      state.value = state.value.copyWith(phase: InstallPhase.needPermission);
      return;
    }
    await _download();
  }

  /// 用户真正点了「取消下载」：断开连接、撤通知、回空闲。
  void cancel() {
    _stopped = true;
    state.value = const UpdateDownloadState();
    _updater.notifyDownloadStop();
  }

  /// 跳到「允许安装未知应用」的开关页。
  Future<bool> openPermissionSettings() async {
    final opened = await _updater.openInstallPermissionSettings();
    if (opened) {
      state.value = state.value
          .copyWith(message: '打开开关后回到这里，点「继续下载」就会接着装。');
    }
    return opened;
  }

  /// 界面层把「打开设置/浏览器失败」之类的小意外报成失败态，文案原样带出。
  void failWith(String message) {
    state.value = state.value
        .copyWith(phase: InstallPhase.failed, message: message);
  }

  /// 用户从设置回来点「继续」：再查一次真实状态，比等 onResume 可靠。
  Future<bool> resumeAfterPermission() async {
    final allowed = await _updater.canInstallPackages();
    if (_stopped) return false;
    if (!allowed) {
      state.value = state.value
          .copyWith(message: '这个开关还是关着的。允许之后再点一次「继续下载」。');
      return false;
    }
    await retry();
    return true;
  }

  /// 把下好的包交给系统安装器（弹窗按钮 / 回到前台自动调用）。
  Future<void> installNow() async {
    final file = _file;
    final info = _info;
    if (file == null || info == null) return;
    if (_installLaunched) return;
    _installLaunched = true;

    state.value = state.value.copyWith(phase: InstallPhase.installing);
    final result = await _updater.install(file);
    if (_stopped) return;

    switch (result) {
      case InstallResult.installed:
        // 系统安装器已经盖在上面了，通知不用再挂着。
        await _updater.notifyDownloadStop();
        state.value = state.value.copyWith(phase: InstallPhase.installing);
        break;
      case InstallResult.needPermission:
        _installLaunched = false;
        state.value = state.value.copyWith(phase: InstallPhase.needPermission);
        break;
      case InstallResult.failed:
      case InstallResult.unsupported:
        _installLaunched = false;
        state.value = state.value.copyWith(
          phase: InstallPhase.failed,
          message: result == InstallResult.unsupported
              ? '这个平台不支持应用内更新，请到官网下载。'
              : '没能打开系统安装器。可以改用浏览器下载，或到「设置 → 应用」里手动安装。',
        );
        break;
    }
  }

  Future<void> _download() async {
    final info = _info!;
    state.value = state.value.copyWith(
      phase: InstallPhase.downloading,
      received: 0,
      message: '',
      startedAt: DateTime.now(),
    );
    await _updater.notifyDownloadStart(info.version);

    try {
      final file = await _updater.download(
        info,
        shouldStop: () => _stopped,
        onProgress: (received, total) {
          if (_stopped) return;
          state.value = state.value.copyWith(received: received, total: total);
          _maybeNotifyProgress(received, total);
        },
      );
      if (_stopped) return;

      _file = file;
      await _updater.notifyDownloadComplete(file.path, info.version);

      // 在前台就直接拉起安装界面；在后台等 didChangeAppLifecycleState 回来再拉
      // （Android 10+ 禁止后台启动 Activity，硬拉会被系统静默拦掉）。
      // lifecycleState 为 null 当作在前台：测试环境就是这个值，别把
      // 「未知」判成「后台」让自动安装永远不触发。
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      final inForeground =
          lifecycle == null || lifecycle == AppLifecycleState.resumed;
      if (inForeground) {
        await installNow();
      } else {
        state.value = state.value.copyWith(phase: InstallPhase.ready);
      }
    } on ApkUpdateFailure catch (err) {
      if (_stopped) return;
      await _updater.notifyDownloadFail(err.message, info.version);
      state.value = state.value.copyWith(
        phase: InstallPhase.failed,
        message: err.message,
      );
    }
  }

  void _maybeNotifyProgress(int received, int? total) {
    // 通知栏 500 ms 刷一次就够：下载本身有 150 ms/1% 的 UI 节流，
    // 这里再挡一道，别把通知栏刷成跑马灯。
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastNotifiedAt < 500) return;
    _lastNotifiedAt = now;
    _updater.notifyDownloadProgress(received, total);
  }

  /// 测试收尾：解绑生命周期观察者，避免用例间互相影响。
  @visibleForTesting
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    state.dispose();
  }
}
