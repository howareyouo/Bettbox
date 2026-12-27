import 'package:defer_pointer/defer_pointer.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'wallpaper.dart';

enum ReorderDirection { left, right, up, down }

typedef ReorderDragMoveCallback<T> = void Function(T dragged, T target);

bool isReorderThresholdReached({
  required Offset localCenter,
  required Size targetSize,
  required ReorderDirection direction,
  required double thresholdRatio,
}) {
  assert(thresholdRatio > 0.5 && thresholdRatio < 1);
  const epsilon = 0.5;
  return switch (direction) {
    ReorderDirection.right =>
      localCenter.dx >= targetSize.width * thresholdRatio - epsilon,
    ReorderDirection.left =>
      localCenter.dx <= targetSize.width * (1 - thresholdRatio) + epsilon,
    ReorderDirection.down =>
      localCenter.dy >= targetSize.height * thresholdRatio - epsilon,
    ReorderDirection.up =>
      localCenter.dy <= targetSize.height * (1 - thresholdRatio) + epsilon,
  };
}

class ReorderMoveThrottle {
  final Duration interval;
  final DateTime Function() clock;
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);
  final Set<Object> _latchedTargets = {};

  ReorderMoveThrottle({
    this.interval = const Duration(milliseconds: 240),
    this.clock = DateTime.now,
  });

  void reset() {
    _last = DateTime.fromMillisecondsSinceEpoch(0);
    _latchedTargets.clear();
  }

  bool allow(DateTime now) {
    if (now.difference(_last) < interval) return false;
    _last = now;
    return true;
  }

  bool tryMove({
    required Object targetKey,
    required bool reached,
    required DateTime now,
  }) {
    if (!reached) {
      _latchedTargets.remove(targetKey);
      return false;
    }
    if (_latchedTargets.contains(targetKey)) return false;
    if (!allow(now)) return false;
    _latchedTargets
      ..clear()
      ..add(targetKey);
    return true;
  }
}

class ReorderDragTarget<T extends Object> extends StatelessWidget {
  final T target;
  final int crossAxisCount;
  final ReorderDragMoveCallback<T> onMove;
  final ReorderMoveThrottle throttle;
  final double thresholdRatio;
  final bool enabled;
  final Widget child;

  const ReorderDragTarget({
    super.key,
    required this.target,
    required this.onMove,
    required this.throttle,
    required this.child,
    this.crossAxisCount = 1,
    this.thresholdRatio = 0.68,
    this.enabled = true,
  });

  void _handleMove(BuildContext context, DragTargetDetails<T> details) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) return;
    final size = box.size;
    final feedbackCenter =
        details.offset + Offset(size.width / 2, size.height / 2);
    final local = box.globalToLocal(feedbackCenter);

    ReorderDirection? direction;
    if (crossAxisCount <= 1) {
      final ratioY = local.dy / size.height;
      if (ratioY >= thresholdRatio) {
        direction = ReorderDirection.down;
      } else if (ratioY <= 1 - thresholdRatio) {
        direction = ReorderDirection.up;
      }
    } else {
      final dx = local.dx - size.width / 2;
      final dy = local.dy - size.height / 2;
      final horizontal = dx.abs() >= dy.abs();
      final ratio = horizontal ? local.dx / size.width : local.dy / size.height;
      if (horizontal) {
        if (ratio >= thresholdRatio) {
          direction = ReorderDirection.right;
        } else if (ratio <= 1 - thresholdRatio) {
          direction = ReorderDirection.left;
        }
      } else {
        if (ratio >= thresholdRatio) {
          direction = ReorderDirection.down;
        } else if (ratio <= 1 - thresholdRatio) {
          direction = ReorderDirection.up;
        }
      }
    }

    if (details.data == target) return;
    if (direction == null) {
      throttle.tryMove(
        targetKey: target,
        reached: false,
        now: throttle.clock(),
      );
      return;
    }
    final reached = isReorderThresholdReached(
      localCenter: local,
      targetSize: size,
      direction: direction,
      thresholdRatio: thresholdRatio,
    );
    if (throttle.tryMove(
      targetKey: target,
      reached: reached,
      now: throttle.clock(),
    )) {
      onMove(details.data, target);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return Builder(
      builder: (context) => DragTarget<T>(
        onWillAcceptWithDetails: (_) => false,
        onMove: (details) => _handleMove(context, details),
        builder: (_, _, _) => child,
      ),
    );
  }
}

typedef ReorderFeedbackWrapper = Widget Function(Widget child);

class ReorderDraggable<T extends Object> extends StatefulWidget {
  final T data;
  final bool enabled;
  final Duration delay;
  final Widget child;
  final ReorderFeedbackWrapper? overlayWrapper;
  final VoidCallback? onDragStarted;
  final VoidCallback? onDragEnd;
  final bool immediateOnDesktop;

  const ReorderDraggable({
    super.key,
    required this.data,
    required this.child,
    this.enabled = true,
    this.immediateOnDesktop = false,
    this.delay = const Duration(milliseconds: 200),
    this.overlayWrapper,
    this.onDragStarted,
    this.onDragEnd,
  });

  @override
  State<ReorderDraggable<T>> createState() => _ReorderDraggableState<T>();
}

class _ReorderDraggableState<T extends Object>
    extends State<ReorderDraggable<T>> {
  final _childKey = GlobalKey();
  Size? _capturedSize;

  Size? get _liveSize {
    final box = _childKey.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize ? box.size : null;
  }

  void _handleDragStarted() {
    _capturedSize = _liveSize;
    widget.onDragStarted?.call();
  }

  Widget _buildFeedback() {
    final size = _capturedSize ?? _liveSize;
    final sourceContext = context;
    Widget lifted = SizedBox(
      width: size?.width,
      height: size?.height,
      child: AbsorbPointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            boxShadow: const [
              BoxShadow(
                color: Color(0x40000000),
                blurRadius: 24,
                offset: Offset(0, 10),
              ),
            ],
          ),
          child: widget.child,
        ),
      ),
    );
    final overlayWrapper = widget.overlayWrapper;
    if (overlayWrapper != null) lifted = overlayWrapper(lifted);
    lifted = WallpaperScope.capture(sourceContext)(lifted);
    return DeferredPointerHandler(
      child: Material(
        type: MaterialType.transparency,
        child: Transform.scale(scale: 1.04, child: lifted),
      ),
    );
  }

  Widget _buildPlaceholder(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AbsorbPointer(
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Opacity(opacity: 0.2, child: widget.child),
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _DashedBorderPainter(
                  color: scheme.primary.withValues(alpha: 0.65),
                  fillColor: scheme.primary.withValues(alpha: 0.06),
                  radius: 20,
                  strokeWidth: 1.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final placeholder = _buildPlaceholder(context);
    final child = KeyedSubtree(key: _childKey, child: widget.child);
    final feedback = Builder(builder: (_) => _buildFeedback());
    if (widget.immediateOnDesktop &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.linux)) {
      return Draggable<T>(
        data: widget.data,
        feedback: feedback,
        childWhenDragging: placeholder,
        onDragStarted: _handleDragStarted,
        onDragEnd: (_) => widget.onDragEnd?.call(),
        child: child,
      );
    }
    return LongPressDraggable<T>(
      data: widget.data,
      delay: widget.delay,
      feedback: feedback,
      childWhenDragging: placeholder,
      onDragStarted: _handleDragStarted,
      onDragEnd: (_) => widget.onDragEnd?.call(),
      child: child,
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  final Color color;
  final Color fillColor;
  final double radius;
  final double strokeWidth;
  final double dashLength = 6;
  final double dashGap = 4;

  const _DashedBorderPainter({
    required this.color,
    required this.fillColor,
    required this.radius,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(strokeWidth / 2);
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    canvas.drawRRect(rrect, Paint()..color = fillColor);

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    final path = Path()..addRRect(rrect);
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = distance + dashLength;
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + dashGap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter oldDelegate) =>
      color != oldDelegate.color ||
      fillColor != oldDelegate.fillColor ||
      radius != oldDelegate.radius ||
      strokeWidth != oldDelegate.strokeWidth;
}

class FlipTile extends StatefulWidget {
  final GlobalKey scopeKey;
  final Widget child;

  const FlipTile({super.key, required this.scopeKey, required this.child});

  @override
  State<FlipTile> createState() => _FlipTileState();
}

class _FlipTileState extends State<FlipTile>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
    value: 1,
  );
  late final _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );
  Offset? _last;
  Offset _from = Offset.zero;
  double? _lastScopeWidth;

  Offset get _offset =>
      Offset.lerp(_from, Offset.zero, _curve.value) ?? Offset.zero;

  @override
  void dispose() {
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _check(Duration _) {
    if (!mounted) return;
    final box = context.findRenderObject();
    final scope = widget.scopeKey.currentContext?.findRenderObject();
    if (box is! RenderBox ||
        !box.hasSize ||
        scope is! RenderBox ||
        !scope.hasSize) {
      return;
    }
    final scopeWidth = scope.size.width;
    final lastScopeWidth = _lastScopeWidth;
    _lastScopeWidth = scopeWidth;
    final position = box.localToGlobal(Offset.zero, ancestor: scope);
    if (lastScopeWidth != null && (lastScopeWidth - scopeWidth).abs() > 0.5) {
      _last = position;
      _from = Offset.zero;
      _controller.stop();
      _controller.value = 1;
      return;
    }
    final last = _last;
    _last = position;
    if (last == null || (last - position).distance < 0.5) return;
    _from = _offset + last - position;
    _controller.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback(_check);
    return AnimatedBuilder(
      animation: _curve,
      builder: (_, child) => Transform.translate(offset: _offset, child: child),
      child: widget.child,
    );
  }
}

List<String>? reorderVisibleIds(
  List<String> visibleIds, {
  required String fromId,
  required String toId,
}) {
  final source = visibleIds.indexOf(fromId);
  final target = visibleIds.indexOf(toId);
  if (source < 0 || target < 0 || source == target) return null;
  final next = [...visibleIds];
  next.insert(target, next.removeAt(source));
  return next;
}

List<T> applyVisibleOrder<T>(
  List<T> all,
  List<String> orderedVisibleIds,
  String Function(T item) idOf,
) {
  final slots = [
    for (var i = 0; i < all.length; i++)
      if (orderedVisibleIds.contains(idOf(all[i]))) i,
  ]..sort();
  final visibleQueue = [
    for (final id in orderedVisibleIds)
      all.firstWhere((item) => idOf(item) == id),
  ];
  final next = [...all];
  for (var i = 0; i < slots.length; i++) {
    next[slots[i]] = visibleQueue[i];
  }
  return next;
}
