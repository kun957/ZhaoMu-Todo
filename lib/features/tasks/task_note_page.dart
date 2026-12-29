import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/day.dart';
import '../../core/recurrence_rule.dart';
import '../../core/theme.dart';
import '../../data/attachment_sync.dart';
import '../../data/database.dart';
import '../../data/markdown_renderer.dart';
import '../../data/note_attachments.dart';
import '../../data/note_pdf.dart';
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

/// 笔记页「更多」菜单里的导出方式。
enum _NoteExportAction { copy, saveFile, pdf }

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

  /// 正在生成 PDF（首次要解析字体，可能等一会儿），期间禁用重复导出。
  bool _exportingPdf = false;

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

  /// 预览态与编辑态各自的滚动控制器。
  ///
  /// 两个视图切换时整棵子树会被替换，各自新建的滚动位置都从 0 开始。
  /// 切换前记下当前 offset、切完在新视图上恢复，免得每次都要从头翻。
  final ScrollController _previewScroll = ScrollController();
  final ScrollController _editorScroll = ScrollController();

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
    _previewScroll.dispose();
    _editorScroll.dispose();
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
    // 先记下当前视图滚到哪了：切换后新旧视图是两棵子树，位置不会自己过去。
    final current = _editing ? _editorScroll : _previewScroll;
    final offset = current.hasClients ? current.offset : 0.0;

    if (_editing) {
      // 回预览：先把没存的存了，否则预览里看到的还是旧的
      await _save();
      if (!mounted) return;
      _focus.unfocus();
      setState(() => _editing = false);
      _restoreScroll(_previewScroll, offset);
    } else {
      setState(() => _editing = true);
      _restoreScroll(_editorScroll, offset);
    }
  }

  /// 预览态点勾选框：把正文里第 N 个 `[ ]` / `[x]` 翻过来，立即保存。
  ///
  /// 预览态下 [_onChanged] 会忽略程序性的文本改动（它只认用户敲的字），
  /// 所以这里自己置脏、自己入队保存，不然勾完一退页面就丢了。
  void _toggleChecklist(int occurrence) {
    final updated =
        MarkdownEditing.toggleChecklist(_controller.text, occurrence);
    if (updated == null) return;
    final value = _controller.value;
    _controller.value = value.copyWith(
      text: updated,
      selection: TextSelection.collapsed(
        offset: (value.selection.isValid ? value.selection.start : 0)
            .clamp(0, updated.length),
      ),
      composing: TextRange.empty,
    );
    setState(() => _dirty = true);
    _queueSave();
  }

  /// 等新视图完成布局后，把滚动位置挪回切换前的 offset。
  ///
  /// 首帧的 `maxScrollExtent` 可能还是 0（文本和图片刚进布局），所以先等几帧
  /// 再试；目标超过内容长度时贴到底部，而不是让位置校正动画把界面抖一下。
  void _restoreScroll(ScrollController controller, double offset) {
    if (offset <= 0) return;
    var attempts = 0;

    void attempt(Duration _) {
      if (!mounted) return;
      attempts++;
      final position = controller.hasClients ? controller.position : null;
      if (position == null || position.maxScrollExtent <= 0) {
        if (attempts < 5) {
          WidgetsBinding.instance.addPostFrameCallback(attempt);
          // addPostFrameCallback 不会自己排下一帧，手动排一次，否则内容
          // 晚一帧才撑开时这个重试就永远等在那里。
          WidgetsBinding.instance.scheduleFrame();
        }
        return;
      }
      controller.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
    }

    WidgetsBinding.instance.addPostFrameCallback(attempt);
  }

  // ---- 导出 ----

  /// 当前编辑区里的笔记（含还没落库的改动）拼成导出用的 Markdown。
  String _exportMarkdown() {
    final task = ref.read(taskByIdProvider(widget.taskId)).valueOrNull;
    final body = _controller.text;
    if (task == null) {
      // 任务流还没送到：至少把标题和正文带出去，别让导出按钮点了没反应
      final title = widget.initialTitle.trim();
      final trimmed = body.trim();
      if (trimmed.isEmpty) return '';
      return title.isEmpty ? '$trimmed\n' : '# $title\n\n$trimmed\n';
    }
    return renderTaskNoteMarkdown(task, markdown: body);
  }

  /// 文件名：`<标题>-<yyyymmdd>.<扩展名>`。
  ///
  /// 标题来自用户输入，得先去掉 `\ / : * ? " < > |` 这类在 Windows 上非法
  /// 的字符，再截断，否则另存为对话框会直接失败。
  String _exportFileName({String extension = 'md'}) {
    final title = ref.read(taskByIdProvider(widget.taskId)).valueOrNull?.title ??
        widget.initialTitle;
    final cleaned = title
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final base = cleaned.isEmpty
        ? '笔记'
        : (cleaned.length > 40 ? cleaned.substring(0, 40) : cleaned);
    final today = DateTime.now();
    final stamp = '${today.year}${_two(today.month)}${_two(today.day)}';
    return '$base-$stamp.$extension';
  }

  static String _two(int value) => value.toString().padLeft(2, '0');

  /// 复制 Markdown 到剪贴板。
  Future<void> _copyNote() async {
    final content = _exportMarkdown();
    if (content.trim().isEmpty) {
      _toast('还没有可导出的内容');
      return;
    }
    await Clipboard.setData(ClipboardData(text: content));
    _toast('Markdown 已复制到剪贴板');
  }

  /// 另存为 `.md`。网页版和个别不支持保存对话框的机型退回复制。
  Future<void> _saveNoteFile() async {
    final content = _exportMarkdown();
    if (content.trim().isEmpty) {
      _toast('还没有可导出的内容');
      return;
    }
    if (kIsWeb) {
      await Clipboard.setData(ClipboardData(text: content));
      _toast('网页版不支持另存为，已复制到剪贴板');
      return;
    }
    try {
      final path = await FilePicker.saveFile(
        dialogTitle: '导出笔记',
        fileName: _exportFileName(),
        allowedExtensions: const ['md'],
        bytes: Uint8List.fromList(utf8.encode(content)),
      );
      if (!mounted || path == null) return; // 用户取消
      _toast(
        NoteAttachments.referencedFiles(_controller.text).isNotEmpty
            ? '已导出：$path（笔记里的图片不会一起导出）'
            : '已导出：$path',
      );
    } catch (_) {
      // 部分安卓机型的保存对话框不可用：退回复制，保证内容拿得走
      await Clipboard.setData(ClipboardData(text: content));
      _toast('当前设备不支持另存为，已复制到剪贴板');
    }
  }

  /// 另存为 PDF。App 内直接排版，笔记里的图片也会嵌进去。
  ///
  /// 首次导出要解析两份中文字体（各 7MB 左右），会有一两秒等待，所以先弹
  /// 一条「正在生成」的提示，避免用户以为按钮没反应。
  Future<void> _saveNotePdf() async {
    if (_exportingPdf) return;
    final task = ref.read(taskByIdProvider(widget.taskId)).valueOrNull;
    if (task == null) {
      _toast('任务还没加载好，稍等一下再试');
      return;
    }
    final body = _controller.text;
    if (body.trim().isEmpty) {
      _toast('还没有可导出的内容');
      return;
    }

    setState(() => _exportingPdf = true);
    _toast('正在生成 PDF…');
    try {
      // 图片目录可能还没加载完（刚进页面就点导出），先等一下；
      // 拿不到也只影响图片，文字照常导出。
      Directory? dir = _attachmentsDir;
      if (dir == null) {
        try {
          dir = await ref.read(attachmentsDirProvider.future);
        } catch (_) {
          // 忽略：下面的渲染会把图片显示成占位
        }
      }

      final bytes = await buildNotePdf(task, markdown: body, attachmentsDir: dir);
      if (!mounted) return;
      final path = await FilePicker.saveFile(
        dialogTitle: '导出 PDF',
        fileName: _exportFileName(extension: 'pdf'),
        allowedExtensions: const ['pdf'],
        bytes: bytes,
      );
      if (!mounted) return;
      if (path != null) _toast('已导出：$path');
    } catch (error) {
      if (mounted) _toast('导出 PDF 失败：$error');
    } finally {
      if (mounted) setState(() => _exportingPdf = false);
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
            PopupMenuButton<_NoteExportAction>(
              tooltip: '导出',
              icon: const Icon(Icons.more_vert),
              onSelected: (action) {
                switch (action) {
                  case _NoteExportAction.copy:
                    _copyNote();
                  case _NoteExportAction.saveFile:
                    _saveNoteFile();
                  case _NoteExportAction.pdf:
                    _saveNotePdf();
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: _NoteExportAction.copy,
                  enabled: hasContent,
                  child: _ExportMenuRow(
                    icon: Icons.copy_all_outlined,
                    label: '复制 Markdown',
                    enabled: hasContent,
                  ),
                ),
                PopupMenuItem(
                  value: _NoteExportAction.saveFile,
                  enabled: hasContent,
                  child: _ExportMenuRow(
                    icon: Icons.save_alt,
                    label: '导出为 .md 文件',
                    enabled: hasContent,
                  ),
                ),
                PopupMenuItem(
                  value: _NoteExportAction.pdf,
                  enabled: hasContent && !_exportingPdf,
                  child: _ExportMenuRow(
                    icon: Icons.picture_as_pdf_outlined,
                    label: _exportingPdf ? '正在生成 PDF…' : '导出为 PDF',
                    enabled: hasContent && !_exportingPdf,
                  ),
                ),
              ],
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
                      scrollController: _editorScroll,
                    )
                  : hasContent
                      ? NoteView(
                          source: text,
                          attachmentsDir: _attachmentsDir,
                          scrollController: _previewScroll,
                          onTapImage: _openImage,
                          imageProviderBuilder: widget.imageProviderBuilder,
                          revision: _revision,
                          pendingImages: _pendingImages,
                          onToggleCheck: _toggleChecklist,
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

/// 笔记页「更多」菜单里的一行：图标 + 文字。
///
/// 直接塞 `ListTile` 会带上自己的内边距和水波纹，在弹出菜单里显得比系统菜单
/// 重一层；这里只画图标和字。`PopupMenuItem` 禁用时不会自动把自定义内容
/// 变灰，所以 [enabled] 要显式传进来。
class _ExportMenuRow extends StatelessWidget {
  const _ExportMenuRow({
    required this.icon,
    required this.label,
    required this.enabled,
  });

  final IconData icon;
  final String label;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = enabled
        ? scheme.onSurfaceVariant
        : scheme.onSurfaceVariant.withValues(alpha: 0.4);
    return Row(
      children: [
        Icon(icon, size: 19, color: color),
        const SizedBox(width: 12),
        Text(
          label,
          style: enabled
              ? null
              : theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurface.withValues(alpha: 0.38),
                ),
        ),
      ],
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
