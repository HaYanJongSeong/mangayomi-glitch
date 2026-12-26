import 'package:flutter/rendering.dart' show MatrixUtils;
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/services/gamepad_keyboard_glitch.dart';
import 'package:mangayomi/glitch/services/gamepad_pointer_glitch.dart';

/// Pad UI layer drawn above the whole app on Linux while a gamepad is
/// connected:
///
/// * the strong focus highlight (outline + glow + pop) around the focused
///   widget, with scroll-focus sync so the focused item is brought on screen,
/// * the virtual mouse cursor driven by the analog sticks.
///
/// Nothing else is drawn — the app's own screens stay untouched (no hint bar,
/// no pressed-button chips, no detail card). Everything here is
/// [IgnorePointer], so the layer never blocks the mouse, the virtual cursor
/// or the keyboard.
class GamepadUiOverlayGlitch extends StatefulWidget {
  const GamepadUiOverlayGlitch({super.key, required this.child});

  final Widget child;

  @override
  State<GamepadUiOverlayGlitch> createState() => _GamepadUiOverlayGlitchState();
}

class _GamepadUiOverlayGlitchState extends State<GamepadUiOverlayGlitch>
    with WidgetsBindingObserver {
  final GlobalKey _stackKey = GlobalKey();
  Rect? _focusRect;
  FocusNode? _lastFocus;
  Size? _windowSize;
  bool _refreshScheduled = false;

  /// Last focused widget per focus scope, so closing a dialog/popup or
  /// returning from a pushed page can put the pad back where it was.
  final List<(FocusScopeNode, FocusNode)> _focusHistory = [];
  bool _sawWidgetFocus = false;
  bool _recoveryScheduled = false;
  bool _recoveringFocus = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_onFocusChanged);
    _scheduleRefresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_onFocusChanged);
    super.dispose();
  }

  /// Fullscreen toggles and window resizes change the metrics without moving
  /// focus, so the cached highlight rect would stay at the old window size.
  @override
  void didChangeMetrics() {
    _scheduleRefresh();
  }

  void _onFocusChanged() {
    final focus = FocusManager.instance.primaryFocus;
    if (focus != null &&
        focus is! FocusScopeNode &&
        focus.context?.mounted == true) {
      _sawWidgetFocus = true;
      final scope = focus.nearestScope;
      if (scope != null) {
        _focusHistory.removeWhere((e) => e.$1 == scope || e.$2 == focus);
        _focusHistory.add((scope, focus));
        if (_focusHistory.length > 8) _focusHistory.removeAt(0);
      }
    }
    _scheduleRefresh();
    _scheduleFocusRecovery();
  }

  bool _isReachableFocus(FocusNode node) {
    final context = node.context;
    if (context == null ||
        !context.mounted ||
        !node.canRequestFocus ||
        node.skipTraversal) {
      return false;
    }
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent) return false;
    final renderObject = context.findRenderObject();
    if (renderObject == null || !renderObject.attached) return false;
    if (node.rect.isEmpty) return false;
    var hidden = false;
    context.visitAncestorElements((element) {
      final widget = element.widget;
      if (widget is Offstage && widget.offstage) {
        hidden = true;
        return false;
      }
      return true;
    });
    return !hidden;
  }

  /// After a route/popup opens or closes, Flutter can leave focus on a bare
  /// [FocusScopeNode]. While a pad is connected, put focus back on the widget
  /// that had it (or the first focusable widget of the new route) so the
  /// d-pad works immediately and closing a popup returns to its trigger.
  void _scheduleFocusRecovery() {
    if (_recoveryScheduled || !_sawWidgetFocus) return;
    _recoveryScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _recoveryScheduled = false;
      if (!mounted ||
          _recoveringFocus ||
          !GamepadGlitch.connected.value) {
        return;
      }
      final focus = FocusManager.instance.primaryFocus;
      if (focus is! FocusScopeNode) return;
      FocusNode? restore;
      for (final entry in _focusHistory.reversed) {
        if (entry.$1 == focus && _isReachableFocus(entry.$2)) {
          restore = entry.$2;
          break;
        }
      }
      _recoveringFocus = true;
      try {
        if (restore != null) {
          restore.requestFocus();
        } else {
          focusFirstWidgetForGamepadGlitch();
        }
      } finally {
        _recoveringFocus = false;
      }
    });
  }

  void _scheduleRefresh() {
    if (_refreshScheduled) return;
    _refreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshScheduled = false;
      if (!mounted) return;
      _refreshFocus();
      // Observe layout changes without requesting extra frames.
      if (_lastFocus != null && _lastFocus is! FocusScopeNode) _scheduleRefresh();
    });
  }

  void _refreshFocus() {
    final focus = FocusManager.instance.primaryFocus;
    final focusChanged = !identical(focus, _lastFocus);
    _lastFocus = focus;
    Rect? rect;
    final context = focus?.context;
    if (focus != null && focus is! FocusScopeNode && context != null) {
      final box = context.findRenderObject();
      if (box is RenderBox && box.attached && box.hasSize) {
        final stack = _stackKey.currentContext?.findRenderObject();
        if (stack is RenderBox && stack.attached && stack.hasSize) {
          final bounds = MatrixUtils.transformRect(box.getTransformTo(stack), Offset.zero & box.size);
          if (bounds.isFinite && bounds.width >= 2 && bounds.height >= 2 &&
              bounds.overlaps(Offset.zero & stack.size) &&
              !(bounds.width >= stack.size.width * .98 && bounds.height >= stack.size.height * .95)) {
            rect = bounds;
          }
        }
      }
    }
    if (mounted && rect != _focusRect) {
      setState(() => _focusRect = rect);
    }
    if (focusChanged &&
        GamepadGlitch.connected.value &&
        context != null &&
        context.mounted) {
      _revealFocused(context);
    }
  }

  /// Scroll-focus sync: when the focused widget is outside its scrollable's
  /// viewport, scroll just enough to bring it in (no movement when visible).
  static void _revealFocused(BuildContext context) {
    final scrollable = Scrollable.maybeOf(context);
    if (scrollable == null) return;
    final box = context.findRenderObject();
    final viewport = scrollable.context.findRenderObject();
    if (box is! RenderBox ||
        viewport is! RenderBox ||
        !box.attached ||
        !viewport.attached ||
        !box.hasSize ||
        !viewport.hasSize) {
      return;
    }
    final center = box.localToGlobal(box.size.center(Offset.zero));
    final viewportRect =
        viewport.localToGlobal(Offset.zero) & viewport.size;
    if (viewportRect.contains(center)) return;
    final vertical =
        scrollable.axisDirection == AxisDirection.down ||
        scrollable.axisDirection == AxisDirection.up;
    final before = vertical
        ? center.dy < viewportRect.center.dy
        : center.dx < viewportRect.center.dx;
    Scrollable.ensureVisible(
      context,
      alignmentPolicy: before
          ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
          : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    // MediaQuery-driven rebuilds (fullscreen, rotation, window resize) also
    // re-measure the focused widget after the new layout has settled.
    final windowSize = MediaQuery.maybeSizeOf(context);
    if (windowSize != null && windowSize != _windowSize) {
      _windowSize = windowSize;
      _scheduleRefresh();
    }
    return Stack(
      key: _stackKey,
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: ValueListenableBuilder<bool>(
              valueListenable: GamepadGlitch.connected,
              builder: (context, connected, _) {
                if (!connected) return const SizedBox.shrink();
                return Stack(
                  children: [
                    if (_focusRect != null)
                      _FocusSpotlightGlitch(rect: _focusRect!, accent: accent),
                    ValueListenableBuilder<GamepadPointerStateGlitch>(
                      valueListenable: GamepadGlitch.pointer.state,
                      builder: (context, pointer, _) {
                        if (!pointer.visible) return const SizedBox.shrink();
                        return Positioned(
                          left: pointer.position.dx - 2,
                          top: pointer.position.dy - 2,
                          child: _GamepadCursorGlitch(
                            state: pointer,
                            accent: accent,
                          ),
                        );
                      },
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// The focus highlight: a glowing accent outline that pops in when focus
/// moves and breathes gently while it stays.
class _FocusSpotlightGlitch extends StatefulWidget {
  const _FocusSpotlightGlitch({required this.rect, required this.accent});

  final Rect rect;
  final Color accent;

  @override
  State<_FocusSpotlightGlitch> createState() => _FocusSpotlightGlitchState();
}

class _FocusSpotlightGlitchState extends State<_FocusSpotlightGlitch>
    with TickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);
  late final AnimationController _move = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
  )..value = 1;
  late RectTween _tween = RectTween(begin: widget.rect, end: widget.rect);

  @override
  void didUpdateWidget(_FocusSpotlightGlitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rect != widget.rect) {
      final current = _tween.evaluate(
        AlwaysStoppedAnimation<double>(
          Curves.easeOut.transform(_move.value),
        ),
      );
      _tween = RectTween(begin: current, end: widget.rect);
      _move.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: AnimatedBuilder(
        animation: Listenable.merge([_pulse, _move]),
        builder: (context, _) {
          final t = Curves.easeOut.transform(_move.value);
          final rect = _tween.evaluate(
            AlwaysStoppedAnimation<double>(t),
          )!;
          // A small pop: the ring starts slightly larger and settles on the
          // widget, echoing the cover lift.
          final pop = 1.0 + 0.035 * (1 - t);
          final scaled = Rect.fromCenter(
            center: rect.center,
            width: rect.width * pop,
            height: rect.height * pop,
          );
          return CustomPaint(
            painter: _FocusRingPainter(
              rect: scaled,
              accent: widget.accent,
              pulse: Curves.easeInOut.transform(_pulse.value),
            ),
          );
        },
      ),
    );
  }
}

class _FocusRingPainter extends CustomPainter {
  const _FocusRingPainter({
    required this.rect,
    required this.accent,
    required this.pulse,
  });

  final Rect rect;
  final Color accent;
  final double pulse;

  @override
  void paint(Canvas canvas, Size size) {
    final visible = rect.inflate(4).intersect((Offset.zero & size).deflate(4));
    if (visible.width < 6 || visible.height < 6) return;
    final rrect = RRect.fromRectAndRadius(
      visible,
      const Radius.circular(14),
    );
    final glow = Paint()
      ..color = accent.withValues(alpha: 0.30 + 0.25 * pulse)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 9 + 6 * pulse);
    canvas.drawRRect(rrect, glow);
    final ring = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    canvas.drawRRect(rrect, ring);
    final inner = Paint()
      ..color = Colors.white.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawRRect(rrect.deflate(2.5), inner);
  }

  @override
  bool shouldRepaint(_FocusRingPainter oldDelegate) =>
      oldDelegate.rect != rect ||
      oldDelegate.accent != accent ||
      oldDelegate.pulse != pulse;
}

/// The virtual mouse cursor (arrow) with a click ring.
class _GamepadCursorGlitch extends StatelessWidget {
  const _GamepadCursorGlitch({required this.state, required this.accent});

  final GamepadPointerStateGlitch state;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 28,
      height: 28,
      child: CustomPaint(
        painter: _CursorPainter(
          accent: accent,
          pressed: state.leftPressed || state.rightPressed,
          rightPressed: state.rightPressed,
        ),
      ),
    );
  }
}

class _CursorPainter extends CustomPainter {
  const _CursorPainter({
    required this.accent,
    required this.pressed,
    required this.rightPressed,
  });

  final Color accent;
  final bool pressed;
  final bool rightPressed;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(2, 2)
      ..lineTo(2, 20)
      ..lineTo(7, 15)
      ..lineTo(10.5, 23)
      ..lineTo(13.5, 21.7)
      ..lineTo(10, 14)
      ..lineTo(17, 14)
      ..close();
    if (pressed) {
      final ring = Paint()
        ..color = accent.withValues(alpha: 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5;
      canvas.drawCircle(const Offset(8, 8), 12, ring);
      final dot = Paint()..color = accent;
      canvas.drawCircle(const Offset(8, 8), 3, dot);
    }
    final fill = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    final outline = Paint()
      ..color = Colors.black.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, fill);
    canvas.drawPath(path, outline);
  }

  @override
  bool shouldRepaint(_CursorPainter oldDelegate) =>
      oldDelegate.pressed != pressed ||
      oldDelegate.rightPressed != rightPressed ||
      oldDelegate.accent != accent;
}
