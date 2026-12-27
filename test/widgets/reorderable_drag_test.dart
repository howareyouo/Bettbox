import 'package:bett_box/widgets/editable_grid.dart';
import 'package:bett_box/widgets/reorderable_drag.dart';
import 'package:defer_pointer/defer_pointer.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' as material_ui;

void main() {
  group('isReorderThresholdReached', () {
    const size = Size(200, 100);

    test('单列向下拖动超过阈值才触发', () {
      for (final dy in [0.5, 0.6, 0.67]) {
        expect(
          isReorderThresholdReached(
            localCenter: Offset(100, size.height * dy),
            targetSize: size,
            direction: ReorderDirection.down,
            thresholdRatio: 0.68,
          ),
          isFalse,
          reason: 'ratio=$dy should not pass',
        );
      }
      expect(
        isReorderThresholdReached(
          localCenter: Offset(100, size.height * 0.68),
          targetSize: size,
          direction: ReorderDirection.down,
          thresholdRatio: 0.68,
        ),
        isTrue,
      );
    });

    test('单列向上拖动超过阈值才触发', () {
      expect(
        isReorderThresholdReached(
          localCenter: const Offset(100, 34),
          targetSize: size,
          direction: ReorderDirection.up,
          thresholdRatio: 0.68,
        ),
        isFalse,
      );
      expect(
        isReorderThresholdReached(
          localCenter: const Offset(100, 32),
          targetSize: size,
          direction: ReorderDirection.up,
          thresholdRatio: 0.68,
        ),
        isTrue,
      );
    });

    test('多列左右拖动阈值判定', () {
      expect(
        isReorderThresholdReached(
          localCenter: const Offset(135, 50),
          targetSize: size,
          direction: ReorderDirection.right,
          thresholdRatio: 0.68,
        ),
        isFalse,
      );
      expect(
        isReorderThresholdReached(
          localCenter: const Offset(136, 50),
          targetSize: size,
          direction: ReorderDirection.right,
          thresholdRatio: 0.68,
        ),
        isTrue,
      );
      expect(
        isReorderThresholdReached(
          localCenter: const Offset(65, 50),
          targetSize: size,
          direction: ReorderDirection.left,
          thresholdRatio: 0.68,
        ),
        isFalse,
      );
      expect(
        isReorderThresholdReached(
          localCenter: const Offset(64, 50),
          targetSize: size,
          direction: ReorderDirection.left,
          thresholdRatio: 0.68,
        ),
        isTrue,
      );
    });
  });

  group('ReorderMoveThrottle', () {
    test('去抖间隔内的移动被忽略', () {
      final throttle = ReorderMoveThrottle(
        interval: const Duration(milliseconds: 240),
      );
      final base = DateTime(2026, 1, 1, 12);
      expect(throttle.allow(base), isTrue);
      expect(
        throttle.allow(base.add(const Duration(milliseconds: 100))),
        isFalse,
      );
      expect(
        throttle.allow(base.add(const Duration(milliseconds: 239))),
        isFalse,
      );
      expect(
        throttle.allow(base.add(const Duration(milliseconds: 240))),
        isTrue,
      );
      throttle.reset();
      expect(throttle.allow(base), isTrue);
    });
  });

  group('applyVisibleOrder / reorderVisibleIds', () {
    test('可见顺序重排后写回完整列表且保留隐藏项位置', () {
      final all = ['a', 'hidden1', 'b', 'c', 'hidden2', 'd'];
      final visible = ['a', 'b', 'c', 'd'];
      final reordered = reorderVisibleIds(visible, fromId: 'd', toId: 'a')!;
      expect(reordered, ['d', 'a', 'b', 'c']);
      final next = applyVisibleOrder(all, reordered, (e) => e);
      expect(next, ['d', 'hidden1', 'a', 'b', 'hidden2', 'c']);
    });

    test('源与目标相同时返回 null', () {
      expect(reorderVisibleIds(['a', 'b'], fromId: 'a', toId: 'a'), isNull);
    });
  });

  testWidgets('桌面端首次拖动浮层即出现且尺寸与卡片一致、点击正常触发', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 200,
                height: 100,
                child: ReorderDraggable<String>(
                  data: 'a',
                  immediateOnDesktop: true,
                  child: GestureDetector(
                    onTap: () => taps++,
                    child: Container(color: Colors.blueGrey),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byType(GestureDetector).first);
      expect(taps, 1);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(ReorderDraggable<String>)),
      );
      await gesture.moveBy(const Offset(20, 20));
      await tester.pump();

      final feedback = find.byWidgetPredicate(
        (w) =>
            w is material_ui.Material &&
            w.type == material_ui.MaterialType.transparency,
      );
      expect(feedback, findsOneWidget);
      expect(tester.getSize(feedback), const Size(200, 100));
      final scale = tester.widget<Transform>(
        find.descendant(of: feedback, matching: find.byType(Transform)).first,
      );
      expect(scale.transform.getMaxScaleOnAxis(), closeTo(1.04, 0.001));

      await gesture.up();
      await tester.pumpAndSettle();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('EditableGrid 含 Expanded 磁贴首次拖动浮层尺寸与背景正常', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final items = List.generate(6, (i) => 'tile$i');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: EditableGrid<String>(
                items: items,
                editing: true,
                crossAxisCount: 8,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                mainAxisExtent: 96,
                keyOf: (e) => e,
                crossAxisCellCountOf: (_) => 2,
                mainAxisCellCountOf: (_) => 1,
                itemBuilder: (_, item) => Card(
                  margin: EdgeInsets.zero,
                  child: SizedBox.expand(
                    child: Row(
                      children: [
                        Expanded(child: Text(item)),
                        const Icon(Icons.more_vert),
                      ],
                    ),
                  ),
                ),
                onMove: (_, _) {},
              ),
            ),
          ),
        ),
      );

      final cardFinder = find.byType(Card).first;
      final cardSize = tester.getSize(cardFinder);
      expect(cardSize.width, greaterThan(100));
      expect(cardSize.height, greaterThan(0));

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('tile0')),
      );
      await gesture.moveBy(const Offset(20, 40));
      await tester.pump();

      expect(tester.takeException(), isNull);
      final feedback = find.byWidgetPredicate(
        (w) =>
            w is material_ui.Material &&
            w.type == material_ui.MaterialType.transparency,
      );
      expect(feedback, findsOneWidget);
      expect(tester.getSize(feedback), cardSize);
      final cardMaterial = find
          .descendant(of: feedback, matching: find.byType(Card))
          .first;
      expect(
        (tester.widget<Material>(
          find
              .descendant(of: cardMaterial, matching: find.byType(Material))
              .first,
        )).color,
        isNot(Colors.transparent),
      );

      await gesture.up();
      await tester.pump();
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('EditableGrid 含 DeferPointer 角标的磁贴首次拖动浮层不报错且尺寸一致', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final items = List.generate(6, (i) => 'tile$i');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: EditableGrid<String>(
                items: items,
                editing: true,
                crossAxisCount: 8,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                keyOf: (e) => e,
                crossAxisCellCountOf: (_) => 4,
                itemBuilder: (context, item) => SizedBox(
                  height: 96,
                  child: Card(
                    margin: EdgeInsets.zero,
                    child: Stack(
                      children: [
                        Center(child: Text(item)),
                        const Positioned(
                          top: -8,
                          left: -8,
                          child: DeferPointer(
                            child: Icon(Icons.cancel, size: 22),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                canDelete: (_) => true,
                onDelete: (_) {},
                onMove: (_, _) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      final cardFinder = find.byType(Card).first;
      final cardSize = tester.getSize(cardFinder);

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('tile0')),
      );
      await gesture.moveBy(const Offset(20, 40));
      await tester.pump(const Duration(milliseconds: 50));

      expect(tester.takeException(), isNull);
      final feedback = find.byWidgetPredicate(
        (w) =>
            w is material_ui.Material &&
            w.type == material_ui.MaterialType.transparency,
      );
      expect(feedback, findsOneWidget);
      expect(tester.getSize(feedback), cardSize);
      expect(
        find.descendant(
          of: feedback,
          matching: find.byType(DeferPointer),
        ),
        findsNWidgets(2),
      );

      await gesture.up();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('ReorderDragTarget 拖动卡片中心越过 68% 阈值才触发移动且带回滞去抖', (tester) async {
    final moves = <String>[];
    var now = DateTime(2026);
    final throttle = ReorderMoveThrottle(
      interval: const Duration(milliseconds: 240),
      clock: () => now,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              for (final item in ['A', 'B', 'C'])
                ReorderDragTarget<String>(
                  target: item,
                  throttle: throttle,
                  onMove: (from, to) => moves.add('$from>$to'),
                  child: ReorderDraggable<String>(
                    data: item,
                    child: Container(
                      width: 300,
                      height: 100,
                      alignment: Alignment.center,
                      color: Colors.blueGrey,
                      child: Text(item),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(tester.getCenter(find.text('A')));
    now = now.add(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.moveBy(const Offset(0, 10));
    now = now.add(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    final bTopLeft = tester.getTopLeft(
      find.byType(ReorderDragTarget<String>).at(1),
    );
    await gesture.moveTo(bTopLeft + const Offset(150, 40));
    now = now.add(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(moves, isEmpty);

    await gesture.moveTo(bTopLeft + const Offset(150, 67));
    now = now.add(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(moves, isEmpty);

    await gesture.moveTo(bTopLeft + const Offset(150, 70));
    now = now.add(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(moves, ['A>B']);

    now = now.add(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(bTopLeft + const Offset(150, 80));
    now = now.add(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(moves, ['A>B']);

    await gesture.moveTo(bTopLeft + const Offset(150, 50));
    now = now.add(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(bTopLeft + const Offset(150, 75));
    now = now.add(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(moves, ['A>B', 'A>B']);

    await gesture.up();
    now = now.add(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
