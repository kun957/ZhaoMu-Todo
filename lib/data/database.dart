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

  DateTimeColumn get createdAt => dateTime()();

  DateTimeColumn get updatedAt => dateTime()();

  DateTimeColumn get completedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DriftDatabase(tables: [Tasks])
class AppDatabase extends _$AppDatabase {
  /// 数据库文件交给 drift_flutter 管理：Android/iOS/Windows/macOS/Linux
  /// 都会落到各平台标准的应用数据目录里。
  AppDatabase() : super(driftDatabase(name: 'qingdan'));

  @override
  int get schemaVersion => 1;
}
