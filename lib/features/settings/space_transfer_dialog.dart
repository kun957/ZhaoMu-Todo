import 'package:material_ui/material_ui.dart';

import '../../data/space_transfer.dart';

/// 搬家预览对话框：先让用户看清「要搬什么」，再决定搬不搬。
///
/// 登录时和设置页都用它，所以单独抽出来，避免两处文案越走越远。
///
/// 返回 [confirmed] 表示用户确认要搬，[clearSource] 是「搬完清空本机空间」
/// 的勾选结果（[allowClear] 为 false 时恒为 false）。
Future<({bool confirmed, bool clearSource})> showSpaceTransferDialog(
  BuildContext context,
  TransferPreview preview, {
  bool allowClear = true,
  String title = '把本机空间的数据搬进来？',
  String confirmLabel = '搬进来',
}) async {
  var clear = false;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setLocal) {
        final theme = Theme.of(context);
        return AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '本机空间有 ${preview.taskCount} 条任务、'
                    '${preview.sessionCount} 条专注记录、'
                    '${preview.attachmentCount} 张图片。',
                  ),
                  if (preview.existingTaskCount > 0 ||
                      preview.existingSessionCount > 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      '其中 ${preview.existingTaskCount} 条任务、'
                      '${preview.existingSessionCount} 条专注记录这里已经有了，'
                      '会按编号合并：内容一样就跳过，这里更旧才用本机的覆盖，'
                      '不会多出一份。',
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
                    ),
                  ],
                  if (preview.recentTitles.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text('最近改动：', style: theme.textTheme.bodySmall),
                    const SizedBox(height: 4),
                    for (final item in preview.recentTitles)
                      Text(
                        '· $item',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                  if (allowClear) ...[
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      value: clear,
                      onChanged: (value) =>
                          setLocal(() => clear = value ?? false),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('搬完清空本机空间'),
                      subtitle: const Text('建议勾上，避免两边各留一份'),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('先不搬'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(confirmLabel),
            ),
          ],
        );
      },
    ),
  );
  return (confirmed: confirmed == true, clearSource: clear);
}
