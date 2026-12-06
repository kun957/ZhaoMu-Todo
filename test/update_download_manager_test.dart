// 更新下载协调器：下载不随弹窗生死、进度上报、完成自动拉起安装。
//
// 用假的 ApkUpdater 驱动，不碰网络和原生通道；原生那半（通知栏进度条）
// 是 UpdateDownloadService 的职责，flutter test 测不到，靠真机验证。
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/apk_updater.dart';
import 'package:todo/core/update_download_manager.dart';
import 'package:todo/core/version_check.dart';

const _info = UpdateInfo(
  version: '9.9.9',
  url: 'https://example.com/zhaomu-todo-9.9.9.apk',
  size: 1000,
);

/// 假下载器：把下载/安装/通知的调用都记下来，行为由测试指挥。
class _FakeUpdater extends ApkUpdater {
  int downloadCalls = 0;
  int installCalls = 0;
  int notifyStart = 0;
  int notifyComplete = 0;
  int notifyFail = 0;
  int notifyStop = 0;
  final List<String> progressCalls = [];

  /// 下载时抛出这个错误（如果非 null）。
  ApkUpdateFailure? failWith;

  /// 下载时手动控制进度回调。
  void Function(ApkProgress onProgress)? onDownload;

  /// canInstallPackages 的答案。
  bool allowed = true;

  /// install 的答案。
  InstallResult installResult = InstallResult.installed;

  @override
  Future<bool> canInstallPackages() async => allowed;

  @override
  Future<File> download(
    UpdateInfo info, {
    ApkProgress? onProgress,
    bool Function()? shouldStop,
  }) async {
    downloadCalls++;
    if (failWith != null) throw failWith!;
    if (onDownload != null && onProgress != null) {
      onDownload!(onProgress);
    } else {
      onProgress?.call(500, info.size);
      onProgress?.call(1000, info.size);
    }
    return File('${Directory.systemTemp.path}/fake-update.apk');
  }

  @override
  Future<InstallResult> install(File apk) async {
    installCalls++;
    return installResult;
  }

  @override
  Future<void> notifyDownloadStart(String version) async => notifyStart++;

  @override
  Future<void> notifyDownloadProgress(int received, int? total) async {
    progressCalls.add('$received/$total');
  }

  @override
  Future<void> notifyDownloadComplete(String path, String version) async =>
      notifyComplete++;

  @override
  Future<void> notifyDownloadFail(String message, String version) async =>
      notifyFail++;

  @override
  Future<void> notifyDownloadStop() async => notifyStop++;
}

void main() {
  late _FakeUpdater fake;
  late UpdateDownloadManager manager;

  setUp(() {
    fake = _FakeUpdater();
    manager = UpdateDownloadManager(updater: fake);
  });

  tearDown(() {
    manager.dispose();
  });

  testWidgets('下载完成且在前台：直接拉起安装器，通知收掉', (tester) async {
    // 测试环境默认 lifecycle 就是 resumed
    await manager.start(_info);

    expect(fake.downloadCalls, 1);
    expect(fake.notifyStart, 1);
    expect(fake.notifyComplete, 1);
    expect(fake.installCalls, 1);
    expect(manager.state.value.phase, InstallPhase.installing);
    expect(fake.notifyStop, 1);
  });

  testWidgets('下载完成但在后台：停在 ready，回到前台才拉起安装', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    addTearDown(
      () => tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );

    await manager.start(_info);

    expect(fake.installCalls, 0);
    expect(manager.state.value.phase, InstallPhase.ready);

    // 回到前台：didChangeAppLifecycleState 应自动补一次 install
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(fake.installCalls, 1);
    expect(manager.state.value.phase, InstallPhase.installing);
  });

  testWidgets('没开安装权限：不下载，停在 needPermission', (tester) async {
    fake.allowed = false;
    await manager.start(_info);

    expect(fake.downloadCalls, 0);
    expect(manager.state.value.phase, InstallPhase.needPermission);
  });

  testWidgets('下载失败：报 failed 并把人话文案带出来，通知也报失败', (tester) async {
    fake.failWith = const ApkUpdateFailure(
      ApkUpdateError.network,
      '下载中断（已下 5 MB），可以重试接着下',
    );
    await manager.start(_info);

    expect(manager.state.value.phase, InstallPhase.failed);
    expect(manager.state.value.message, contains('下载中断'));
    expect(fake.notifyFail, 1);
  });

  testWidgets('失败后重试成功：同一个包从断点接着下，最终装上', (tester) async {
    fake.failWith = const ApkUpdateFailure(ApkUpdateError.network, '断了');
    await manager.start(_info);
    expect(manager.state.value.phase, InstallPhase.failed);

    fake.failWith = null;
    await manager.retry();

    expect(fake.downloadCalls, 2);
    expect(manager.state.value.phase, InstallPhase.installing);
    expect(fake.installCalls, 1);
  });

  testWidgets('取消：回空闲、通知撤掉，下载器看到 shouldStop', (tester) async {
    bool sawStop = false;
    fake.onDownload = (onProgress) {
      onProgress(500, 1000);
      manager.cancel();
      sawStop = true;
      onProgress(700, 1000);
    };

    await manager.start(_info);

    expect(sawStop, isTrue);
    expect(manager.state.value.phase, InstallPhase.idle);
    expect(fake.notifyStop, greaterThan(0));
    // 取消后 download 的后续进度不再推进状态
    expect(manager.state.value.received, 0);
  });

  testWidgets('同一个版本重复 start 是幂等的，不会重下', (tester) async {
    await manager.start(_info);
    await manager.start(_info);
    expect(fake.downloadCalls, 1);
  });

  testWidgets('进度写进状态，通知按节流推送', (tester) async {
    fake.onDownload = (onProgress) {
      onProgress(100, 1000);
      onProgress(200, 1000);
      onProgress(300, 1000);
    };

    await manager.start(_info);

    // 状态是实时的
    expect(manager.state.value.received, 300);
    // 通知节流：三次进度在同一个 500ms 窗口里、百分比不同也只推一次
    expect(fake.progressCalls.length, 1);
  });

  testWidgets('安装器报 need_permission：回到授权引导态', (tester) async {
    fake.installResult = InstallResult.needPermission;
    await manager.start(_info);

    expect(manager.state.value.phase, InstallPhase.needPermission);
  });
}
