import 'database.dart';
import 'note_attachments.dart';
import 'space.dart';

/// 搬家前的预览：让用户先看清「要搬什么」再动手。
class TransferPreview {
  const TransferPreview({
    required this.source,
    required this.taskCount,
    required this.sessionCount,
    required this.existingTaskCount,
    required this.existingSessionCount,
    required this.attachmentCount,
    required this.recentTitles,
  });

  final Space source;

  final int taskCount;
  final int sessionCount;

  /// 目标空间里已经有同编号的记录数（会走「取较新」而不是新增）。
  final int existingTaskCount;
  final int existingSessionCount;

  /// 正文引用到、并且文件确实存在的图片数。
  final int attachmentCount;

  /// 最近改动的若干条标题，用来让用户一眼认出「这是不是我的数据」。
  final List<String> recentTitles;

  bool get hasSourceData => taskCount > 0 || sessionCount > 0;
}

/// 搬家的结果，用来拼一句人话。
class TransferResult {
  const TransferResult({
    this.addedTasks = 0,
    this.updatedTasks = 0,
    this.skippedTasks = 0,
    this.addedSessions = 0,
    this.updatedSessions = 0,
    this.skippedSessions = 0,
    this.copiedImages = 0,
  });

  final int addedTasks;
  final int updatedTasks;
  final int skippedTasks;
  final int addedSessions;
  final int updatedSessions;
  final int skippedSessions;
  final int copiedImages;

  String describe() {
    final parts = <String>[
      if (addedTasks > 0) '新增 $addedTasks 条任务',
      if (updatedTasks > 0) '更新 $updatedTasks 条任务',
      if (skippedTasks > 0) '跳过 $skippedTasks 条已存在的任务',
      if (addedSessions > 0) '新增 $addedSessions 条专注记录',
      if (updatedSessions > 0) '更新 $updatedSessions 条专注记录',
      if (skippedSessions > 0) '跳过 $skippedSessions 条已存在的专注记录',
      if (copiedImages > 0) '复制 $copiedImages 张笔记图片',
    ];
    if (parts.isEmpty) return '没有需要搬的数据';
    return '已搬进来：${parts.join('，')}';
  }
}

/// 把一个空间的数据并进另一个空间。
///
/// 现在只用于「本机空间 → 账号空间」：登录后用户可以在设置页把本机记的
/// 任务一次性搬进当前账号。
///
/// **去重靠 id**：每条任务/专注记录从创建那一刻就带着 UUID，复制、导出、
/// 同步都跟着走。所以「同一条记录」在两边 id 相同，这里按 id 判断：
/// * 目标没有 → 新增；
/// * 目标有、本机这份更新 → 用本机的覆盖；
/// * 目标有、且不比本机旧 → 跳过。
///
/// 也就是说「本机和账号内容一致」时不会翻倍：同 id 的只会留一份。
/// 只有「手打了两条一模一样但 id 不同」的任务才会真的变成两条，
/// 那种情况任何自动去重都不敢替用户删。
class SpaceTransfer {
  SpaceTransfer({
    required this.source,
    required this.sourceDb,
    required this.target,
    required this.targetDb,
  });

  final Space source;
  final AppDatabase sourceDb;
  final Space target;
  final AppDatabase targetDb;

  Future<TransferPreview> preview() async {
    final tasks = await sourceDb.select(sourceDb.tasks).get();
    final sessions = await sourceDb.select(sourceDb.focusSessions).get();
    final targetTaskIds = <String>{
      for (final row in await targetDb.select(targetDb.tasks).get()) row.id,
    };
    final targetSessionIds = <String>{
      for (final row in await targetDb.select(targetDb.focusSessions).get())
        row.id,
    };

    final referenced = <String>{
      for (final task in tasks)
        ...NoteAttachments.referencedFiles(task.noteMarkdown ?? ''),
    };
    var images = 0;
    if (referenced.isNotEmpty) {
      final dir = await NoteAttachments.root(subdir: source.attachmentsSubdir);
      for (final name in referenced) {
        if (await NoteAttachments.fileFor(dir, name).exists()) images++;
      }
    }

    final recent = <Task>[...tasks]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    return TransferPreview(
      source: source,
      taskCount: tasks.length,
      sessionCount: sessions.length,
      existingTaskCount:
          tasks.where((task) => targetTaskIds.contains(task.id)).length,
      existingSessionCount:
          sessions.where((session) => targetSessionIds.contains(session.id)).length,
      attachmentCount: images,
      recentTitles: <String>[
        for (final task in recent.take(10)) _describeTask(task),
      ],
    );
  }

  /// 执行搬家。[clearSource] 为 true 时把源空间的数据清空（只清业务数据）。
  Future<TransferResult> run({bool clearSource = false}) async {
    final tasks = await sourceDb.select(sourceDb.tasks).get();
    final sessions = await sourceDb.select(sourceDb.focusSessions).get();

    var addedTasks = 0;
    var updatedTasks = 0;
    var skippedTasks = 0;
    var addedSessions = 0;
    var updatedSessions = 0;
    var skippedSessions = 0;

    await targetDb.transaction(() async {
      for (final task in tasks) {
        final existing = await (targetDb.select(targetDb.tasks)
              ..where((row) => row.id.equals(task.id)))
            .getSingleOrNull();
        if (existing == null) {
          await targetDb.into(targetDb.tasks).insert(task);
          addedTasks++;
        } else if (task.updatedAt.isAfter(existing.updatedAt)) {
          await targetDb.update(targetDb.tasks).replace(task);
          updatedTasks++;
        } else {
          skippedTasks++;
        }
      }
      for (final session in sessions) {
        final existing = await (targetDb.select(targetDb.focusSessions)
              ..where((row) => row.id.equals(session.id)))
            .getSingleOrNull();
        if (existing == null) {
          await targetDb.into(targetDb.focusSessions).insert(session);
          addedSessions++;
        } else if (session.updatedAt.isAfter(existing.updatedAt)) {
          await targetDb.update(targetDb.focusSessions).replace(session);
          updatedSessions++;
        } else {
          skippedSessions++;
        }
      }
    });

    final copiedImages = await _copyAttachments(tasks);

    if (clearSource) {
      await sourceDb.transaction(() async {
        await sourceDb.delete(sourceDb.tasks).go();
        await sourceDb.delete(sourceDb.focusSessions).go();
        await sourceDb.delete(sourceDb.attachments).go();
      });
    }

    return TransferResult(
      addedTasks: addedTasks,
      updatedTasks: updatedTasks,
      skippedTasks: skippedTasks,
      addedSessions: addedSessions,
      updatedSessions: updatedSessions,
      skippedSessions: skippedSessions,
      copiedImages: copiedImages,
    );
  }

  /// 把正文引用到的图片复制到目标空间的私有目录，并补登记附件表。
  ///
  /// 同名（UUID 唯一）已存在就跳过，所以重复搬家不会越拷越多。
  Future<int> _copyAttachments(List<Task> tasks) async {
    final referenced = <String>{
      for (final task in tasks)
        ...NoteAttachments.referencedFiles(task.noteMarkdown ?? ''),
    };
    if (referenced.isEmpty) return 0;

    final from = await NoteAttachments.root(subdir: source.attachmentsSubdir);
    final to = await NoteAttachments.root(subdir: target.attachmentsSubdir);

    var copied = 0;
    for (final name in referenced) {
      final src = NoteAttachments.fileFor(from, name);
      if (!await src.exists()) continue;
      final dst = NoteAttachments.fileFor(to, name);
      if (await dst.exists()) continue;
      await src.copy(dst.path);
      copied++;
    }

    // 附件表按文件名补：渲染不依赖它，但「N 张图」和孤儿清理要用。
    final sourceRows = await sourceDb.select(sourceDb.attachments).get();
    final targetNames = <String>{
      for (final row in await targetDb.select(targetDb.attachments).get())
        row.fileName,
    };
    for (final row in sourceRows) {
      if (!referenced.contains(row.fileName)) continue;
      if (targetNames.contains(row.fileName)) continue;
      await targetDb.into(targetDb.attachments).insertOnConflictUpdate(row);
      targetNames.add(row.fileName);
    }
    return copied;
  }

  String _describeTask(Task task) {
    final notes = (task.noteMarkdown ?? '').trim();
    final suffix = notes.isNotEmpty ? '（有笔记）' : '';
    final due = task.dueAt;
    if (due == null) return '${task.title}$suffix';
    final day =
        '${due.year}-${due.month.toString().padLeft(2, '0')}-${due.day.toString().padLeft(2, '0')}';
    return '${task.title} · $day$suffix';
  }
}
