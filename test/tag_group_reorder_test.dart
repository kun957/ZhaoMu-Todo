// 分组拖动排序的回归测试。
//
// 用户反馈：分组 A 待办少、分组 B 待办多，A 在上 B 在下，
// 把 B 拖到 A 上面时 A 会跳动，松手 B 有时还回不去。
// 根因是 Flutter 的 ReorderableList 用「被拖块高度」当所有块的让位距离，
// 且落点判定掺入了让位后的位置。这里验证新算法的两个纯函数：
// 落点只看拖拽开始时的基准几何，让位用被拖块的真实高度。
import 'package:flutter_test/flutter_test.dart';
import 'package:todo/features/tasks/widgets/tag_group_reorder.dart';

void main() {
  group('computeTagGroupInsertIndex — 落点只看基准几何', () {
    // A 只有一条（矮，高 80），B 有八条（高，高 560），A 在上 B 在下。
    // 基准中线：A=40，B=360，C=700。
    const tops = [0.0, 80.0, 640.0];
    const heights = [80.0, 560.0, 120.0];

    test('手指停在 A 中线以上 → 插到最前', () {
      expect(
        computeTagGroupInsertIndex(tops: tops, heights: heights, fingerY: 20),
        0,
      );
    });

    test('同一个位置反复判定结果稳定，不会横跳', () {
      final first = computeTagGroupInsertIndex(
          tops: tops, heights: heights, fingerY: 20);
      final second = computeTagGroupInsertIndex(
          tops: tops, heights: heights, fingerY: 20);
      expect(first, second);
      expect(first, 0);
    });

    test('手指越过高组 B 的中线 → 插到 B 之后', () {
      // 高组 B 中线 360，手指向下越过它，落点应是 B 之后（index 2）。
      expect(
        computeTagGroupInsertIndex(tops: tops, heights: heights, fingerY: 400),
        2,
      );
    });

    test('拖到列表底部之后 → 落点是末尾', () {
      expect(
        computeTagGroupInsertIndex(tops: tops, heights: heights, fingerY: 900),
        3,
      );
    });
  });

  group('computeTagGroupOffsets — 让位距离用被拖块高度', () {
    // A 高 80，B 高 560，C 高 120。
    const heights = [80.0, 560.0, 120.0];

    test('拖高组 B(index=1) 到 A 上面(insert=0) → A 下移 B 的高度，B 占位上移', () {
      final offsets = computeTagGroupOffsets(
        heights: heights,
        draggingIndex: 1,
        insertIndex: 0,
      );
      expect(offsets[0], 560); // A 让开一个 B 的高度
      expect(offsets[1], -80); // B 的占位块上移到 A 原位置
      expect(offsets[2], 0); // C 不动
    });

    test('拖矮组 A(index=0) 到 B 后面(insert=2) → B 上移 A 的高度，A 占位下移', () {
      final offsets = computeTagGroupOffsets(
        heights: heights,
        draggingIndex: 0,
        insertIndex: 2,
      );
      expect(offsets[0], 560); // A 的占位块下移到 B 之后
      expect(offsets[1], -80); // B 只上移一个 A 的高度，不会跳
      expect(offsets[2], 0);
    });

    test('还在原位或紧邻 → 不让位', () {
      final same = computeTagGroupOffsets(
        heights: heights,
        draggingIndex: 1,
        insertIndex: 1,
      );
      expect(same, [0, 0, 0]);

      final adjacent = computeTagGroupOffsets(
        heights: heights,
        draggingIndex: 1,
        insertIndex: 2,
      );
      expect(adjacent, [0, 0, 0]);
    });
  });
}
