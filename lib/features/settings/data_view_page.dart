import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../core/task_tag.dart';
import '../../data/database.dart';
import '../../data/markdown_renderer.dart';
import '../tasks/task_providers.dart';
import 'widgets/markdown_view.dart';

/// 数据视图要读全部任务（含已完成，渲染时再按日期筛）。
final dataViewTasksProvider = StreamProvider.autoDispose<List<Task>>(
  (ref) => ref.watch(taskRepositoryProvider).watchAll(),
);

/// 数据视图要读全部专注记录（含未完成的，渲染时只统计完成的）。
final dataViewFocusProvider =
    StreamProvider.autoDispose<List<FocusSession>>((ref) {
  final db = ref.watch(databaseProvider);
  final query = db.select(db.focusSessions)
    ..where((f) => f.deleted.equals(false));
  return query.watch();
});

/// 日期快捷选项。
enum _Preset { today, week, month, all }

/// 数据视图：把任务与专注记录渲染成可读的 Markdown，按日期查看。
///
/// 和备份彻底解耦：导出/导入只处理 `.json`；这里是「给人看」的视图，
/// 可以选某一天、某段时间或全部数据，预览后复制或另存为 `.md`。
class DataViewPage extends ConsumerStatefulWidget {
  const DataViewPage({super.key});

  @override
  ConsumerState<DataViewPage> createState() => _DataViewPageState();
}

class _DataViewPageState extends ConsumerState<DataViewPage> {
  /// 范围起点（自然日）。
  late DateTime _start;

  /// 范围终点（自然日，含当天）。
  late DateTime _end;

  /// 是否展示全部数据。
  bool _all = false;

  bool _includeCompleted = true;
  bool _includeSessions = false;

  /// 当前选中的标签筛选，默认看全部标签。
  MarkdownTagFilter _tagFilter = const MarkdownTagFilter.all();

  /// 是否看 Markdown 原文（否则看渲染后的预览）。
  bool _showSource = false;

  @override
  void initState() {
    super.initState();
    final today = ref.read(todayProvider);
    _start = today;
    _end = today;
  }

  MarkdownRange get _range =>
      _all ? const MarkdownRange.all() : MarkdownRange(from: _start, to: _end);

  String get _fileName {
    String stamp(DateTime d) => '${d.year}${_two(d.month)}${_two(d.day)}';
    final String base;
    if (_all) {
      base = 'qingdan-view-all';
    } else if (isSameDay(_start, _end)) {
      base = 'qingdan-view-${stamp(_start)}';
    } else {
      base = 'qingdan-view-${stamp(_start)}-${stamp(_end)}';
    }
    if (_tagFilter.isAll) return '$base.md';
    final raw = _tagFilter.tag ?? '未分类';
    final safe = raw.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    return '$base-$safe.md';
  }

  static String _two(int v) => v.toString().padLeft(2, '0');

  /// 选中的标签已经不在数据里（比如被改名或删除）时退回「全部标签」，
  /// 免得页面筛着一份看不见的标签、列表空着还没地方取消。
  MarkdownTagFilter _effectiveFilter(List<Task> tasks) {
    if (_tagFilter.isAll || _tagFilter.isUntagged) return _tagFilter;
    final exists = tasks.any(
      (task) => !task.deleted && sameTag(task.tag, _tagFilter.tag),
    );
    return exists ? _tagFilter : const MarkdownTagFilter.all();
  }

  /// 页面里的预览不带文档大标题和「生成于」：那是给导出的 `.md` 用的，
  /// 屏幕上顶部已经有范围行，重复一遍只会把正文挤到下面。
  String _render(
    List<Task> tasks,
    List<FocusSession> sessions, {
    bool header = false,
  }) =>
      renderDataMarkdown(
        tasks,
        sessions,
        range: _range,
        tagFilter: _effectiveFilter(tasks),
        includeCompleted: _includeCompleted,
        includeSessions: _includeSessions,
        showHeader: header,
      );

  /// 按钮回调里重新取一次最新数据（build 时算出来的值可能已过期）。
  ///
  /// 复制和另存为要完整文档，所以这里带标题。
  String _currentMarkdown() => _render(
        ref.read(dataViewTasksProvider).valueOrNull ?? const <Task>[],
        ref.read(dataViewFocusProvider).valueOrNull ?? const <FocusSession>[],
        header: true,
      );

  void _selectPreset(_Preset preset) {
    final today = ref.read(todayProvider);
    final monday = startOfWeek(today);
    final monthStart = startOfMonth(today);
    setState(() {
      switch (preset) {
        case _Preset.today:
          _all = false;
          _start = today;
          _end = today;
        case _Preset.week:
          _all = false;
          _start = monday;
          _end = addDays(monday, 6);
        case _Preset.month:
          _all = false;
          _start = monthStart;
          _end = addDays(addMonths(monthStart, 1), -1);
        case _Preset.all:
          _all = true;
      }
    });
  }

  /// 按当前范围的长度前后翻一段：单日翻一天，一周翻一周，依次类推。
  void _shift(int direction) {
    if (_all) return;
    final span = daysBetween(_start, _end) + 1;
    setState(() {
      _start = addDays(_start, direction * span);
      _end = addDays(_end, direction * span);
    });
  }

  Future<void> _pickRange() async {
    final today = ref.read(todayProvider);
    final initialRange = _all
        ? DateTimeRange(start: today, end: today)
        : DateTimeRange(start: _start, end: _end);
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(today.year + 5, 12, 31),
      initialDateRange: initialRange,
      helpText: '选择展示的日期范围',
      saveText: '确定',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _all = false;
      _start = startOfDay(picked.start);
      _end = startOfDay(picked.end);
    });
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _currentMarkdown()));
    _toast('Markdown 已复制');
  }

  Future<void> _save() async {
    final content = _currentMarkdown();
    if (kIsWeb) {
      await Clipboard.setData(ClipboardData(text: content));
      _toast('网页版不支持另存为，已复制到剪贴板');
      return;
    }
    try {
      final path = await FilePicker.saveFile(
        dialogTitle: '保存 Markdown',
        fileName: _fileName,
        bytes: Uint8List.fromList(utf8.encode(content)),
      );
      if (!mounted) return;
      if (path == null) return; // 用户取消
      _toast('已保存：$path');
    } catch (_) {
      // 部分安卓机型的保存对话框不可用：退回复制，保证内容拿得走
      await Clipboard.setData(ClipboardData(text: content));
      _toast('当前设备不支持另存为，已复制到剪贴板');
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tasksAsync = ref.watch(dataViewTasksProvider);
    final focusAsync = ref.watch(dataViewFocusProvider);
    final tags = ref.watch(effectiveTagOrderProvider);
    final tasks = tasksAsync.valueOrNull ?? const <Task>[];
    final sessions = focusAsync.valueOrNull ?? const <FocusSession>[];
    final loading = tasksAsync.isLoading || focusAsync.isLoading;
    final filter = _effectiveFilter(tasks);

    return Scaffold(
      appBar: AppBar(
        title: const Text('数据视图'),
        actions: [
          IconButton(
            tooltip: '复制 Markdown',
            icon: const Icon(Icons.copy_all_outlined),
            onPressed: loading ? null : _copy,
          ),
          IconButton(
            tooltip: '保存为 .md',
            icon: const Icon(Icons.save_alt),
            onPressed: loading ? null : _save,
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _rangeHeader(theme),
                _tagRow(theme, tags, filter),
                _optionRow(),
                const Divider(height: 1),
                Expanded(
                  child: loading
                      ? const Center(child: CircularProgressIndicator())
                      : _showSource
                          // 原文就是复制 / 另存为的那份，带文档标题
                          ? _sourceView(
                              _render(tasks, sessions, header: true),
                              theme,
                            )
                          : _previewView(_render(tasks, sessions)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _rangeHeader(ThemeData theme) {
    final today = ref.watch(todayProvider);
    final weekStart = startOfWeek(today);
    final monthStart = startOfMonth(today);
    final isToday = !_all && isSameDay(_start, today) && isSameDay(_end, today);
    final isWeek = !_all &&
        isSameDay(_start, weekStart) &&
        isSameDay(_end, addDays(weekStart, 6));
    final isMonth = !_all &&
        isSameDay(_start, monthStart) &&
        isSameDay(_end, addDays(addMonths(monthStart, 1), -1));

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
      child: Column(
        children: [
          Row(
            children: [
              _shiftButton(
                icon: Icons.chevron_left,
                tooltip: '上一段',
                onPressed: _all ? null : () => _shift(-1),
              ),
              Expanded(
                // 日期标题本身就是「选日期」入口：再单放一个按钮纯属重复，
                // 还把顶部撑出一整行。点标题出系统日期范围选择器。
                child: InkWell(
                  onTap: _pickRange,
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _range.label,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                        Text(
                          _all ? '全部任务与专注记录' : '点按选择日期范围',
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontSize: 11,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              _shiftButton(
                icon: Icons.chevron_right,
                tooltip: '下一段',
                onPressed: _all ? null : () => _shift(1),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _presetChip('今天', isToday, () => _selectPreset(_Preset.today)),
              _presetChip('本周', isWeek, () => _selectPreset(_Preset.week)),
              _presetChip('本月', isMonth, () => _selectPreset(_Preset.month)),
              _presetChip('全部', _all, () => _selectPreset(_Preset.all)),
            ],
          ),
        ],
      ),
    );
  }

  /// 左右翻段按钮：默认 48×48，两行日期文字的高度全被它顶着，
  /// 收成 32×32 才跟旁边的标题配得上。
  Widget _shiftButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
  }) {
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      iconSize: 20,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      icon: Icon(icon),
    );
  }

  Widget _presetChip(String label, bool selected, VoidCallback onTap) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      labelPadding: const EdgeInsets.symmetric(horizontal: 8),
    );
  }

  /// 标签筛选条：全部标签 / 各标签 / 未分类，和列表的标签顺序一致。
  Widget _tagRow(
    ThemeData theme,
    List<String> tags,
    MarkdownTagFilter filter,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Icon(
              Icons.sell_outlined,
              size: 15,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _tagChip(
                    '全部标签',
                    filter.isAll,
                    const MarkdownTagFilter.all(),
                  ),
                  for (final tag in tags)
                    _tagChip(
                      tag,
                      !filter.isAll &&
                          !filter.isUntagged &&
                          sameTag(filter.tag, tag),
                      MarkdownTagFilter.tag(tag),
                    ),
                  _tagChip(
                    '未分类',
                    filter.isUntagged,
                    const MarkdownTagFilter.untagged(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tagChip(String label, bool selected, MarkdownTagFilter filter) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => setState(() => _tagFilter = filter),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        labelPadding: const EdgeInsets.symmetric(horizontal: 6),
      ),
    );
  }

  Widget _optionRow() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 8, 2),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            FilterChip(
              label: const Text('已完成'),
              selected: _includeCompleted,
              onSelected: (value) {
                setState(() => _includeCompleted = value);
              },
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            const SizedBox(width: 6),
            FilterChip(
              label: const Text('专注明细'),
              selected: _includeSessions,
              onSelected: (value) {
                setState(() => _includeSessions = value);
              },
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            const SizedBox(width: 2),
            TextButton.icon(
              onPressed: () => setState(() => _showSource = !_showSource),
              icon: Icon(
                _showSource ? Icons.article_outlined : Icons.code,
                size: 16,
              ),
              label: Text(_showSource ? '预览' : '原文'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _previewView(String markdown) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: MarkdownView(markdown: markdown),
    );
  }

  Widget _sourceView(String markdown, ThemeData theme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      child: SelectableText(
        markdown,
        style: theme.textTheme.bodySmall?.copyWith(
          fontFamily: 'monospace',
          height: 1.5,
          fontSize: 12,
        ),
      ),
    );
  }
}
