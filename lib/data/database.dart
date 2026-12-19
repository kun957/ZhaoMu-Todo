import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'database.g.dart';

/// 任务表。
///
/// 字段在设计时就为「将来的云同步」留好了位置：
/// * [id] 由客户端生成 UUID，不依赖服务端自增，多端可以离线创建任务；
/// * [updatedAt] 是冲突裁决依据（字段级 LWW，后写覆盖先写）；
/// * [deleted] 是墓碑标记，物理删除会让另一台设备把已删数据「复活」。
class Tasks extends Table {
  TextColumn get id => text()();

  TextColumn get title => text().withLength(min: 1, max: 300)();

  TextColumn get notes => text().withDefault(const Constant(''))();

  /// Markdown 笔记，和 [notes]（纯文本备注）是**两份独立的内容**。
  ///
  /// 备注是弹层里那个两行小框，随时能写、不解析任何语法；笔记是另一份
  /// 可以写长、带格式和图片的文档，点「写笔记」才进独立页面编辑。
  /// 有笔记不会影响备注，反之亦然。
  ///
  /// null 和空串都表示「还没写笔记」。用可空而不是默认空串有两个原因：
  /// 语义更准（没写过 vs 写过又删空），而且 drift 生成的数据类里可空列
  /// 不用在每处 `Task(...)` 构造时都填，现有调用点一个都不用改。
  TextColumn get noteMarkdown => text().nullable()();

  /// 截止日期，只保留到「天」，null 表示收件箱（暂不安排时间）。
  DateTimeColumn get dueAt => dateTime().nullable()();

  /// 定时提醒的具体时刻（日期 + 时分），null 表示这条不提醒。
  ///
  /// 和 [dueAt] 是两回事：dueAt 只到「天」，决定任务排在哪天；remindAt
  /// 是用户单独挑的一个时间点，到点弹通知。可空列，老数据留 null 就是
  /// 「没设提醒」，几十处 Task(...) 构造点都不用改。
  DateTimeColumn get remindAt => dateTime().nullable()();

  /// 提醒方式：null / 0 = 通知栏提醒（默认），1 = 闹钟提醒（全屏响铃）。
  ///
  /// 用可空而不是默认值：drift 生成的数据类里可空列不必逐处补参数，
  /// 几十个 `Task(...)` 构造点和测试都不用改；null 读取时按通知栏兜底。
  IntColumn get remindMode => integer().nullable()();

  /// 0 低 / 1 中 / 2 高。
  IntColumn get priority => integer().withDefault(const Constant(1))();

  /// 标记色：1 起对应 `kTaskAccentColors` 的下标（1 = 第一档），null = 不指定。
  ///
  /// 用可空而不是默认 0：语义就是「这条没选颜色」，和「选了第一档」要能分开；
  /// 而且在 drift 生成的数据类里可空列不必逐处补参数，几十个 `Task(...)`
  /// 构造点和测试都不用改。月视图、清单、周条都按它上色，见
  /// `core/theme.dart` 的 `taskAccentColor`。
  IntColumn get color => integer().nullable()();

  /// 标签名，null 表示未分类。一条待办最多一个标签。
  ///
  /// 可空列：老数据留 null 就是未分类，不需要回填；也免得几十处
  /// `Task(...)` 构造点都要补参数。
  TextColumn get tag => text().nullable()();

  /// 「按标签分组 + 组内自定义」时，同一标签组内的手动顺序。
  ///
  /// null 表示这个标签组还没拖过：组内继续按截止日期排（和 [priorityRank]
  /// 的默认规则一致）。一旦在某个标签组里拖动，整组任务的这个值都会被写成
  /// 1000、2000……，之后组内按它排；它和按天、按优先级两套手动顺序各管一段。
  RealColumn get tagRank => real().nullable()();

  BoolColumn get done => boolean().withDefault(const Constant(false))();

  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  /// 删除时间，只在 [deleted] 为 true 时有意义。
  ///
  /// 回收站按它倒序（最近删的在最上面），界面上也靠它显示「删了多久」。
  /// 旧数据里已删除的任务没有这个值：迁移时用 [updatedAt] 回填，
  /// 读取时再退回 [updatedAt]，保证老用户的回收站也有合理顺序。
  DateTimeColumn get deletedAt => dateTime().nullable()();

  /// 手动拖拽排序，步长 1000，留出中值插入的空间。
  RealColumn get sortOrder => real().withDefault(const Constant(0))();

  /// 「按紧急程度」排序时，同一优先级组内的手动顺序。
  ///
  /// null 表示这一组还没被拖过：组内按截止日期排（没有日期的沉底）。
  /// 用户一旦在某个组里拖动，整组的这个值都会被写成 1000、2000……，
  /// 之后组内按它排。它和 [sortOrder]（按天的手动顺序）各管一段，
  /// 互相不影响——所以「按紧急程度」里拖出来的顺序不会弄乱「自定义」。
  RealColumn get priorityRank => real().nullable()();

  DateTimeColumn get createdAt => dateTime()();

  DateTimeColumn get updatedAt => dateTime()();

  DateTimeColumn get completedAt => dateTime().nullable()();

  /// 重复规则：'' 表示不重复，其余格式见 `RecurrenceRule.encode`。
  ///
  /// 不存「下次日期」，只存规则；任务完成时按规则算出下一次并生成新任务。
  TextColumn get recurrence => text().withDefault(const Constant(''))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// 专注记录表：每完成一轮番茄就写一行，用于今日统计与将来的周报。
///
/// 和任务表一样预留了 [deleted] 墓碑与 [updatedAt]，将来接云同步不用改结构。
class FocusSessions extends Table {
  TextColumn get id => text()();

  /// 关联的任务，暂时可以为空（从「专注」页直接开始计时）。
  TextColumn get taskId => text().nullable()();

  DateTimeColumn get startedAt => dateTime()();

  DateTimeColumn get endedAt => dateTime()();

  IntColumn get durationSeconds => integer()();

  BoolColumn get completed => boolean().withDefault(const Constant(true))();

  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// 笔记里引用的图片附件。
///
/// 图片实体存在应用私有目录的 `attachments/` 下，笔记正文里只写
/// `![](attachments/<id>.jpg)` 这样的相对路径。这张表不参与渲染（渲染直接
/// 认文件），它的作用是：
/// * 按任务反查附件，回收「笔记里已经不再引用」的孤儿文件；
/// * 统计占用体积（设置页展示、清理入口）。
///
/// 删任务时附件**不**跟着物理删除：任务还是软删除，能恢复，恢复后笔记里的
/// 图片得还在。真正的清理走「保存笔记时做差集」这条路径。
class Attachments extends Table {
  /// uuid，同时也是磁盘上的文件名主干。
  TextColumn get id => text()();

  /// 归属任务。
  TextColumn get taskId => text()();

  /// `attachments/` 下的文件名（含扩展名）。
  TextColumn get fileName => text()();

  /// 压缩后的字节数，用于统计总占用。
  IntColumn get byteSize => integer()();

  /// 图片的宽高。渲染时先按这个比例占位，图加载完再换上去，
  /// 避免图片一出现就把下面的内容顶开。
  IntColumn get width => integer().nullable()();
  IntColumn get height => integer().nullable()();

  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// 等待同步的行（脏行队列）。
///
/// 由 SQLite 触发器自动写入：`tasks` / `focus_sessions` 上任何
/// INSERT / UPDATE / DELETE 都会在这里留一条 `(kind, id)`。这样**不用在
/// 十几个仓储方法里到处加标记**，也不会漏掉某条写入路径（比如批量移动、
/// 拖动排序这种间接改数据的操作）。
///
/// 同一个 id 反复被改只留一行（主键去重），推送成功后由同步层清掉。
/// 它只是「哪些行需要推」的索引，真正的数据仍在业务表里。
class SyncQueue extends Table {
  /// `task` 或 `focus`。
  TextColumn get kind => text()();

  /// 业务表里的行 id（UUID）。
  TextColumn get rowId => text()();

  /// 第一次变脏的时间，用于「待上传 N 条」这类提示。
  DateTimeColumn get queuedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {kind, rowId};
}

/// 每行的同步版本戳（HLC）。
///
/// 单独一张表，而不是在业务表上加一列：`rev` 只有同步层关心，
/// 塞进 `Task` / `FocusSession` 会让每个构造点（包括几十处测试和预览代码）
/// 都多一个必填参数，把整个模型污染掉。
///
/// 主键和 [SyncQueue] 一样是 `(kind, rowId)`，两边可以按行对上。
/// 空串表示「还没推过」——老库升级后所有行都是空串，第一次同步时补上。
class SyncRevisions extends Table {
  TextColumn get kind => text()();

  TextColumn get rowId => text()();

  /// HLC 版本戳，格式见 `core/hlc.dart`。
  TextColumn get rev => text()();

  /// 最近一次写入这个戳的时间，排查「谁把这条改新了」时用。
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {kind, rowId};
}

/// 待上传到云端的图片。
///
/// 不复用 [SyncQueue]：那张表的语义是「业务行变脏了」，同步层按 kind 分发，
/// 不认识的行会被直接跳过（见 `sync_service.dart` 里收集脏行那段）。图片是
/// 二进制对象、走独立通道，混进去只会污染「N 条待同步」的计数。
///
/// 上传成功后**直接删行**，不保留「已传」记录：云端有没有这张图应该问云端
/// （HEAD），本地再存一份台账只会和云端漂移。
class AttachmentUploads extends Table {
  /// 附件 id，同时也是云端对象名。
  TextColumn get id => text()();

  /// `attachments/` 下的文件名（含扩展名）。
  TextColumn get fileName => text()();

  IntColumn get byteSize => integer()();

  /// 连续失败次数，用来算指数退避。
  IntColumn get attempts => integer().withDefault(const Constant(0))();

  /// 早于这一刻不重试。
  DateTimeColumn get nextTryAt => dateTime()();

  DateTimeColumn get queuedAt => dateTime()();

  /// 最近一次失败原因，设置页展示一行。
  TextColumn get lastError => text().withDefault(const Constant(''))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DriftDatabase(
  tables: [
    Tasks,
    FocusSessions,
    Attachments,
    AttachmentUploads,
    SyncQueue,
    SyncRevisions,
  ],
)
class AppDatabase extends _$AppDatabase {
  /// 数据库文件交给 drift_flutter 管理：Android/iOS/Windows/macOS/Linux
  /// 都会落到各平台标准的应用数据目录里。
  ///
  /// [name] 由调用方按当前「空间」决定：本机空间是 `qingdan`（老版本唯一的
  /// 库名，升级后原地继续用），账号空间是 `qingdan_s_xxx`。也就是说一个空间
  /// 就是一个独立的库文件，换空间等于换库，数据物理隔离。
  ///
  /// 项目不再维护 Web 端（`web/` 目录与 wasm 运行时已移除），
  /// 所以这里不需要 `DriftWebOptions`。
  AppDatabase({String name = 'qingdan'})
      : super(driftDatabase(name: name));

  /// 测试用：接一个内存数据库（`NativeDatabase.memory()`），不碰磁盘。
  AppDatabase.forTesting(super.e);

  @override
  int get schemaVersion => 13;

  /// 迁移历史：
  /// * v1 → v2：新增专注记录表
  /// * v2 → v3：任务表新增 `recurrence`（重复规则）
  /// * v3 → v4：任务表新增 `priority_rank`（同优先级组内的手动顺序）
  /// * v4 → v5：任务表新增 `note_markdown`（Markdown 笔记），新增附件表
  /// * v5 → v6：任务表新增 `deleted_at`（删除时间，回收站用）
  /// * v6 → v7：两张业务表新增 `rev`（同步版本戳），新增 `sync_queue` 与脏行触发器
  /// * v7 → v8：重建脏行触发器（改用「不存在才插入」，见 [_createSyncTriggers]）
  /// * v8 → v9：新增 `attachment_uploads`（图片上传队列），老图片一次性入队
  /// * v9 → v10：任务表新增 `color`（标记色，月视图 / 清单上色用）
  /// * v10 → v11：任务表新增 `remind_at`（单条待办的定时提醒时刻）
  /// * v11 → v12：任务表新增 `remind_mode`（提醒方式：通知栏 / 闹钟）
  /// * v12 → v13：任务表新增 `tag`（单标签，null = 未分类）与 `tag_rank`
  ///
  /// 一律用 createTable / addColumn，保证老用户升级时不会丢已有任务。
  /// `priority_rank` 是可空列，老数据留空即可——留空就是「组内还没拖过」，
  /// 排序仍然按截止日期走，不需要回填。
  /// `note_markdown` 同样可空：留空就是「还没写笔记」，不需要回填。
  /// `deleted_at` 对已删除的旧任务用 `updated_at` 回填（软删除时更新过它），
  /// 之后回收站才有「删除于哪天」可显示。
  ///
  /// v7 的 `rev` 老行留空串；升级时会把**所有已有行**塞进 `sync_queue`，
  /// 否则这些历史数据没有机会被推到云端，新设备拉过去会是空的。
  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await _createSyncTriggers();
        },
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.createTable(focusSessions);
          }
          if (from < 3) {
            await m.addColumn(tasks, tasks.recurrence);
          }
          if (from < 4) {
            await m.addColumn(tasks, tasks.priorityRank);
          }
          if (from < 5) {
            await m.addColumn(tasks, tasks.noteMarkdown);
            await m.createTable(attachments);
          }
          if (from < 6) {
            await m.addColumn(tasks, tasks.deletedAt);
            await customStatement(
              'UPDATE tasks SET deleted_at = updated_at WHERE deleted = 1',
            );
          }
          if (from < 7) {
            await m.createTable(syncQueue);
            await m.createTable(syncRevisions);
            await _createSyncTriggers();
            // 老数据一次性入队：不这么做，用户升级后第一次同步只会推
            // 往后新改的几行，云端永远缺历史。
            await customStatement(
              'INSERT OR IGNORE INTO sync_queue (kind, row_id, queued_at) '
              "SELECT 'task', id, CAST(strftime('%s','now') AS INTEGER) FROM tasks",
            );
            await customStatement(
              'INSERT OR IGNORE INTO sync_queue (kind, row_id, queued_at) '
              "SELECT 'focus', id, CAST(strftime('%s','now') AS INTEGER) "
              'FROM focus_sessions',
            );
          }
          if (from < 8) {
            // v7 的触发器用 INSERT OR IGNORE。SQLite 在 UPSERT 的
            // DO UPDATE 分支里执行 AFTER UPDATE 触发器时，触发器内的
            // INSERT OR IGNORE 撞上主键不会忽略，而是直接抛 1555 ——
            // 表现就是「本地有未推送的改动 + 云端同一条更新」时同步必崩。
            // 改成「不存在才插入」后不再依赖冲突解决算法。
            await _createSyncTriggers(recreate: true);
          }
          if (from < 9) {
            // 先查表在不在：迁移测试是「用当前 schema 建库、再把 user_version
            // 改回旧版」来伪造老库的，那种情况下表已经存在，直接 createTable
            // 会撞「table already exists」。真实升级不会命中这条，但检查一下
            // 成本极低，也让迁移可重入。
            final existing = await customSelect(
              'SELECT 1 FROM sqlite_master '
              "WHERE type = 'table' AND name = 'attachment_uploads'",
            ).getSingleOrNull();
            if (existing == null) {
              await m.createTable(attachmentUploads);
            }
            // 老用户升级后要把历史图片补传上去，否则云端永远缺这些图。
            // 和 v7 把老任务一次性入队是同一个思路。
            //
            // 这里用 INSERT OR IGNORE 是安全的：只在迁移时跑一次，不涉及
            // UPSERT 的 DO UPDATE 分支，不会重现 v8 修掉的那个 1555。
            final now = DateTime.now().millisecondsSinceEpoch;
            await customStatement(
              'INSERT OR IGNORE INTO attachment_uploads '
              '(id, file_name, byte_size, attempts, next_try_at, queued_at, '
              'last_error) '
              "SELECT id, file_name, byte_size, 0, ?, ?, '' FROM attachments",
              [now, now],
            );
          }
          if (from < 10) {
            // 可空列，老数据留 NULL 就是「没选颜色」，按优先级兜底显示，
            // 不需要回填。
            //
            // 迁移测试是「用当前 schema 建库、再把 user_version 改回旧版」
            // 来伪造老库的，那种情况下列已经存在，直接 addColumn 会撞
            // duplicate column（和 v9 建表时同样的理由）。
            final existing = await customSelect(
              "SELECT 1 FROM pragma_table_info('tasks') WHERE name = 'color'",
            ).getSingleOrNull();
            if (existing == null) {
              await m.addColumn(tasks, tasks.color);
            }
          }
          if (from < 11) {
            // 可空列，老数据留 NULL 就是「这条没有提醒」，不需要回填。
            // 同样做存在性检查，兼容「伪造旧库」的迁移测试。
            final existing = await customSelect(
              "SELECT 1 FROM pragma_table_info('tasks') WHERE name = 'remind_at'",
            ).getSingleOrNull();
            if (existing == null) {
              await m.addColumn(tasks, tasks.remindAt);
            }
          }
          if (from < 12) {
            // 可空列，老数据留 NULL，读取时按 0（通知栏）兜底，不需要回填。
            // 存在性检查同上，兼容伪造旧库的测试。
            final existing = await customSelect(
              "SELECT 1 FROM pragma_table_info('tasks') WHERE name = 'remind_mode'",
            ).getSingleOrNull();
            if (existing == null) {
              await m.addColumn(tasks, tasks.remindMode);
            }
          }
          if (from < 13) {
            // 可空列，老数据留 NULL 就是「未分类」，不需要回填。
            final existingTag = await customSelect(
              "SELECT 1 FROM pragma_table_info('tasks') WHERE name = 'tag'",
            ).getSingleOrNull();
            if (existingTag == null) {
              await m.addColumn(tasks, tasks.tag);
            }
            final existingRank = await customSelect(
              "SELECT 1 FROM pragma_table_info('tasks') WHERE name = 'tag_rank'",
            ).getSingleOrNull();
            if (existingRank == null) {
              await m.addColumn(tasks, tasks.tagRank);
            }
          }
        },
      );

  /// 建脏行触发器。
  ///
  /// 用 SQLite 触发器而不是在仓储里逐个方法打标记：现有写入口有十几个
  /// （新建、勾选、编辑、软删、恢复、彻底删、拖动排序、批量移动……），
  /// 靠人工维护迟早漏一个，而漏掉的那个恰好是「同步时数据对不上」的元凶。
  ///
  /// 删除也记一条：彻底删除（purge）之后本地已经查不到这一行，
  /// 同步层会据此推一个只带 id 的墓碑，让对端也删掉。
  ///
  /// 入队写成 `INSERT ... SELECT ... WHERE NOT EXISTS`，而不是
  /// `INSERT OR IGNORE`：SQLite 在 UPSERT 的 DO UPDATE 分支里执行
  /// AFTER UPDATE 触发器时，触发器内的 INSERT OR IGNORE 撞上主键
  /// 不会被忽略，而是直接抛 1555。那会让 `insertOnConflictUpdate`
  /// 在「本地有未推送的改动 + 云端同一条更新」时把整次同步打断。
  ///
  /// [recreate] 为 true 时先删旧定义再建，供 v8 迁移重建。
  Future<void> _createSyncTriggers({bool recreate = false}) async {
    for (final table in const ['tasks', 'focus_sessions']) {
      final kind = table == 'tasks' ? 'task' : 'focus';
      for (final op in const ['insert', 'update', 'delete']) {
        if (recreate) {
          await customStatement('DROP TRIGGER IF EXISTS ${table}_sync_$op');
        }
      }
      await customStatement('''
        CREATE TRIGGER IF NOT EXISTS ${table}_sync_insert
        AFTER INSERT ON $table
        BEGIN
          INSERT INTO sync_queue (kind, row_id, queued_at)
          SELECT '$kind', NEW.id, CAST(strftime('%s','now') AS INTEGER)
          WHERE NOT EXISTS (
            SELECT 1 FROM sync_queue
            WHERE kind = '$kind' AND row_id = NEW.id
          );
        END
      ''');
      await customStatement('''
        CREATE TRIGGER IF NOT EXISTS ${table}_sync_update
        AFTER UPDATE ON $table
        BEGIN
          INSERT INTO sync_queue (kind, row_id, queued_at)
          SELECT '$kind', NEW.id, CAST(strftime('%s','now') AS INTEGER)
          WHERE NOT EXISTS (
            SELECT 1 FROM sync_queue
            WHERE kind = '$kind' AND row_id = NEW.id
          );
        END
      ''');
      await customStatement('''
        CREATE TRIGGER IF NOT EXISTS ${table}_sync_delete
        AFTER DELETE ON $table
        BEGIN
          INSERT INTO sync_queue (kind, row_id, queued_at)
          SELECT '$kind', OLD.id, CAST(strftime('%s','now') AS INTEGER)
          WHERE NOT EXISTS (
            SELECT 1 FROM sync_queue
            WHERE kind = '$kind' AND row_id = OLD.id
          );
        END
      ''');
    }
  }
}
