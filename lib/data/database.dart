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

  /// 截止日期，只保留到「天」，null 表示收件箱（暂不安排时间）。
  DateTimeColumn get dueAt => dateTime().nullable()();

  /// 0 低 / 1 中 / 2 高。
  IntColumn get priority => integer().withDefault(const Constant(1))();

  BoolColumn get done => boolean().withDefault(const Constant(false))();

  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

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

@DriftDatabase(tables: [Tasks, FocusSessions])
class AppDatabase extends _$AppDatabase {
  /// 数据库文件交给 drift_flutter 管理：Android/iOS/Windows/macOS/Linux
  /// 都会落到各平台标准的应用数据目录里。
  ///
  /// Web 上 drift 走 sqlite3 的 WebAssembly 实现（OPFS / IndexedDB 落盘），
  /// 需要 `web/sqlite3.wasm` 与 `web/drift_worker.js` 两个静态文件配对；
  /// 两者缺失时数据库打不开，首页会显示「数据读取失败」。
  AppDatabase()
      : super(
          driftDatabase(
            name: 'qingdan',
            web: DriftWebOptions(
              sqlite3Wasm: Uri.parse('sqlite3.wasm'),
              driftWorker: Uri.parse('drift_worker.js'),
            ),
          ),
        );

  /// 测试用：接一个内存数据库（`NativeDatabase.memory()`），不碰磁盘。
  AppDatabase.forTesting(super.e);

  @override
  int get schemaVersion => 4;

  /// 迁移历史：
  /// * v1 → v2：新增专注记录表
  /// * v2 → v3：任务表新增 `recurrence`（重复规则）
  /// * v3 → v4：任务表新增 `priority_rank`（同优先级组内的手动顺序）
  ///
  /// 一律用 createTable / addColumn，保证老用户升级时不会丢已有任务。
  /// `priority_rank` 是可空列，老数据留空即可——留空就是「组内还没拖过」，
  /// 排序仍然按截止日期走，不需要回填。
  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async => m.createAll(),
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
        },
      );
}
