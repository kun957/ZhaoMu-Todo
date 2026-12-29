import 'dart:convert';
import 'dart:io' show File, Platform;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/changelog.dart';
import '../../core/catch_up.dart';
import '../../core/desktop_shell.dart';
import '../../core/theme.dart';
import '../../core/theme_controller.dart';
import '../../core/theme_presets.dart';
import '../../core/version_check.dart';
import '../../data/auto_backup.dart';
import '../../data/backup_history.dart';
import '../../data/backup_service.dart';
import '../../data/database.dart';
import '../../data/public_backup_exporter.dart';
import '../../data/space_store.dart';
import '../../data/space_transfer.dart';
import '../../data/sync_controller.dart';
import '../calendar/calendar_providers.dart';
import '../tasks/task_providers.dart';
import 'about_page.dart';
import 'account_page.dart';
import 'data_view_page.dart';
import 'space_transfer_dialog.dart';
import 'sync_page.dart';
import 'trash_page.dart';
import 'widget_appearance_page.dart';

/// 设置页：只放能用的开关和入口，不写开发计划或解释性文案。
///
/// 排布按「找东西的顺序」分五组，每组顶上有一行小标题：
/// 账号 → 外观 → 待办 → 备份 → 设备 → 关于。
/// 组标题只是路标，不解释功能；说明性的话放每一行自己的副标题里，
/// 这样从上往下扫一眼标题就知道东西在哪，不用逐行读。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final trashCount = ref.watch(trashTasksProvider).valueOrNull?.length ?? 0;
    final mobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
    final android = !kIsWeb && Platform.isAndroid;
    final desktop = DesktopShell.instance.isDesktop;

    // 系统集成按平台出现：日历权限、桌面小组件、开机自启、悬浮小窗都是
    // 「装在哪台设备上」的事，凑成一个「设备」组；一个都没有时整组不显示。
    final deviceTiles = <Widget>[
      if (mobile) const _CalendarAccessTile(),
      if (android) const _HomeWidgetTile(),
      if (desktop) const _AutoStartTile(),
      if (desktop) const _FloatingTile(),
    ];

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
              children: [
                Text(
                  '设置',
                  style: theme.textTheme.headlineMedium,
                ),
                const SizedBox(height: 18),
                const _AccountCard(),
                const SizedBox(height: 26),
                const _SettingsSection(
                  title: '外观',
                  children: [
                    _ThemePickerTile(),
                    _BrightnessTile(),
                  ],
                ),
                const SizedBox(height: 26),
                _SettingsSection(
                  title: '待办',
                  children: [
                    const _CatchUpTile(),
                    ListTile(
                      leading: const Icon(Icons.article_outlined),
                      title: const Text('数据视图'),
                      subtitle: const Text('按日期生成可读清单，可复制或另存'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const DataViewPage(),
                        ),
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.restore_from_trash_outlined),
                      title: const Text('回收站'),
                      subtitle: Text(
                        trashCount == 0
                            ? '没有已删除的待办'
                            : '$trashCount 项已删除的待办，可随时恢复',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const TrashPage(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 26),
                const _SettingsSection(
                  title: '备份',
                  children: [_BackupTile()],
                ),
                if (deviceTiles.isNotEmpty) ...[
                  const SizedBox(height: 26),
                  _SettingsSection(title: '设备', children: deviceTiles),
                ],
                const SizedBox(height: 26),
                const _SettingsSection(
                  title: '关于',
                  children: [_AboutTile()],
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 一组设置：顶上一行小标题 + 一张卡，卡里的行之间自动加分隔线。
class _SettingsSection extends StatelessWidget {
  const _SettingsSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) rows.add(const Divider(height: 1));
      rows.add(children[i]);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
          child: Text(
            title,
            style: theme.textTheme.labelMedium?.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        Material(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(kRadius),
          clipBehavior: Clip.antiAlias,
          child: Column(children: rows),
        ),
      ],
    );
  }
}

/// 主题色选择：三套手调预设 +（移动端）「跟随壁纸」。
class _ThemePickerTile extends ConsumerWidget {
  const _ThemePickerTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final current = ref.watch(themeSeedProvider);
    final brightness = theme.brightness;
    final canFollowWallpaper =
        !kIsWeb && (Platform.isAndroid || Platform.isIOS);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.palette_outlined,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 16),
              Text('主题色', style: theme.textTheme.bodyLarge),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 14,
            runSpacing: 10,
            children: [
              for (final preset in ThemePreset.values)
                _Swatch(
                  color: preset.previewColor(brightness),
                  label: preset.label,
                  selected: current == preset.seed,
                  onTap: () =>
                      ref.read(themeSeedProvider.notifier).select(preset.seed),
                ),
              if (canFollowWallpaper)
                _Swatch(
                  gradient: const SweepGradient(
                    colors: [
                      Color(0xFF1F6F5C),
                      Color(0xFF2C5A85),
                      Color(0xFFA34E37),
                      Color(0xFF1F6F5C),
                    ],
                  ),
                  label: '跟随壁纸',
                  selected: current == AppThemeSeed.auto,
                  onTap: () => ref
                      .read(themeSeedProvider.notifier)
                      .select(AppThemeSeed.auto),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    this.color,
    this.gradient,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Color? color;
  final Gradient? gradient;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: color,
                gradient: gradient,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? theme.colorScheme.onSurface
                      : Colors.transparent,
                  width: 2,
                ),
              ),
              child: selected
                  ? const Icon(Icons.check, size: 18, color: Colors.white)
                  : null,
            ),
            const SizedBox(height: 5),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: selected
                    ? theme.colorScheme.onSurface
                    : theme.colorScheme.onSurfaceVariant,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 深浅模式：跟随系统 / 一直浅色 / 一直深色。
///
/// 以前这一行只是写着「跟随系统深浅色」的死行，点了没反应，看着像个坏按钮；
/// 现在点开能真的钉死深浅色，副标题直接显示当前选的是哪种。
class _BrightnessTile extends ConsumerWidget {
  const _BrightnessTile();

  static const _options = [
    (ThemeMode.system, '跟随系统', '跟着手机的深色开关自动切换', Icons.brightness_auto),
    (ThemeMode.light, '浅色', '一直用浅色，不受系统设置影响', Icons.light_mode_outlined),
    (ThemeMode.dark, '深色', '一直用深色，夜里看不刺眼', Icons.dark_mode_outlined),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(themeModeProvider);
    final label = _options.firstWhere((option) => option.$1 == current).$2;

    return ListTile(
      leading: const Icon(Icons.brightness_6_outlined),
      title: const Text('深浅模式'),
      subtitle: Text(label),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _pick(context, ref, current),
    );
  }

  Future<void> _pick(
    BuildContext context,
    WidgetRef ref,
    ThemeMode current,
  ) async {
    final theme = Theme.of(context);
    final choice = await showModalBottomSheet<ThemeMode>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Text('深浅模式', style: theme.textTheme.titleMedium),
            ),
            for (final option in _options)
              ListTile(
                leading: Icon(option.$4),
                title: Text(option.$2),
                subtitle: Text(option.$3),
                trailing: option.$1 == current
                    ? Icon(Icons.check, color: theme.colorScheme.primary)
                    : null,
                onTap: () => Navigator.of(context).pop(option.$1),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (choice != null) {
      await ref.read(themeModeProvider.notifier).select(choice);
    }
  }
}

///
/// 排障用：用户反馈「在系统日历里加了日程，App 里看不到」时，
/// 最常见的两个原因就是「没给日历权限」和「没重新读一次」。
/// 这里把权限状态摆到明面上，并给一个手动重读入口。
class _CalendarAccessTile extends ConsumerStatefulWidget {
  const _CalendarAccessTile();

  @override
  ConsumerState<_CalendarAccessTile> createState() =>
      _CalendarAccessTileState();
}

class _CalendarAccessTileState extends ConsumerState<_CalendarAccessTile> {
  bool? _granted;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    // 只查状态，不弹系统授权框（进设置页时不该突然跳权限弹窗）
    final ok = await ref.read(deviceCalendarProvider).checkPermission();
    if (mounted) setState(() => _granted = ok);
  }

  Future<void> _request() async {
    final ok = await ref.read(deviceCalendarProvider).ensurePermission();
    if (mounted) {
      setState(() => _granted = ok);
      if (ok) refreshDeviceCalendar(ref);
    }
  }

  void _refresh() {
    setState(() => _busy = true);
    refreshDeviceCalendar(ref);
    // 日历读取是异步的，这里不做精确等待，给用户一个即时反馈即可
    Future<void>.delayed(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _busy = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final granted = _granted;
    final status = granted == null
        ? '检查中…'
        : granted
            ? '已授权'
            : '未授权';

    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.event_available_outlined),
          title: const Text('系统日历'),
          subtitle: Text(status),
          trailing: granted == false
              ? FilledButton.tonal(
                  onPressed: _request,
                  child: const Text('授权'),
                )
              : null,
        ),
        if (granted == true) ...[
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.refresh),
            title: const Text('重新读取系统日历'),
            trailing: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
            onTap: _busy ? null : _refresh,
          ),
        ],
      ],
    );
  }
}

/// 数据备份：导出 / 导入本地 JSON 备份。
///
/// 重装 App、换手机、或者不小心卸载之前，先把这份 JSON 存到手机外面，
/// 之后用「从文件导入」原样恢复。
///
/// 备份**只**处理 `.json`：可读的 Markdown 已经是独立的「数据视图」，
/// 不再跟着备份一起生成，也不会被当成恢复数据源。
class _BackupTile extends ConsumerStatefulWidget {
  const _BackupTile();

  @override
  ConsumerState<_BackupTile> createState() => _BackupTileState();
}

class _BackupTileState extends ConsumerState<_BackupTile> {
  bool _busy = false;

  /// 是否已经拿到「文档」目录的授权；null 表示还在查询。
  bool? _folderGranted;

  @override
  void initState() {
    super.initState();
    _refreshFolderAccess();
  }

  Future<void> _refreshFolderAccess() async {
    final granted =
        await ref.read(publicBackupExporterProvider).hasFolderAccess();
    if (!mounted) return;
    setState(() => _folderGranted = granted);
  }

  /// 把「文档」目录授权给 App。
  ///
  /// 授权后自动备份改走 SAF 直接管理文件夹：能覆盖同名文件、清掉系统改名
  /// 出来的 `qingdan-autosave (1).json`，不会每次重装都多一份。
  Future<void> _authorizeFolder() async {
    if (_busy) return;
    setState(() => _busy = true);
    // 打开系统目录选择器会让 App 进入 paused 并触发一次强制写盘；
    // 如果此时库还是空的，就会把待恢复的备份覆盖成空文件 —— 先冻结。
    final autoBackup = ref.read(autoBackupProvider.notifier)..suspend();
    try {
      final ok =
          await ref.read(publicBackupExporterProvider).requestFolderAccess();
      if (!mounted) return;
      if (ok) {
        // 首页顶部那条「未授权」提醒读的是这个 provider，授权后要立刻刷新。
        ref.invalidate(folderAccessProvider);
        await _refreshFolderAccess();
        if (!mounted) return;
        _toast('已授权，之后的自动备份会覆盖同一个文件');
      }
    } on PublicExportException catch (error) {
      _toast(error.message, error: true);
    } finally {
      autoBackup.resume();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 备份已经不再顺带生成 Markdown：可读视图交给「数据视图」按日期生成。
  void _toast(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          backgroundColor: error ? Theme.of(context).colorScheme.error : null,
        ),
      );
  }

  Future<void> _export() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final service = ref.read(backupServiceProvider);
      final result = await service.exportToAppDirectory();
      if (!mounted) return;

      // 记下这次成功导出：设置页副标题立刻变成「刚刚备份过」
      await ref.read(backupHistoryProvider).record(
            publicLocation: result.publicExport?.location,
          );
      if (!mounted) return;
      setState(() {});

      // 已经有一份落在卸载不会删的公共目录里，就不用每次再让人「另存为」；
      // 只有公共目录写失败时才退回手动保存，保证备份一定出得去。
      if (result.savedOutsideApp) {
        final images = result.attachmentCount > 0
            ? '、${result.attachmentCount} 张笔记图片'
            : '';
        final imageError = result.attachmentError != null
            ? '（图片没同步上去：${result.attachmentError}）'
            : '';
        _toast(
          '已导出 ${result.taskCount} 条任务、${result.sessionCount} 条专注记录'
          '$images，并自动存到「${result.publicExport!.location}」$imageError',
        );
        return;
      }

      // 保留原来的「另存为」兜底：桌面端、iOS 以及写公共目录失败时用
      final saved = await _trySaveAs(
        await result.file.readAsString(),
        result.file,
      );
      if (!mounted) return;

      if (saved != null) {
        _toast(
          '已导出 ${result.taskCount} 条任务、${result.sessionCount} 条专注记录'
          '${result.attachmentCount > 0 ? '；${result.attachmentCount} 张笔记图片在备份目录里' : ''}',
        );
      } else {
        await _showExportPathDialog(result);
      }
    } catch (error) {
      _toast('导出失败：$error', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 尝试用系统「另存为」对话框把文件交到用户手上。
  ///
  /// 桌面端稳定支持；部分安卓机型不支持保存对话框，返回 null 走兜底提示。
  Future<String?> _trySaveAs(String content, File file) async {
    if (kIsWeb) return null;
    try {
      final bytes = Uint8List.fromList(utf8.encode(content));
      return await FilePicker.saveFile(
        dialogTitle: '保存备份文件',
        fileName: file.uri.pathSegments.last,
        bytes: bytes,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _showExportPathDialog(ExportResult result) async {
    final path = result.file.path;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('备份已生成'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '共 ${result.taskCount} 条任务、${result.sessionCount} 条专注记录。',
            ),
            if (result.publicExportError != null) ...[
              const SizedBox(height: 12),
              Text(
                '没能自动存到公共目录：${result.publicExportError}\n'
                '请按下面的方法把文件保存到手机外面。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
              ),
            ],
            const SizedBox(height: 12),
            const Text('文件路径：'),
            const SizedBox(height: 4),
            SelectableText(
              path,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Text(
              '备份是「朝暮Todo」目录里的这份 .json 加旁边的 attachments/'
              '（笔记图片）。换机或重装时请把整个目录一起拷走，'
              '只拷 .json 的话笔记图片会丢。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Text(
              '安卓上可以点「复制路径」，再用文件管理器按路径找到它。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: path));
              Navigator.of(context).pop();
              _toast('路径已复制');
            },
            child: const Text('复制路径'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _import() async {
    if (_busy) return;

    final picked = await FilePicker.pickFiles(
      dialogTitle: '选择备份文件',
      type: FileType.any,
      withData: true,
    );
    final file = picked?.files.firstOrNull;
    if (file == null) return;

    // 小文件直接读内存；大文件按路径读，避免 in-memory 拷贝
    String content;
    try {
      final bytes = file.bytes ??
          (file.path == null ? null : await File(file.path!).readAsBytes());
      if (bytes == null) {
        _toast('读不到这个文件', error: true);
        return;
      }
      content = utf8.decode(bytes);
    } catch (error) {
      _toast('读取文件失败：$error', error: true);
      return;
    }

    // 只接受 .json：Markdown 是展示文件，选中时给一句明确的提示
    final service = ref.read(backupServiceProvider);
    try {
      content = await service.resolveImportContent(file.name, content);
    } on BackupException catch (error) {
      _toast(error.message, error: true);
      return;
    }

    // 先解析一下，确认是备份文件再问用户用哪种方式导入
    final BackupPayload payload;
    try {
      payload = BackupPayload.fromJson(
        jsonDecode(content),
        currentSchemaVersion: ref.read(databaseProvider).schemaVersion,
      );
    } on BackupException catch (error) {
      _toast(error.message, error: true);
      return;
    } on FormatException {
      _toast('文件不是合法的 JSON，可能已损坏', error: true);
      return;
    } catch (error) {
      _toast('备份文件无法识别：$error', error: true);
      return;
    }

    if (!mounted) return;
    final overwrite = await _askImportMode(payload);
    if (overwrite == null || !mounted) return;

    setState(() => _busy = true);
    try {
      final result = await service.importContent(content, overwrite: overwrite);
      if (!mounted) return;
      final images =
          result.attachmentCount > 0 ? '、${result.attachmentCount} 张笔记图片' : '';
      var message = result.overwritten
          ? '已恢复 ${result.taskCount} 条任务、${result.sessionCount} 条专注记录$images'
          : '已合并 ${result.taskCount} 条任务、${result.sessionCount} 条专注记录$images'
              '${result.skipped > 0 ? '，跳过 ${result.skipped} 条较旧数据' : ''}';

      // 笔记里引用了图，但公共目录里没有对应文件：多半是只拷了 .json。
      // 这时候要明确告诉用户去补 attachments 目录，否则笔记里是「图片缺失」。
      final missing = result.expectedAttachmentCount - result.attachmentCount;
      if (missing > 0) {
        message += '。还有 $missing 张笔记图片没在备份目录找到，'
            '请把「文档/朝暮Todo/attachments」一起放回去再导入一次';
      }
      _toast(message);
    } catch (error) {
      _toast('导入失败：$error', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 把本机空间的数据搬进当前账号空间。
  ///
  /// 只在当前不是本机空间时出现。先预览（有多少、哪些已经存在、最近改了啥），
  /// 用户确认后才写。去重靠 id，同一条记录不会变成两条。
  Future<void> _openTransfer() async {
    if (_busy) return;
    final target = ref.read(activeSpaceProvider);
    if (target.isLocal) return;
    setState(() => _busy = true);
    AppDatabase? sourceDb;
    try {
      final prefs = ref.read(sharedPreferencesProvider);
      final local = SpaceStore(prefs).loadAll().firstWhere(
            (space) => space.isLocal,
            orElse: SpaceStore.defaultLocal,
          );
      sourceDb = AppDatabase(name: local.dbName);
      final transfer = SpaceTransfer(
        source: local,
        sourceDb: sourceDb,
        target: target,
        targetDb: ref.read(databaseProvider),
      );
      final preview = await transfer.preview();
      if (!mounted) return;
      if (!preview.hasSourceData) {
        _toast('本机空间里还没有数据');
        return;
      }
      final choice = await showSpaceTransferDialog(context, preview);
      if (!choice.confirmed || !mounted) return;

      final result = await transfer.run(clearSource: choice.clearSource);
      if (!mounted) return;
      _toast(result.describe());
    } catch (error) {
      if (mounted) _toast('搬数据失败：$error', error: true);
    } finally {
      await sourceDb?.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 询问导入方式。返回 true = 覆盖，false = 合并，null = 取消。
  Future<bool?> _askImportMode(BackupPayload payload) {
    final exported = payload.exportedAt;
    final when =
        '${exported.year}-${_two(exported.month)}-${_two(exported.day)} '
        '${_two(exported.hour)}:${_two(exported.minute)}';
    final currentSpace = ref.read(activeSpaceProvider);
    // 老备份没有 spaceId，视为「不区分空间」，不吓唬用户。
    final fromOtherSpace =
        payload.spaceId.isNotEmpty && payload.spaceId != currentSpace.id;
    final source = payload.spaceLabel.trim();
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('导入备份'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '备份时间：$when\n'
              '${source.isEmpty ? '' : '来源空间：$source\n'}'
              '内容：${payload.tasks.length} 条任务、'
              '${payload.focusSessions.length} 条专注记录',
            ),
            if (fromOtherSpace) ...[
              const SizedBox(height: 12),
              Text(
                '这份备份来自「$source」空间，不是当前空间。'
                '导入后它会变成当前空间的数据，账号同步也会把它当成当前账号的内容。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                      height: 1.5,
                    ),
              ),
            ],
            const SizedBox(height: 16),
            Text(
              '「合并」会把备份里较新的任务补进来，不动现有数据；'
              '「覆盖」会先清空当前全部数据再恢复成备份的样子，'
              '适合重装后从零恢复。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('覆盖当前数据'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('合并'),
          ),
        ],
      ),
    );
  }

  static String _two(int value) => value.toString().padLeft(2, '0');

  /// 自动备份的副标题：状态、上次写入时间、失败原因都放这儿。
  static String _autoBackupSubtitle(AutoBackupState state) {
    if (!state.enabled) {
      return '已关闭';
    }
    final error = state.lastError;
    if (error != null) {
      return '上次备份失败：$error';
    }
    final saved = state.lastSavedAt;
    if (saved == null) {
      return '改动后自动存一份到公共目录';
    }
    final elapsed = DateTime.now().difference(saved);
    final when = elapsed.inMinutes < 1
        ? '刚刚'
        : elapsed.inHours < 1
            ? '${elapsed.inMinutes} 分钟前'
            : elapsed.inDays < 1
                ? '${elapsed.inHours} 小时前'
                : '${elapsed.inDays} 天前';
    return '上次自动备份：$when';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final history = ref.watch(backupHistoryProvider);
    final autoBackup = ref.watch(autoBackupProvider);
    final activeSpace = ref.watch(activeSpaceProvider);
    final now = DateTime.now();
    final lastBackup = history.lastBackupAt;
    final stale = isBackupStale(lastBackup, now);
    // 备份时间直接写在「导出」这一行的副标题上：它是这次点下去之前的状况，
    // 不用再单占一行「备份数据」——那一行点了没反应，最容易让人当成坏按钮。
    final lastBackupText = describeLastBackup(lastBackup, now);
    return Column(
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.autorenew),
          title: const Text('自动备份'),
          subtitle: Text(_autoBackupSubtitle(autoBackup)),
          value: autoBackup.enabled,
          onChanged: _busy
              ? null
              : (value) =>
                  ref.read(autoBackupProvider.notifier).setEnabled(value),
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.folder_outlined),
          title: const Text('备份目录'),
          subtitle: Text(
            _folderGranted == null
                ? '正在检查…'
                : _folderGranted!
                    ? '已授权 · 写入「文档/朝暮Todo」，笔记图片在同目录下'
                    : '未授权，点此授权',
          ),
          trailing: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : null,
          onTap: _busy ? null : _authorizeFolder,
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.file_upload_outlined),
          title: const Text('导出到文件'),
          subtitle: Text(
            lastBackupText,
            style: stale ? TextStyle(color: theme.colorScheme.error) : null,
          ),
          trailing: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : null,
          onTap: _busy ? null : _export,
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.file_download_outlined),
          title: const Text('从文件导入'),
          subtitle: const Text('选择 .json 备份；图片从备份目录读回'),
          onTap: _busy ? null : _import,
        ),
        // 搬数据只在账号空间里有意义：把不登录时记的东西并进这个账号。
        if (!activeSpace.isLocal) ...[
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.move_down_outlined),
            title: const Text('从本机空间搬数据'),
            subtitle: const Text('把不登录时记的任务并进这个账号，可先预览'),
            onTap: _busy ? null : _openTransfer,
          ),
        ],
      ],
    );
  }
}

/// 设置页顶部的账号卡。
///
/// 账号是设置页里唯一带「身份」性质的东西，放在最上面和大多数 App 一致。
/// 但朝暮Todo 不登录也能完整使用，所以未登录时不放大按钮催注册：标题照常
/// 写「登录账号」，右边只挂一个轻量的「登录」，点整卡还是进云同步页看细节。
class _AccountCard extends ConsumerWidget {
  const _AccountCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = ref.watch(syncControllerProvider);
    final name = state.accountName.trim();
    // 网盘同步没有「账号」这个概念，但它同样是一种「已连接」的状态：
    // 卡片要显示成「我的网盘」，而不是继续催人登录。
    final webDav = state.isWebDav;
    final loggedIn = webDav || (state.configured && name.isNotEmpty);
    final initial = name.isEmpty ? '?' : name.substring(0, 1).toUpperCase();
    final (subtitle, isError) = _describe(state);

    return Material(
      color: scheme.surface,
      borderRadius: BorderRadius.circular(kRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openSyncPage(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: loggedIn
                    ? BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            scheme.primary,
                            Color.lerp(scheme.primary, Colors.black, 0.22)!,
                          ],
                        ),
                      )
                    : BoxDecoration(
                        shape: BoxShape.circle,
                        color: scheme.onSurface.withValues(alpha: 0.06),
                      ),
                child: webDav
                    ? const Icon(Icons.cloud_outlined, color: Colors.white)
                    : loggedIn
                        ? Text(
                            initial,
                            style: TextStyle(
                              color: scheme.onPrimary,
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          )
                        : Icon(Icons.person_outline,
                            color: scheme.onSurfaceVariant),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      webDav ? '我的网盘' : (loggedIn ? name : '登录账号'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          theme.textTheme.titleMedium?.copyWith(fontSize: 16),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isError ? scheme.error : scheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              if (!state.configured) ...[
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: () => _openLogin(context, ref),
                  child: const Text('登录'),
                ),
              ] else
                Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }

  /// 副标题跟着同步状态走，出问题时直接写在脸上，不用点进去才知道。
  static (String, bool) _describe(SyncState state) {
    if (!state.configured) {
      // 本机空间：没登录时数据只在这台设备上，登录后才会切到该账号的空间。
      return ('本机空间 · 不登录也能离线使用，登录后与手机电脑共用', false);
    }

    // 网盘同步：没有订阅、没有账号，只有「传没传上去」。
    if (state.isWebDav) {
      final error = state.error;
      if (error != null) return ('上次同步失败：$error', true);
      if (state.syncing) return ('正在同步…', false);
      if (state.pending > 0) return ('${state.pending} 条改动等待上传', false);
      return ('数据存在你的网盘里 · ${_whenLabel(state.lastSyncedAt)}', false);
    }

    // 订阅状态优先：未开通 / 已到期的账号同步必然失败，这时候再报一句
    // 「上次同步失败」只会让人更糊涂，直接说清楚该去开通。
    final sub = state.subscription;
    final blocked = sub != null && !sub.isActive;
    final error = state.error;
    if (error != null && !blocked) return ('上次同步失败：$error', true);

    if (sub != null) {
      if (sub.isPermanent) return ('专业版 · 永久', false);
      if (sub.isActive) {
        return ('专业版 · 有效期至 ${sub.expiryDateText ?? '—'}', sub.expiringSoon);
      }
      if (sub.inGrace) return ('专业版已到期 · 续费后继续同步', true);
      // 从来没开通过：别说「已到期」，那会让新用户以为账号坏了。
      if (sub.expiresAt == null) {
        return ('账号未开通 · 开通后手机和电脑同步', false);
      }
      return ('专业版已到期 · 续费后继续同步', true);
    }

    if (state.syncing) return ('正在同步…', false);
    if (state.pending > 0) return ('${state.pending} 条改动等待上传', false);
    final when = _whenLabel(state.lastSyncedAt);
    if (state.accountName.trim().isEmpty) {
      return (state.lastSyncedAt == null ? '已连接，还没有同步过' : '已连接 · $when', false);
    }
    return (when, false);
  }

  Future<void> _openSyncPage(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const SyncPage()),
    );
  }

  /// 未登录时的快捷入口：跳过云同步页，直接到登录框。
  ///
  /// 成功后刷新一次同步状态，卡片立刻从「登录账号」变成账号名，
  /// 不用等回到设置页再手动同步一次。
  Future<void> _openLogin(BuildContext context, WidgetRef ref) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const AccountPage()),
    );
    if (changed == true) {
      await ref.read(syncControllerProvider.notifier).refresh();
    }
  }

  static String _whenLabel(DateTime? time) {
    if (time == null) return '还没有同步过';
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return '刚刚同步';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前同步';
    if (diff.inDays < 1) return '${diff.inHours} 小时前同步';
    return '${diff.inDays} 天前同步';
  }
}

/// 更新日志入口。
/// 「关于」入口：版本号写在副标题，有新版本时补一句并挂个点。
///
/// 检查更新本身仍在关于页里（和微信「设置 → 关于微信 → 检查新版本」一个路子），
/// 这里只负责把「有个新版本」这件事在设置首页就露出来 —— 否则用户一旦
/// 关掉首页横幅，除了滚到最底部的那行绿字就再没有别的提示。
class _AboutTile extends ConsumerWidget {
  const _AboutTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = ref.watch(updateCheckProvider);
    final info = state.latest;
    // 「忽略此版本」后这里也收掉：绿字和小圆点都是催更新的展示，
    // 用户说的是这一版别再催；下一版发布后照常显示。
    final showHint = state.showUpdateHint;

    return ListTile(
      leading: const Icon(Icons.info_outline),
      title: const Text('关于朝暮Todo'),
      subtitle: Text(
        showHint && info != null
            ? 'v$kAppVersion · 有新版本 ${info.version}'
            : 'v$kAppVersion',
        style: showHint ? TextStyle(color: scheme.primary) : null,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showHint)
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: scheme.primary,
                shape: BoxShape.circle,
              ),
            ),
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const AboutPage()),
      ),
    );
  }
}
/// 「每日遗留提醒」入口：点开三选一——每天问我 / 自动移到今天 / 不提醒。
///
/// 以前只是一个开关：关掉之后首页就不再问「昨天的活要不要挪到今天」，
/// 适合习惯让任务停在原日期、自己决定什么时候补的人。现在多了一档
/// 「自动移到今天」：打开 App 时直接把遗留挪走，不再弹卡片询问。
class _CatchUpTile extends ConsumerWidget {
  const _CatchUpTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(catchUpSettingsProvider);
    final subtitle = !settings.enabled
        ? '已关闭'
        : switch (settings.mode) {
            CatchUpMode.prompt => '每天第一次打开时，提示没做完的待办',
            CatchUpMode.auto => '打开 App 时自动把遗留待办移到今天',
          };
    return ListTile(
      leading: const Icon(Icons.wb_twilight),
      title: const Text('每日遗留提醒'),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _pick(context, ref),
    );
  }

  Future<void> _pick(BuildContext context, WidgetRef ref) async {
    final theme = Theme.of(context);
    final settings = ref.read(catchUpSettingsProvider);
    final current = settings.enabled ? settings.mode : _CatchUpChoice.off;
    final choice = await showModalBottomSheet<_CatchUpChoice>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 2),
              child: Text('每日遗留提醒', style: theme.textTheme.titleMedium),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Text('昨天没做完的待办，第二天怎么处理？'),
            ),
            for (final option in _options)
              ListTile(
                leading: Icon(option.$3),
                title: Text(option.$1),
                subtitle: Text(option.$2),
                trailing: option.$4 == current
                    ? Icon(Icons.check, color: theme.colorScheme.primary)
                    : null,
                onTap: () => Navigator.of(context).pop(option.$4),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    // 用户直接关掉面板（pop 回来 null）就什么都不改。
    if (choice == null) return;
    final notifier = ref.read(catchUpSettingsProvider.notifier);
    if (choice == _CatchUpChoice.off) {
      await notifier.setEnabled(false);
      return;
    }
    if (!settings.enabled) await notifier.setEnabled(true);
    await notifier.setMode(
      choice == _CatchUpChoice.auto ? CatchUpMode.auto : CatchUpMode.prompt,
    );
  }

  static const List<(String, String, IconData, _CatchUpChoice)> _options = [
    (
      '每天问我',
      '打开 App 时浮出卡片，由我决定挪不挪',
      Icons.help_outline,
      _CatchUpChoice.prompt,
    ),
    (
      '自动移到今天',
      '打开 App 时直接挪到今天，不再询问；桌面小组件也会自动跟上',
      Icons.flash_on,
      _CatchUpChoice.auto,
    ),
    (
      '不提醒',
      '遗留待办保持原日期，由我自己处理',
      Icons.notifications_off_outlined,
      _CatchUpChoice.off,
    ),
  ];
}

/// 设置面板里的三个选项。「不提醒」不属于 [CatchUpMode]
/// （模式只在开关开着时才有意义），所以单独列一档。
enum _CatchUpChoice { off, prompt, auto }

/// 开机自启开关：状态存在系统里（注册表 / LaunchAgents），每次进来重新读。
class _AutoStartTile extends StatefulWidget {
  const _AutoStartTile();

  @override
  State<_AutoStartTile> createState() => _AutoStartTileState();
}

class _AutoStartTileState extends State<_AutoStartTile> {
  bool _enabled = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final value = await DesktopShell.instance.isAutoStartEnabled();
    if (!mounted) return;
    setState(() {
      _enabled = value;
      _loading = false;
    });
  }

  Future<void> _toggle(bool value) async {
    setState(() => _enabled = value);
    final ok = await DesktopShell.instance.setAutoStart(value);
    if (!mounted) return;
    if (!ok) {
      setState(() => _enabled = !value);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('设置开机自启失败')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      secondary: const Icon(Icons.power_settings_new_outlined),
      title: const Text('开机自启'),
      subtitle: const Text('登录系统后自动在托盘运行'),
      value: _enabled,
      onChanged: _loading ? null : _toggle,
    );
  }
}

/// 「悬浮小窗」开关：打开后窗口缩成置顶小卡片，关掉恢复成大窗口。
///
/// 状态从 [DesktopShell] 读，而不是自己存一份：托盘菜单里也能切换，
/// 两边必须看到同一个状态。
class _FloatingTile extends StatelessWidget {
  const _FloatingTile();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: DesktopShell.instance.floatingMode,
      builder: (context, floating, _) => SwitchListTile(
        secondary: const Icon(Icons.picture_in_picture_alt_outlined),
        title: const Text('悬浮小窗'),
        subtitle: Text(
          floating ? '已缩小并置顶，托盘菜单里选「退出悬浮小窗」可还原' : '缩成置顶小卡片，随时看今天的待办',
        ),
        value: floating,
        onChanged: (value) => DesktopShell.instance.setFloating(value),
      ),
    );
  }
}

/// 「桌面小组件」入口：点开外观设置（颜色、透明度、字号、显示内容、弹窗配色）。
///
/// 「把小组件加到桌面」也收在那个页面里 —— 入口只有一条，用户不用猜
/// 「调外观」和「添加卡片」是不是两个地方。
class _HomeWidgetTile extends StatelessWidget {
  const _HomeWidgetTile();

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.widgets_outlined),
      title: const Text('桌面小组件'),
      subtitle: const Text('颜色、透明度、字号、显示哪些内容都可调'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const WidgetAppearancePage(),
        ),
      ),
    );
  }
}
