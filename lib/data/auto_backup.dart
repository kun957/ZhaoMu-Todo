import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show TableUpdate;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/theme_controller.dart';
import '../features/tasks/task_providers.dart';
import 'backup_service.dart';
import 'database.dart';
import 'note_attachment_backup.dart';
import 'note_attachments.dart';
import 'public_backup_exporter.dart';

/// 自动备份的运行状态，设置页直接读它。
class AutoBackupState {
  const AutoBackupState({
    this.enabled = true,
    this.saving = false,
    this.lastSavedAt,
    this.lastError,
  });

  /// 用户是否开着自动备份。
  final bool enabled;

  /// 正在写盘。
  final bool saving;

  /// 最近一次成功写入的时间。
  final DateTime? lastSavedAt;

  /// 最近一次失败的原因；成功后清空。
  final String? lastError;

  AutoBackupState copyWith({
    bool? enabled,
    bool? saving,
    DateTime? lastSavedAt,
    String? lastError,
    bool clearError = false,
    bool clearSavedAt = false,
  }) {
    return AutoBackupState(
      enabled: enabled ?? this.enabled,
      saving: saving ?? this.saving,
      lastSavedAt: clearSavedAt ? null : (lastSavedAt ?? this.lastSavedAt),
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

/// 数据一改就把整库写一份到「卸载不删」的公共目录。
///
/// 为什么需要它：卸载时系统会直接删掉 `/data/data/<包名>/`，App 没有任何
/// 机会执行清理或备份代码。指望用户记得点「导出」或者指望 ROM 弹「保留数据」
/// 都不现实（实测 vivo 就不弹）。唯一可靠的办法是**每次改动都先写一份到
/// 应用目录之外**，这样无论什么时候卸载，最近的数据都已经在「文档/朝暮Todo」里。
///
/// 写的是固定的 `qingdan-autosave.json`，每次覆盖，不会堆文件；
/// 重装后由 [HomeShell] 检测到它并提示恢复。
class AutoBackupController extends StateNotifier<AutoBackupState> {
  AutoBackupController({
    required AppDatabase db,
    required BackupService backup,
    required PublicBackupExporter exporter,
    Future<Directory> Function()? attachmentsDirectory,
    SharedPreferences? prefs,
    DateTime Function()? now,
    this.debounce = const Duration(seconds: 2),
    this.minInterval = const Duration(seconds: 20),
  })  : _db = db,
        _backup = backup,
        _exporter = exporter,
        _attachmentsDirectory =
            attachmentsDirectory ?? NoteAttachments.root,
        _prefs = prefs,
        _now = now ?? DateTime.now,
        super(AutoBackupState(enabled: prefs?.getBool(_enabledKey) ?? true));

  final AppDatabase _db;
  final BackupService _backup;
  final PublicBackupExporter _exporter;

  /// 笔记图片在应用私有目录下的 `attachments/`。
  final Future<Directory> Function() _attachmentsDirectory;
  final SharedPreferences? _prefs;
  final DateTime Function() _now;

  /// 改动停下多久后写盘：连续编辑时合并成一次。
  final Duration debounce;

  /// 两次写盘之间的最小间隔，避免高频操作把 I/O 打满。
  final Duration minInterval;

  static const String _enabledKey = 'auto_backup_enabled';

  StreamSubscription<Set<TableUpdate>>? _sub;
  Timer? _timer;
  DateTime? _lastWriteAt;
  bool _running = false;
  bool _suspended = false;

  /// 上一轮还在写的时候又来了「必须立刻写」的请求。
  ///
  /// 用户切到桌面准备卸载时，这一轮可能已经过了 debounce、正在写盘；
  /// 直接让 flushNow 落空就等于丢掉最后一次机会，所以记下来等它写完补一次。
  bool _forcePending = false;

  /// 开始监听数据库变更；重复调用无副作用。
  ///
  /// 注意**不在启动时立即写一次**：重装后本地库是空的，若此时写盘会把
  /// 公共目录里那份待恢复的备份覆盖成空文件，数据就彻底没了。
  /// 只响应「真实的数据变更」，并在恢复询问期间用 [suspend] 兜住。
  void start() {
    if (_sub != null) return;
    _sub = _db.tableUpdates().listen(
      (_) {
        if (!state.enabled) return;
        _schedule();
      },
      onError: (Object error) {
        // 数据库本身不可用时（例如测试环境没有 path_provider）不要炸：
        // 自动备份是尽力而为，失败只记录，不影响 App 正常使用。
        if (!mounted) return;
        state = state.copyWith(lastError: '$error');
      },
    );
  }

  /// 暂停自动写入。
  ///
  /// 用于「重装后询问是否恢复」的窗口期：这期间用户可能已经开始加任务，
  /// 若照常写盘会把还没恢复的那份备份覆盖掉。
  void suspend() {
    _suspended = true;
    _timer?.cancel();
  }

  /// 恢复自动写入（会把挂起的改动补写一次）。
  void resume() {
    if (!_suspended) return;
    _suspended = false;
    _schedule();
  }

  /// 立刻写一次（例如 App 退到后台），不等 debounce，也**不受最小间隔限制**。
  ///
  /// 这一步很关键：用户要卸载 App，必然先切到桌面，这里就是最后一次
  /// 能把数据写到应用目录之外的机会。被 minInterval 挡掉就等于没写。
  Future<void> flushNow() async {
    if (_suspended) return;
    _timer?.cancel();
    if (_running) {
      // 上一轮正在写：等它写完立刻再写一次，不能因为并发就放弃这次机会。
      _forcePending = true;
      return;
    }
    await _flush(force: true);
  }

  Future<void> setEnabled(bool value) async {
    if (state.enabled == value) return;
    state = state.copyWith(enabled: value);
    await _prefs?.setBool(_enabledKey, value);
    if (value) {
      _schedule();
    } else {
      _timer?.cancel();
    }
  }

  void _schedule() {
    _timer?.cancel();
    if (!state.enabled || _suspended) return;
    _timer = Timer(debounce, _flush);
  }

  Future<void> _flush({bool force = false}) async {
    if (!mounted || !state.enabled || _suspended) return;
    if (_running) {
      // 上一轮还在写，等它写完再排一次，避免并发写同一个文件
      _schedule();
      return;
    }

    if (!force) {
      final last = _lastWriteAt;
      if (last != null && _now().difference(last) < minInterval) {
        _schedule();
        return;
      }
    }

    _running = true;
    if (mounted) state = state.copyWith(saving: true, clearError: true);
    try {
      final content = await _backup.buildContent();
      await _exporter.save(<String, String>{
        PublicBackupExporter.autoSaveFileName: content,
      });

      // 图片旁挂在「文档/朝暮Todo/attachments」。JSON 落盘成功后再增量同步：
      // 失败只影响图片，不能把「备份失败」甩到设置页吓用户。
      // 空库时禁止删除远端图片 —— 那可能是上一份待恢复的备份。
      try {
        await NoteAttachmentBackup(_exporter).syncOut(
          await _attachmentsDirectory(),
          keep: await _backup.referencedAttachments(),
          pruneRemote: await _hasBusinessData(),
        );
      } catch (_) {
        // 图片同步是尽力而为，下次改动还会再试
      }

      _lastWriteAt = _now();
      if (!mounted) return;
      state = state.copyWith(
        saving: false,
        lastSavedAt: _lastWriteAt,
        clearError: true,
      );
    } catch (error) {
      if (!mounted) return;
      state = state.copyWith(saving: false, lastError: '$error');
    } finally {
      _running = false;
      if (_forcePending) {
        _forcePending = false;
        unawaited(_flush(force: true));
      }
    }
  }

  /// 库里有没有真实数据。只看任务：图片都挂在任务上。
  Future<bool> _hasBusinessData() async {
    final query = _db.select(_db.tasks)..limit(1);
    final rows = await query.get();
    return rows.isNotEmpty;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _sub?.cancel();
    super.dispose();
  }
}

/// 自动备份入口。第一次被读到就会开始监听数据库。
final autoBackupProvider =
    StateNotifierProvider<AutoBackupController, AutoBackupState>((ref) {
  final space = ref.watch(activeSpaceProvider);
  final controller = AutoBackupController(
    db: ref.watch(databaseProvider),
    backup: ref.watch(backupServiceProvider),
    exporter: ref.watch(publicBackupExporterProvider),
    attachmentsDirectory: () =>
        NoteAttachments.root(subdir: space.attachmentsSubdir),
    prefs: ref.watch(sharedPreferencesProvider),
  );
  controller.start();
  return controller;
});
