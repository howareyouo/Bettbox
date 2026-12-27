import 'dart:math' as math;

import 'package:bett_box/common/common.dart';
import 'package:bett_box/models/common.dart';
import 'package:bett_box/state.dart';
import 'package:defer_pointer/defer_pointer.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'builder.dart';
import 'grid.dart';
import 'popup.dart';
import 'reorderable_drag.dart';

typedef EditableGridWrapper = Widget Function(Widget child);

class EditableGrid<T extends Object> extends StatefulWidget {
  final List<T> items;
  final bool editing;
  final int crossAxisCount;
  final double mainAxisSpacing;
  final double crossAxisSpacing;
  final double? mainAxisExtent;
  final Object Function(T item) keyOf;
  final int Function(T item) crossAxisCellCountOf;
  final num? Function(T item)? mainAxisCellCountOf;
  final Widget Function(BuildContext context, T item) itemBuilder;
  final bool Function(T item)? canResize;
  final ValueChanged<T>? onResize;
  final bool Function(T item)? canDelete;
  final ValueChanged<T>? onDelete;
  final void Function(T from, T to)? onMove;
  final VoidCallback? onLongPress;
  final EditableGridWrapper? overlayWrapper;

  const EditableGrid({
    super.key,
    required this.items,
    required this.editing,
    required this.crossAxisCount,
    required this.keyOf,
    required this.crossAxisCellCountOf,
    required this.itemBuilder,
    this.mainAxisSpacing = 0,
    this.crossAxisSpacing = 0,
    this.mainAxisExtent,
    this.mainAxisCellCountOf,
    this.canResize,
    this.onResize,
    this.canDelete,
    this.onDelete,
    this.onMove,
    this.onLongPress,
    this.overlayWrapper,
  });

  @override
  State<EditableGrid<T>> createState() => _EditableGridState<T>();
}

class _EditableGridState<T extends Object> extends State<EditableGrid<T>>
    with SingleTickerProviderStateMixin {
  final _gridKey = GlobalKey();
  late final _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    value: 0.5,
  );
  final _throttle = ReorderMoveThrottle();

  void _syncShake() {
    final shaking = widget.editing && !context.reduceMotion;
    if (shaking == _shake.isAnimating) return;
    if (shaking) {
      _shake.repeat(reverse: true);
    } else {
      _shake.stop();
      _shake.value = 0.5;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncShake();
  }

  @override
  void didUpdateWidget(EditableGrid<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncShake();
  }

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  void _move(T from, T to) {
    widget.onMove?.call(from, to);
  }

  Widget _buildTile(BuildContext context, T item, int index) {
    final child = widget.itemBuilder(context, item);
    if (!widget.editing) {
      final onLongPress = widget.onLongPress;
      if (onLongPress == null) return child;
      return GestureDetector(
        onLongPress: () {
          HapticFeedback.mediumImpact();
          onLongPress();
        },
        child: child,
      );
    }
    final canResize = widget.canResize?.call(item) ?? false;
    final canDelete = widget.canDelete?.call(item) ?? false;
    final onResize = widget.onResize;
    final onDelete = widget.onDelete;
    return _EditTile<T>(
      item: item,
      keyOf: widget.keyOf,
      shake: _shake,
      phase: index * 1.7,
      cells: math.max(1, widget.crossAxisCellCountOf(item)),
      onResize: canResize && onResize != null
          ? () {
              HapticFeedback.selectionClick();
              onResize(item);
            }
          : null,
      onDelete: canDelete && onDelete != null ? () => onDelete(item) : null,
      onMove: widget.onMove == null ? null : _move,
      crossAxisCount: widget.crossAxisCount,
      throttle: _throttle,
      overlayWrapper: widget.overlayWrapper,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return DeferredPointerHandler(
      child: Grid(
        key: _gridKey,
        crossAxisCount: widget.crossAxisCount,
        crossAxisSpacing: widget.crossAxisSpacing,
        mainAxisSpacing: widget.mainAxisSpacing,
        mainAxisExtent: widget.mainAxisExtent,
        children: [
          for (final (index, item) in widget.items.indexed)
            GridItem(
              key: ValueKey(widget.keyOf(item)),
              crossAxisCellCount: math.min(
                widget.crossAxisCellCountOf(item),
                widget.crossAxisCount,
              ),
              mainAxisCellCount: widget.mainAxisCellCountOf?.call(item),
              child: widget.editing
                  ? FlipTile(
                      scopeKey: _gridKey,
                      child: _buildTile(context, item, index),
                    )
                  : _buildTile(context, item, index),
            ),
        ],
      ),
    );
  }
}

class _EditTile<T extends Object> extends StatelessWidget {
  final T item;
  final Object Function(T item) keyOf;
  final Animation<double> shake;
  final double phase;
  final int cells;
  final VoidCallback? onResize;
  final VoidCallback? onDelete;
  final void Function(T from, T to)? onMove;
  final int crossAxisCount;
  final ReorderMoveThrottle throttle;
  final EditableGridWrapper? overlayWrapper;
  final Widget child;

  const _EditTile({
    required this.item,
    required this.keyOf,
    required this.shake,
    required this.phase,
    required this.cells,
    required this.onResize,
    required this.onDelete,
    required this.onMove,
    required this.crossAxisCount,
    required this.throttle,
    required this.overlayWrapper,
    required this.child,
  });

  Widget _badge(BuildContext context, IconData icon, Color color, Color fg) {
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      child: AppIcon(icon, size: 13, color: fg),
    );
  }

  Widget _buildTvTarget(
    ColorScheme colorScheme,
    Widget content,
    VoidCallback? onTap,
  ) {
    return FocusStateBuilder(
      builder: (context, focused) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: focused
              ? Border.all(color: colorScheme.primary, width: 2.5)
              : null,
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: ExcludeFocus(child: content),
        ),
      ),
    );
  }

  Widget _buildTvTile(BuildContext context, Widget content) {
    final colorScheme = context.colorScheme;
    final onResize = this.onResize;
    final onDelete = this.onDelete;
    final items = [
      if (onResize != null)
        PopupMenuItemData(
          icon: Icons.open_in_full_rounded,
          label: appLocalizations.size,
          onPressed: onResize,
        ),
      if (onDelete != null)
        PopupMenuItemData(
          icon: Icons.close_rounded,
          label: appLocalizations.delete,
          onPressed: onDelete,
        ),
    ];
    if (items.isEmpty) return _buildTvTarget(colorScheme, content, null);
    return CommonPopupBox(
      targetBuilder: (open) => _buildTvTarget(
        colorScheme,
        content,
        () => open(offset: const Offset(0, 20)),
      ),
      popup: CommonPopupMenu(items: items),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final isTv = globalState.isAndroidTV;
    final onResize = this.onResize;
    final onDelete = this.onDelete;
    final content = AbsorbPointer(child: child);
    final tappable = isTv
        ? _buildTvTile(context, content)
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onResize,
            child: content,
          );
    final decorated = Stack(
      clipBehavior: Clip.none,
      children: [
        tappable,
        if (onDelete != null)
          PositionedDirectional(
            top: -8,
            start: -8,
            child: DeferPointer(
              child: GestureDetector(
                onTap: onDelete,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: _badge(
                    context,
                    Icons.close_rounded,
                    colorScheme.error,
                    colorScheme.onError,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    final jiggle = AnimatedBuilder(
      animation: shake,
      builder: (_, child) => Transform.rotate(
        angle: math.sin(shake.value * math.pi + phase) * 0.012 / cells,
        child: child,
      ),
      child: decorated,
    );
    final onMove = this.onMove;
    if (onMove == null || isTv) return jiggle;
    return ReorderDragTarget<T>(
      target: item,
      crossAxisCount: crossAxisCount,
      throttle: throttle,
      onMove: onMove,
      child: ReorderDraggable<T>(
        data: item,
        immediateOnDesktop: true,
        overlayWrapper: overlayWrapper,
        child: jiggle,
      ),
    );
  }
}
