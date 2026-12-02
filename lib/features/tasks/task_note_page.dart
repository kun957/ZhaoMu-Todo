import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../core/recurrence_rule.dart';
import '../../core/theme.dart';
import '../../data/attachment_sync.dart';
import '../../data/database.dart';
import '../../data/note_attachments.dart';
import 'task_providers.dart';
import 'widgets/note_source_editor.dart';
import 'widgets/note_view.dart';

/// 一条待办的「笔记」页。
///
/// 和弹层里的「备注」是两个东西：备注是纯文本的一句话补充，这里是可以写长、
/// 能带格式和图片的 Markdown 文档。
///
/// 默认是**预览态**（读为主），点铅笔才进编辑态。编辑态每次改动停顿
/// 900ms 自动存一次，退出（返回）时再确保存一次，不需要手动点保存。
class TaskNotePage extends ConsumerStatefulWidget {
  const TaskNotePage({
    super.key,
    required this.taskId,
    required this.initialTitle,
    required this.initialMarkdown,
    this.imageProviderBuilder,
  });

  final String taskId;

  /// 任务标题会变（用户在弹层里改过），进来时先用这个顶着，
  /// 之后由 [taskByIdProvider] 推最新值。
  final String initialTitle;

  /// 进来时的笔记内容。之后以编辑区里的为准，不再被 provider 覆盖。
  final String initialMarkdown;

  /// 透传给 [NoteView] 的图片 provider 钩子，测试用。产品里保持 null。
  final ImageProvider Function(String fileName, int cacheWidth)?
      imageProviderBuilder;

  @override
  ConsumerState<TaskNotePage> createState() => _TaskNotePageState();
}

/// 插图时的来源：手机上是拍照或相册，桌面端直接选文件。
enum _ImageOrigin { camera, gallery, file }

class _TaskNotePageState extends ConsumerState<TaskNotePage> {
  late final MarkdownHighlightingController _controller =
      MarkdownHighlightingController(text: widget.initialMarkdown);
  final FocusNode _focus = FocusNode();

  /// 当前是否在编辑态。默认 false：进来先看。
  bool _editing = false;

  /// 有没有还没落库的改动。
  bool _dirty = false;

  /// 正在压缩/写盘图片，期间禁用重复插入。
  bool _busy = false;

  Directory? _attachmentsDir;

  /// 图片文件的版本号，变化时让 [NoteView] 重建 Image。
  ///
  /// 文件「先不存在、后下载完成」时，只调 setState 是不够的：FileImage 的
  /// `==` 只比 path 和 scale，Image 会认为 provider 没变而不重新读盘。
  int _revision = 0;

  /// 正在从云端取回的文件名。
  ///
  /// 传给 [NoteView] 区分「图还在路上」和「图真的没了」——两者都表现为
  /// 本地文件不存在，但给用户看的话术必须不一样。
  Set<String> _pendingImages = <String>{};

  Timer? _debounce;

  /// 上一次写进数据库的内容，用来判断「真的变了没有」。
  late String _saved = widget.initialMarkdown;

  /// 保存串行化：防止两次保存并发写同一条记录。
  Future<void> _saveChain = Future<void>.value();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    _loadAttachmentsDir();
    _recoverLostImage();
    _pullMissingImages();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.removeListener(_onChanged);
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _loadAttachmentsDir() async {
    final dir = await ref.read(attachmentsDirProvider.future);
    if (mounted) setState(() => _attachmentsDir = dir);
  }

  /// 打开笔记时，把正文引用着、但本机还没有的图拉下来。
  ///
  /// 每张落地就 +1 版本号，让 [NoteView] 重建对应的 Image，图片逐张出现。
  /// 下载中的先记进 [_pendingImages]：页面据此显示「正在取回图片…」，
  /// 而不是一上来就报「图片缺失」。失败静默：拿不到就显示占位，不该影响读文字。
  Future<void> _pullMissingImages() async {
    final AttachmentSync sync;
    try {
      sync = ref.read(attachmentSyncProvider);
    } catch (_) {
      // 拿不到同步配置（测试环境没有 SharedPreferences）时直接跳过：
      // 图片同步是增强功能，缺了它笔记页照常工作。
      return;
    }

    final Directory dir;
    try {
      dir = await ref.read(attachmentsDirProvider.future);
    } catch (_) {
      return;
    }
    if (!mounted) return;

    final missing = <String>{};
    for (final name in NoteAttachments.referencedFiles(_controller.text)) {
      final file = File('${dir.path}/$name');
      if (!await file.exists() || await file.length() == 0) missing.add(name);
    }
    if (!mounted) return;

    setState(() => _attachmentsDir = dir);
    if (missing.isEmpty) return;
    setState(() => _pendingImages = missing);

    try {
      final failed = await sync.ensureLocalAll(
        _controller.text,
        onProgress: (name) {
          if (!mounted) return;
          setState(() {
            _pendingImages.remove(name);
            _revision++;
          });
        },
      );
      if (!mounted) return;
      // 没取到的从「下载中」摘掉：它们改由 Image 的 errorBuilder 显示缺失，
      // 免得永远停在「正在取回」上转圈。
      if (failed.isNotEmpty) {
        setState(() => _pendingImages.removeAll(failed));
      }
    } catch (_) {
      if (mounted) setState(() => _pendingImages.clear());
    }
  }

  /// 触发一轮后台上传。失败不打扰用户，队列里留着下次重试。
  void _kickUpload() {
    final AttachmentSync sync;
    try {
      sync = ref.read(attachmentSyncProvider);
    } catch (_) {
      return;
    }
    unawaited(() async {
      try {
        await sync.drain();
      } catch (_) {
        // 认证/网络问题由队列退避处理。
      }
    }());
  }

  void _onChanged() {
    if (!_editing) return;
    final dirty = _controller.text.trim() != _saved.trim();
    if (dirty != _dirty) setState(() => _dirty = dirty);
    _debounce?.cancel();
    if (dirty) {
      _debounce = Timer(const Duration(milliseconds: 900), _queueSave);
    }
  }

  void _queueSave() {
    _saveChain = _saveChain.then((_) => _save());
  }

  Future<void> _save() async {
    final text = _controller.text;
    if (text.trim() == _saved.trim()) return;
    _saved = text;
    await ref.read(taskRepositoryProvider).saveNoteMarkdown(widget.taskId, text);
    await _collectOrphans(text);
    if (mounted && _dirty) setState(() => _dirty = false);
  }

  /// 把笔记里已经不再引用的图片清掉。
  ///
  /// 差集算的是「这条任务登记过的附件」和「正文里还写着的引用」：
  /// 用户在编辑器里把 `![](attachments/x.jpg)` 删掉之后，图片文件和记录
  /// 都不该继续留着。找不到目录就跳过，下次保存还会再试。
  Future<void> _collectOrphans(String markdown) async {
    final dir = _attachmentsDir;
    if (dir == null) return;
    final referenced = NoteAttachments.referencedFiles(markdown);
    final all = await ref.read(taskRepositoryProvider).attachmentsOf(widget.taskId);
    final dead = [
      for (final a in all)
        if (!referenced.contains(a.fileName)) a,
    ];
    if (dead.isEmpty) return;
    await NoteAttachments.deleteFiles(dir, dead.map((a) => a.fileName));
    await ref
        .read(taskRepositoryProvider)
        .removeAttachments(dead.map((a) => a.id));
  }

  Future<void> _toggleEditing() async {
    if (_editing) {
      // 回预览：先把没存的存了，否则预览里看到的还是旧的
      await _save();
      if (!mounted) return;
      setState(() => _editing = false);
      _focus.unfocus();
    } else {
      setState(() => _editing = true);
    }
  }

  /// 点「插入图片」：手机先问拍照还是从相册选，桌面端直接开文件选择器。
  Future<void> _insertImage() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final origin = Platform.isAndroid || Platform.isIOS
          ? await _askImageOrigin()
          : _ImageOrigin.file;
      if (origin == null) return;

      final path = await _pickImagePath(origin);
      if (path == null) return;
      await _insertFromPath(path);
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('插入图片失败：$error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 拍照 / 相册二选一。取消返回 null。
  Future<_ImageOrigin?> _askImageOrigin() {
    return showModalBottomSheet<_ImageOrigin>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('拍照'),
              subtitle: const Text('打开相机拍一张，直接插进笔记'),
              onTap: () => Navigator.of(sheetContext).pop(_ImageOrigin.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('从相册选择'),
              subtitle: const Text('选一张已经存在的照片'),
              onTap: () =>
                  Navigator.of(sheetContext).pop(_ImageOrigin.gallery),
            ),
          ],
        ),
      ),
    );
  }

  /// 按来源拿原始文件路径。用户在系统界面里取消时返回 null。
  Future<String?> _pickImagePath(_ImageOrigin origin) async {
    if (origin == _ImageOrigin.file) {
      final picked = await FilePicker.pickFiles(
        dialogTitle: '插入图片',
        type: FileType.image,
        allowMultiple: false,
        withData: false,
      );
      return picked?.files.single.path;
    }
    final picked = await ImagePicker().pickImage(
      source: origin == _ImageOrigin.camera
          ? ImageSource.camera
          : ImageSource.gallery,
    );
    return picked?.path;
  }

  /// 压缩、落盘、登记附件，再把 Markdown 引用插到光标处。
  Future<void> _insertFromPath(String path) async {
    if (!mounted) return;
    final dir = await ref.read(attachmentsDirProvider.future);
    final saved = await NoteAttachments.save(dir, File(path));
    if (!mounted) return;

    await ref.read(taskRepositoryProvider).addAttachment(
          id: saved.id,
          taskId: widget.taskId,
          fileName: saved.fileName,
          byteSize: saved.byteSize,
          width: saved.width,
          height: saved.height,
        );

    MarkdownEditing.insert(
      _controller,
      '\n![图片](attachments/${saved.fileName})\n',
    );
    if (mounted) setState(() => _attachmentsDir = dir);

    // 云同步：图落盘就入队，不等用户保存正文 —— 用户改完又取消时，
    // 图也已经安全地在云上了（多一个无害的孤儿对象，比丢图好）。
    try {
      await ref.read(attachmentSyncProvider).enqueue(
            id: saved.id,
            fileName: saved.fileName,
            byteSize: saved.byteSize,
          );
      _kickUpload();
    } catch (_) {
      // 入队失败不影响插图本身，下次会经由重试补上。
    }
    _queueSave();
  }

  /// Android 拍照时系统可能因为内存紧张把 App 杀掉。回到前台后
  /// image_picker 会把照片留在这里，不取回来用户就白拍一张。
  Future<void> _recoverLostImage() async {
    if (!Platform.isAndroid) return;
    try {
      final lost = await ImagePicker().retrieveLostData();
      final file = lost.file;
      if (lost.isEmpty || file == null) return;
      await _insertFromPath(file.path);
    } catch (_) {
      // 取不回来就算了，不能影响正常写笔记
    }
  }

  void _openImage(String fileName) {
    final dir = _attachmentsDir;
    if (dir == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ImageViewerPage(
          file: NoteAttachments.fileFor(dir, fileName),
          caption: fileName,
        ),
      ),
    );
  }

  Future<void> _handleBack() async {
    await _save();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final task = ref.watch(taskByIdProvider(widget.taskId)).valueOrNull;
    final title = task?.title ?? widget.initialTitle;
    final text = _controller.text;
    final hasContent = text.trim().isNotEmpty;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _handleBack();
      },
      child: Scaffold(
        appBar: AppBar(
          elevation: 0,
          scrolledUnderElevation: 0,
          backgroundColor: Colors.transparent,
          leading: IconButton(
            onPressed: _handleBack,
            icon: const Icon(Icons.arrow_back),
            tooltip: '返回',
          ),
          title: const Text('笔记'),
          actions: [
            if (_dirty)
              Padding(
                padding: const EdgeInsets.only(right: 2),
                child: Center(
                  child: Text(
                    '未保存',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            IconButton(
              onPressed: _toggleEditing,
              icon: Icon(
                _editing ? Icons.visibility_outlined : Icons.edit_outlined,
              ),
              tooltip: _editing ? '预览' : '编辑',
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 12),
                  _MetaChips(task: task),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: _editing
                  ? NoteSourceEditor(
                      controller: _controller,
                      focusNode: _focus,
                    )
                  : hasContent
                      ? NoteView(
                          source: text,
                          attachmentsDir: _attachmentsDir,
                          onTapImage: _openImage,
                          imageProviderBuilder: widget.imageProviderBuilder,
                          revision: _revision,
                          pendingImages: _pendingImages,
                        )
                      : _EmptyNote(onStartWriting: _toggleEditing),
            ),
            if (_editing)
              NoteFormatToolbar(
                controller: _controller,
                onInsertImage: _busy ? null : _insertImage,
                enabled: !_busy,
              ),
          ],
        ),
      ),
    );
  }
}

/// 标题下面那排只读胶囊：日期、优先级、重复。
///
/// 笔记页不改这些属性（改回弹层），所以只显示、不响应点击，
/// 免得用户以为点了能改。
class _MetaChips extends StatelessWidget {
  const _MetaChips({required this.task});

  final Task? task;

  @override
  Widget build(BuildContext context) {
    final t = task;
    if (t == null) return const SizedBox.shrink();

    final today = DateTime.now();
    final recurrence = RecurrenceRule.parse(t.recurrence);

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (t.dueAt != null)
          _Chip(
            icon: Icons.event_available_outlined,
            label: dueLabel(t.dueAt, today),
          ),
        _Chip(
          dot: priorityColor(t.priority),
          label: switch (t.priority) {
            2 => '高优先级',
            0 => '低优先级',
            _ => '中优先级',
          },
        ),
        if (recurrence.isRepeating)
          _Chip(icon: Icons.repeat, label: recurrence.label),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, this.icon, this.dot});

  final String label;
  final IconData? icon;
  final Color? dot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot != null)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
            ),
          if (icon != null)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Icon(icon, size: 14, color: scheme.onSurface),
            ),
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12,
              color: scheme.onSurface,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// 还没写笔记时的空状态。
class _EmptyNote extends StatelessWidget {
  const _EmptyNote({required this.onStartWriting});

  final VoidCallback onStartWriting;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.description_outlined,
              size: 44,
              color: scheme.outlineVariant,
            ),
            const SizedBox(height: 14),
            Text(
              '这条还没有笔记',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '可以写长一点，支持格式和图片',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 18),
            FilledButton.tonalIcon(
              onPressed: onStartWriting,
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('写点什么'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 点开图片后的全屏查看。
class _ImageViewerPage extends StatelessWidget {
  const _ImageViewerPage({required this.file, required this.caption});

  final File file;
  final String caption;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          caption,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w400),
        ),
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 1,
          maxScale: 4,
          child: Image.file(
            file,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const Text(
              '图片已不在',
              style: TextStyle(color: Colors.white70),
            ),
          ),
        ),
      ),
    );
  }
}
