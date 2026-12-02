import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/attachment_sync.dart';
import '../../data/database.dart';
import '../../data/note_attachments.dart';
import '../tasks/task_providers.dart';

/// 回收站：删掉的待办先收在这里，随时能恢复，也可以彻底删除。
///
/// 不做「N 天后自动清理」：删掉的任务一直留着，什么时候清理由用户自己决定。
/// 误删之后过几天才想起来的情况并不少见，自动清空等于把最后一道保险撤了。
class TrashPage extends ConsumerStatefulWidget {
  const TrashPage({super.key});

  @override
  ConsumerState<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends ConsumerState<TrashPage> {
  /// 正在清空或彻底删除，期间把按钮禁掉，避免连点。
  bool _busy = false;

  Future<void> _restore(Task task) async {
    try {
      final ok = await ref.read(taskRepositoryProvider).restore(task.id);
      if (!mounted) return;
      if (ok) {
        _toast('已恢复「${task.title}」');
      } else {
        _toast('这条任务已经不在了', error: true);
      }
    } catch (error) {
      if (!mounted) return;
      _toast('恢复失败：$error', error: true);
    }
  }

  Future<void> _purge(Task task) async {
    final ok = await _confirm(
      title: '彻底删除这条任务？',
      message: '「${task.title}」将从回收站永久删除，无法再恢复。',
      confirmLabel: '彻底删除',
    );
    if (!ok || _busy) return;

    setState(() => _busy = true);
    try {
      final repository = ref.read(taskRepositoryProvider);
      // 先取附件记录，purge 会把它一起删掉；文件本身稍后再删。
      final attachments = await repository.attachmentsOf(task.id);
      await repository.purge(task.id);
      await _deleteFiles(attachments);
      await _scheduleCloudDelete(attachments);
      if (!mounted) return;
      _toast('已彻底删除');
    } catch (error) {
      if (!mounted) return;
      _toast('彻底删除失败：$error', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _empty() async {
    final ok = await _confirm(
      title: '清空回收站？',
      message: '回收站里的任务会被永久删除，无法再恢复。',
      confirmLabel: '全部删除',
    );
    if (!ok || _busy) return;

    setState(() => _busy = true);
    try {
      final repository = ref.read(taskRepositoryProvider);
      final attachments = await repository.trashAttachments();
      final count = await repository.purgeTrash();
      await _deleteFiles(attachments);
      await _scheduleCloudDelete(attachments);
      if (!mounted) return;
      _toast('已清空回收站，删除 $count 条');
    } catch (error) {
      if (!mounted) return;
      _toast('清空回收站失败：$error', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 删掉笔记里用过的图片文件。
  ///
  /// 拿不到目录或删不掉都不影响结果：数据库里的任务和附件记录已经清掉了，
  /// 残留文件只是占一点空间，不该让「彻底删除」看起来像失败了。
  Future<void> _deleteFiles(Iterable<Attachment> attachments) async {
    if (attachments.isEmpty) return;
    try {
      final dir = await ref.read(attachmentsDirProvider.future);
      await NoteAttachments.deleteFiles(
        dir,
        attachments.map((attachment) => attachment.fileName),
      );
    } catch (_) {
      // 忽略
    }
  }

  /// 登记云端延迟删除。
  ///
  /// 只用于「彻底删除 / 清空回收站」：用户已经在确认框里明确表达了「不要了」。
  /// `_collectOrphans`（正文里删掉一行引用）**不**走这里 —— 那种情况用户很可能
  /// 过两天又想加回来，云端留着那份还能在加回引用时自动拉回。
  Future<void> _scheduleCloudDelete(Iterable<Attachment> attachments) async {
    if (attachments.isEmpty) return;
    try {
      await ref.read(attachmentSyncProvider).scheduleDelete(
            attachments.map((attachment) => attachment.id),
          );
    } catch (_) {
      // 云端清理是尽力而为，失败不该让「彻底删除」看起来失败。
    }
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String confirmLabel,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return result ?? false;
  }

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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final async = ref.watch(trashTasksProvider);
    final items = async.valueOrNull ?? const <Task>[];
    final now = DateTime.now();

    return Scaffold(
      appBar: AppBar(
        title: const Text('回收站'),
        actions: [
          if (items.isNotEmpty)
            TextButton(
              onPressed: _busy ? null : _empty,
              child: const Text('清空'),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: async.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Center(child: Text('读取失败：$error')),
              data: (tasks) {
                if (tasks.isEmpty) return _emptyState(theme);
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                  children: [
                    _hint(theme),
                    const SizedBox(height: 10),
                    for (final task in tasks)
                      _TrashTile(
                        task: task,
                        now: now,
                        enabled: !_busy,
                        onRestore: () => _restore(task),
                        onPurge: () => _purge(task),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _hint(ThemeData theme) {
    final color = theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '删掉的待办会一直留在这里，不会自动清空。恢复后会回到原来的日期，'
              '笔记里的图片也还在。',
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyState(ThemeData theme) {
    final muted = theme.colorScheme.onSurfaceVariant;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.restore_from_trash_outlined, size: 48, color: muted),
          const SizedBox(height: 12),
          Text('回收站是空的', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            '左滑或从编辑面板删掉的待办会先收到这里',
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
        ],
      ),
    );
  }
}

/// 一条已删除的任务：标题、原来的日期、删除时间，右边是恢复和彻底删除。
class _TrashTile extends StatelessWidget {
  const _TrashTile({
    required this.task,
    required this.now,
    required this.enabled,
    required this.onRestore,
    required this.onPurge,
  });

  final Task task;
  final DateTime now;
  final bool enabled;
  final VoidCallback onRestore;
  final VoidCallback onPurge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '恢复',
                icon: const Icon(Icons.restore),
                onPressed: enabled ? onRestore : null,
              ),
              IconButton(
                tooltip: '彻底删除',
                icon: const Icon(Icons.delete_forever_outlined),
                onPressed: enabled ? onPurge : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  String get _subtitle {
    final due = task.dueAt;
    final dueText = due == null
        ? '无日期'
        : due.year == now.year
            ? '原定 ${due.month}月${due.day}日'
            : '原定 ${due.year}年${due.month}月${due.day}日';
    // 迁移前的旧墓碑没有 deletedAt：软删除时更新过 updatedAt，用它同样准确。
    final deletedAt = task.deletedAt ?? task.updatedAt;
    return '$dueText · 删除于 ${_ago(deletedAt, now)}';
  }

  /// 删除时间的人话版本：一周内说几天前，更久直接给日期。
  static String _ago(DateTime when, DateTime now) {
    final diff = now.difference(when);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
    if (diff.inDays < 1) return '${diff.inHours} 小时前';
    if (diff.inDays < 30) return '${diff.inDays} 天前';
    String two(int value) => value.toString().padLeft(2, '0');
    return '${when.year}-${two(when.month)}-${two(when.day)}';
  }
}
