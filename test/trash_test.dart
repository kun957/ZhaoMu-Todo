// 回收站的仓储行为：软删除进回收站、恢复回原日期、彻底删除、清空。
//
// 这几条路径是「误删之后能不能救回来」的全部依靠，任何一条写错都会让
// 用户觉得任务「删了就真没了」。
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/task_repository.dart';

void main() {
  late AppDatabase db;
  late TaskRepository repository;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = TaskRepository(db);
  });

  tearDown(() => db.close());

  final day = DateTime(2026, 11, 20);
  final createdAt = DateTime(2026, 11, 19, 9);

  Future<void> addTask({
    required String id,
    required String title,
    DateTime? due,
  }) async {
    await db.into(db.tasks).insert(
          Task(
            id: id,
            title: title,
            notes: '',
            dueAt: due,
            priority: 1,
            done: false,
            deleted: false,
            sortOrder: 1000,
            createdAt: createdAt,
            updatedAt: createdAt,
            completedAt: null,
            recurrence: '',
          ),
        );
  }

  test('软删除：从任务列表消失，带删除时间进回收站', () async {
    await addTask(id: 'a', title: '写周报', due: day);

    await repository.softDelete('a');

    final live = await repository.watchDay(day).first;
    expect(live, isEmpty, reason: '删掉的任务不该再出现在当天列表里');

    final trash = await repository.watchTrash().first;
    expect(trash, hasLength(1));
    expect(trash.single.id, 'a');
    expect(trash.single.deletedAt, isNotNull, reason: '回收站要能显示删除时间');
    expect(await repository.trashCount(), 1);
  });

  test('恢复：回到原来的日期，删除标记和删除时间一起清掉', () async {
    await addTask(id: 'a', title: '写周报', due: day);
    await repository.softDelete('a');

    final ok = await repository.restore('a');

    expect(ok, isTrue);
    final live = await repository.watchDay(day).first;
    expect(live, hasLength(1));
    expect(live.single.title, '写周报');
    expect(live.single.deleted, isFalse);
    expect(live.single.deletedAt, isNull);
    expect(await repository.trashCount(), 0);
  });

  test('恢复不存在的任务返回 false，不会凭空造数据', () async {
    expect(await repository.restore('missing'), isFalse);
  });

  test('彻底删除：只删回收站里的那条，附件记录一起清掉', () async {
    await addTask(id: 'a', title: '误删的', due: day);
    await addTask(id: 'b', title: '还在的', due: day);
    await repository.softDelete('a');
    await db.into(db.attachments).insert(
          AttachmentsCompanion.insert(
            id: 'img1',
            taskId: 'a',
            fileName: 'img1.jpg',
            byteSize: 1024,
            createdAt: createdAt,
          ),
        );

    final ok = await repository.purge('a');

    expect(ok, isTrue);
    final rows = await db.select(db.tasks).get();
    expect(rows.map((task) => task.id), ['b'], reason: '活任务不能被物理删除');
    expect(await db.select(db.attachments).get(), isEmpty);
    expect(await repository.trashCount(), 0);
  });

  test('彻底删除对活任务不生效', () async {
    await addTask(id: 'a', title: '还在的', due: day);

    expect(await repository.purge('a'), isFalse);
    expect(await db.select(db.tasks).get(), hasLength(1));
  });

  test('清空回收站：物理删除全部已删除任务和它们的附件', () async {
    await addTask(id: 'a', title: '删一', due: day);
    await addTask(id: 'b', title: '删二', due: day);
    await addTask(id: 'c', title: '留着', due: day);
    await repository.softDelete('a');
    await repository.softDelete('b');
    await db.into(db.attachments).insert(
          AttachmentsCompanion.insert(
            id: 'img1',
            taskId: 'a',
            fileName: 'img1.jpg',
            byteSize: 1024,
            createdAt: createdAt,
          ),
        );

    final removed = await repository.purgeTrash();

    expect(removed, 2);
    final rows = await db.select(db.tasks).get();
    expect(rows.map((task) => task.id), ['c']);
    expect(await db.select(db.attachments).get(), isEmpty);
    expect(await repository.trashCount(), 0);
  });
}
