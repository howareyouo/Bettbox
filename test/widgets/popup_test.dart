import 'package:bett_box/models/models.dart';
import 'package:bett_box/widgets/popup.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pumpMenu(WidgetTester tester, VoidCallback onPressed) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topRight,
          child: CommonPopupBox(
            targetBuilder: (open) =>
                IconButton(onPressed: open, icon: const Icon(Icons.more_vert)),
            popup: CommonPopupMenu(
              items: [PopupMenuItemData(label: 'action', onPressed: onPressed)],
            ),
          ),
        ),
      ),
    ),
  );
}

Future<ValueNotifier<bool>> _pumpRemovableMenu(WidgetTester tester) async {
  final visible = ValueNotifier(true);
  addTearDown(visible.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ValueListenableBuilder<bool>(
          valueListenable: visible,
          builder: (_, value, _) => value
              ? Align(
                  alignment: Alignment.topRight,
                  child: CommonPopupBox(
                    targetBuilder: (open) => IconButton(
                      onPressed: open,
                      icon: const Icon(Icons.more_vert),
                    ),
                    popup: CommonPopupMenu(
                      items: [
                        PopupMenuItemData(label: 'action', onPressed: () {}),
                      ],
                    ),
                  ),
                )
              : const SizedBox(),
        ),
      ),
    ),
  );
  return visible;
}

double _menuOpacity(WidgetTester tester) {
  return tester
      .widget<FadeTransition>(
        find
            .ancestor(
              of: find.byType(CommonPopupMenu),
              matching: find.byType(FadeTransition),
            )
            .first,
      )
      .opacity
      .value;
}

void main() {
  testWidgets('弹出动画等首帧构建完成后才开始，并完整播放', (tester) async {
    await _pumpMenu(tester, () {});

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pump();
    expect(_menuOpacity(tester), closeTo(0.1, 0.001));

    await tester.pump(const Duration(milliseconds: 200));
    expect(_menuOpacity(tester), closeTo(0.1, 0.001));

    await tester.pump(const Duration(milliseconds: 75));
    expect(_menuOpacity(tester), inExclusiveRange(0.1, 1.0));

    await tester.pump(const Duration(milliseconds: 75));
    expect(_menuOpacity(tester), closeTo(1.0, 0.001));
  });

  testWidgets('菜单项动作在关闭转场结束后才执行', (tester) async {
    var pressed = 0;
    await _pumpMenu(tester, () => pressed++);

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('action'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(pressed, 0);
    expect(find.byType(CommonPopupMenu), findsOneWidget);

    await tester.pumpAndSettle();
    expect(pressed, 1);
    expect(find.byType(CommonPopupMenu), findsNothing);
  });

  testWidgets('从未打开过的菜单被移除时正常释放', (tester) async {
    final visible = await _pumpRemovableMenu(tester);
    visible.value = false;
    await tester.pumpAndSettle();
    expect(find.byType(CommonPopupBox), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('嵌套 Navigator 下菜单右边缘与锚点右边缘对齐', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              Container(width: 156, color: const Color(0xFFCCCCCC)),
              Expanded(
                child: Column(
                  children: [
                    const SizedBox(height: 40),
                    Expanded(
                      child: Navigator(
                        pages: [
                          MaterialPage(
                            child: Align(
                              alignment: Alignment.topLeft,
                              child: Padding(
                                padding: const EdgeInsets.only(
                                  left: 140,
                                  top: 20,
                                ),
                                child: SizedBox(
                                  width: 36,
                                  height: 36,
                                  child: CommonPopupBox(
                                    popup: CommonPopupMenu(
                                      items: [
                                        PopupMenuItemData(
                                          label: 'action',
                                          onPressed: () {},
                                        ),
                                      ],
                                    ),
                                    targetBuilder: (open) => IconButton(
                                      padding: EdgeInsets.zero,
                                      onPressed: () => open(
                                        offset: const Offset(-12, 44),
                                      ),
                                      icon: const Icon(Icons.more_vert),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                        onDidRemovePage: (_) {},
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final btn = tester.getRect(find.byType(IconButton));
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    final menu = tester.getRect(find.byType(CommonPopupMenu));
    expect(menu.right, closeTo(btn.right, 0.01));
    expect(menu.top, closeTo(btn.bottom, 0.01));

    await tester.tapAt(const Offset(10, 590));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('菜单打开期间锚点被移除，菜单仍可正常关闭', (tester) async {
    final visible = await _pumpRemovableMenu(tester);
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    visible.value = false;
    await tester.pumpAndSettle();
    expect(find.byType(CommonPopupBox), findsNothing);
    expect(find.byType(CommonPopupMenu), findsOneWidget);

    await tester.tapAt(const Offset(10, 590));
    await tester.pumpAndSettle();
    expect(find.byType(CommonPopupMenu), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('推入菜单的同一帧锚点被移除，菜单首帧构建不报错', (tester) async {
    final visible = await _pumpRemovableMenu(tester);
    await tester.tap(find.byIcon(Icons.more_vert));
    visible.value = false;
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byType(CommonPopupMenu), findsOneWidget);

    await tester.tapAt(const Offset(10, 590));
    await tester.pumpAndSettle();
    expect(find.byType(CommonPopupMenu), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
