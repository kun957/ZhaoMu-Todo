import 'dart:io';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme.dart';
import '../../data/note_attachments.dart';
import '../../data/space_store.dart';
import 'widgets/note_source_editor.dart';
import 'widgets/note_view.dart';

const _channel = MethodChannel('cn.lighttodo.todo/widget_note');

/// 只启动桌面笔记框，不进入主界面，也不触发首页的同步、权限和更新弹窗。
Future<void> runWidgetNote() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final data = await _channel.invokeMapMethod<String, String>('read');
    final space =
        SpaceStore(await SharedPreferences.getInstance()).loadActive();
    if (data == null || space.dbName != data['database']) {
      await _channel.invokeMethod<void>('cancel');
      return;
    }
    final root = await NoteAttachments.root(subdir: space.attachmentsSubdir);
    final cache = await Directory(data['cache']!).create(recursive: true);
    runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      color: Colors.transparent,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      home: WidgetNoteDialog(
        initialText: data['text']!,
        directory: root,
        cache: cache,
        onClose: (text) => text == null
            ? _channel.invokeMethod<void>('cancel')
            : _channel
                .invokeMethod<void>('done', {'text': text, 'root': root.path}),
      ),
    ));
  } catch (_) {
    await _channel.invokeMethod<void>('cancel');
  }
}

/// 先编辑一份独立草稿，点「完成」只交回待办弹窗，保存任务时再提交图片。
class WidgetNoteDialog extends StatefulWidget {
  const WidgetNoteDialog({
    super.key,
    required this.initialText,
    required this.directory,
    required this.cache,
    required this.onClose,
  });

  final String initialText;
  final Directory directory;
  final Directory cache;
  final Future<void> Function(String?) onClose;

  @override
  State<WidgetNoteDialog> createState() => _WidgetNoteDialogState();
}

class _WidgetNoteDialogState extends State<WidgetNoteDialog> {
  late final _controller =
      MarkdownHighlightingController(text: widget.initialText);
  final _focus = FocusNode();
  late bool _editing = widget.initialText.trim().isEmpty;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_editing) _focus.requestFocus();
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _close({required bool save}) async {
    if (_busy) return;
    if (!save && _controller.text != widget.initialText) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('放弃这次笔记修改？'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('继续写')),
            TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('放弃')),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      await widget.onClose(save ? _controller.text : null);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '暂时无法保存笔记，请重试';
        });
      }
    }
  }

  Future<void> _insertImage() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final origin = await showModalBottomSheet<ImageSource>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('拍照'),
                onTap: () => Navigator.pop(context, ImageSource.camera)),
            ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('从相册选择'),
                onTap: () => Navigator.pop(context, ImageSource.gallery)),
          ]),
        ),
      );
      if (origin == null || !mounted) return;
      final image = await ImagePicker().pickImage(source: origin);
      if (image == null || !mounted) return;
      final saved = await NoteAttachments.save(widget.cache, File(image.path));
      if (!mounted) return;
      MarkdownEditing.insert(
          _controller, '\n![图片](attachments/${saved.fileName})\n');
      _focus.unfocus();
      setState(() => _editing = false);
    } catch (_) {
      if (mounted) setState(() => _error = '插入图片失败，请换一张图片重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  ImageProvider _image(String name, int width) {
    final staged = NoteAttachments.fileFor(widget.cache, name);
    final file = staged.existsSync()
        ? staged
        : NoteAttachments.fileFor(widget.directory, name);
    return ResizeImage.resizeIfNeeded(width, null, FileImage(file));
  }

  void _toggle() {
    setState(() => _editing = !_editing);
    if (_editing) {
      _focus.requestFocus();
    } else {
      _focus.unfocus();
    }
  }

  /// 预览态点勾选框：把正文里第 N 个 `[ ]` / `[x]` 翻过来。
  ///
  /// 弹窗不即存：改动落在控制器里，点「完成」时随正文一起交回。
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
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close(save: false);
      },
      child: ColoredBox(
        color: Colors.black38,
        child: SafeArea(
          child: Dialog(
            insetPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            constraints: const BoxConstraints(maxWidth: 520, maxHeight: 460),
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              Row(children: [
                IconButton(
                    tooltip: '取消',
                    onPressed: _busy ? null : () => _close(save: false),
                    icon: const Icon(Icons.close)),
                Expanded(
                    child: Text('笔记',
                        style: theme.textTheme.titleMedium, maxLines: 1)),
                if (_editing)
                  IconButton(
                      tooltip: '插入图片',
                      onPressed: _busy ? null : _insertImage,
                      icon: const Icon(Icons.add_photo_alternate_outlined)),
                TextButton(
                    onPressed: _busy ? null : _toggle,
                    child: Text(_editing ? '预览' : '编辑')),
                Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 14)),
                      onPressed: _busy ? null : () => _close(save: true),
                      child: const Text('完成'),
                    )),
              ]),
              if (_busy) const LinearProgressIndicator(minHeight: 2),
              if (_error != null)
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              const SizedBox(height: 10),
              Expanded(
                  child: SizedBox(
                      width: double.infinity,
                      child: _editing
                          ? NoteSourceEditor(
                              controller: _controller, focusNode: _focus)
                          : _controller.text.trim().isEmpty
                              ? const Center(child: Text('还没有笔记内容'))
                              : NoteView(
                                  source: _controller.text,
                                  attachmentsDir: widget.directory,
                                  imageProviderBuilder: _image,
                                   onToggleCheck: _toggleChecklist))),
              if (_editing)
                NoteFormatToolbar(
                    controller: _controller,
                    enabled: !_busy,
                    onInsertImage: _insertImage),
            ]),
          ),
        ),
      ),
    );
  }
}
