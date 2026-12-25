import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/modules/gamepad_ui/gamepad_detail_glitch.dart';
import 'package:mangayomi/glitch/modules/gamepad_ui/gamepad_hints_glitch.dart';
import 'package:mangayomi/glitch/modules/gamepad_ui/gamepad_ui_settings_glitch.dart';
import 'package:mangayomi/glitch/modules/main_view/duo_chrome_glitch.dart'
    show locationGlitch;
import 'package:mangayomi/glitch/services/gamepad_keyboard_glitch.dart';
import 'package:mangayomi/glitch/services/gamepad_pointer_glitch.dart';
import 'package:mangayomi/glitch/utils/locale_glitch.dart';

/// Pad-optimised UI layer drawn above the whole app on Linux:
///
/// * a per-screen button hint bar (only while a gamepad is connected),
/// * a strong focus highlight (outline + glow + pop) around the focused
///   widget, with scroll-focus sync so the focused item is brought on screen,
/// * a detail panel (title, thumbnail, info) for the focused item,
/// * the virtual mouse cursor driven by the analog sticks,
/// * pressed-button feedback on the hint bar.
///
/// Everything here is [IgnorePointer], so the layer never blocks the mouse,
/// the virtual cursor or the keyboard.
class GamepadUiOverlayGlitch extends ConsumerStatefulWidget {
  const GamepadUiOverlayGlitch({
    super.key,
    required this.router,
    required this.child,
  });

  final GoRouter router;
  final Widget child;

  @override
  ConsumerState<GamepadUiOverlayGlitch> createState() =>
      _GamepadUiOverlayGlitchState();
}

class _GamepadUiOverlayGlitchState
    extends ConsumerState<GamepadUiOverlayGlitch> {
  final GlobalKey _stackKey = GlobalKey();
  String _location = '/';
  Rect? _focusRect;
  GamepadItemDetailGlitch? _detail;
  FocusNode? _lastFocus;
  bool _refreshScheduled = false;

  @override
  void initState() {
    super.initState();
    _location = locationGlitch(widget.router);
    widget.router.routerDelegate.addListener(_onRouteChanged);
    FocusManager.instance.addListener(_onFocusChanged);
    _scheduleRefresh();
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_onRouteChanged);
    FocusManager.instance.removeListener(_onFocusChanged);
    super.dispose();
  }

  void _onRouteChanged() {
    final next = locationGlitch(widget.router);
    if (next != _location && mounted) {
      setState(() => _location = next);
    }
    _scheduleRefresh();
  }

  void _onFocusChanged() {
    _scheduleRefresh();
  }

  void _scheduleRefresh() {
    if (_refreshScheduled) return;
    _refreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshScheduled = false;
      if (mounted) _refreshFocus();
    });
  }

  void _refreshFocus() {
    final focus = FocusManager.instance.primaryFocus;
    final focusChanged = !identical(focus, _lastFocus);
    _lastFocus = focus;
    Rect? rect;
    GamepadItemDetailGlitch? detail;
    final context = focus?.context;
    if (focus != null && focus is! FocusScopeNode && context != null) {
      final box = context.findRenderObject();
      if (box is RenderBox && box.attached && box.hasSize) {
        final topLeft = box.localToGlobal(Offset.zero);
        rect = topLeft & box.size;
        final stackBox =
            _stackKey.currentContext?.findRenderObject() as RenderBox?;
        if (stackBox != null && stackBox.attached) {
          rect = rect.shift(-stackBox.localToGlobal(Offset.zero));
        }
        if (rect.width < 2 || rect.height < 2) rect = null;
      }
      detail = _detailFor(context);
    }
    if (mounted && (rect != _focusRect || detail != _detail)) {
      setState(() {
        _focusRect = rect;
        _detail = detail;
      });
    }
    if (focusChanged && context != null && context.mounted) {
      final settings = ref.read(gamepadUiSettingsProviderGlitch);
      if (GamepadGlitch.connected.value && settings.focusHighlight) {
        _revealFocused(context);
      }
    }
  }

  static GamepadItemDetailGlitch? _detailFor(BuildContext context) {
    GamepadItemDetailGlitch? detail;
    context.visitAncestorElements((element) {
      final widget = element.widget;
      if (widget is GamepadDetailScopeGlitch) {
        detail = widget.detail;
        return false;
      }
      return true;
    });
    return detail;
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
    final settings = ref.watch(gamepadUiSettingsProviderGlitch);
    final ko = context.koGlitch;
    final accent = Theme.of(context).colorScheme.primary;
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
                    if (settings.focusHighlight && _focusRect != null)
                      _FocusSpotlightGlitch(rect: _focusRect!, accent: accent),
                    if (settings.detailPanel && _detail != null)
                      Positioned(
                        right: 20,
                        bottom: settings.hintBar ? 76 : 20,
                        child: GamepadDetailPanelGlitch(detail: _detail!),
                      ),
                    if (settings.hintBar)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 16,
                        child: Center(
                          child: ValueListenableBuilder<
                            Set<GamepadHintButtonGlitch>
                          >(
                            valueListenable: GamepadGlitch.pressedGlyphs,
                            builder: (context, pressed, _) =>
                                GamepadHintBarGlitch(
                                  hints: gamepadHintsGlitch(
                                    _location,
                                    ko: ko,
                                  ),
                                  pressed: pressed,
                                ),
                          ),
                        ),
                      ),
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
    final rrect = RRect.fromRectAndRadius(
      rect.inflate(4),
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

/// Bottom hint bar: one chip per button, highlighted while pressed.
class GamepadHintBarGlitch extends StatelessWidget {
  const GamepadHintBarGlitch({
    super.key,
    required this.hints,
    required this.pressed,
  });

  final List<GamepadHintGlitch> hints;
  final Set<GamepadHintButtonGlitch> pressed;

  static bool isActive(
    GamepadHintButtonGlitch glyph,
    Set<GamepadHintButtonGlitch> pressed,
  ) =>
      pressed.contains(glyph) ||
      (glyph == GamepadHintButtonGlitch.leftStick &&
          pressed.contains(GamepadHintButtonGlitch.rightStick));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.55),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < hints.length; i++) ...[
              if (i > 0) const SizedBox(width: 12),
              _HintChipGlitch(
                hint: hints[i],
                active: isActive(hints[i].glyph, pressed),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _HintChipGlitch extends StatelessWidget {
  const _HintChipGlitch({required this.hint, required this.active});

  final GamepadHintGlitch hint;
  final bool active;

  static String glyphLabel(GamepadHintButtonGlitch glyph) => switch (glyph) {
    GamepadHintButtonGlitch.dpad => 'D-PAD',
    GamepadHintButtonGlitch.a => 'A',
    GamepadHintButtonGlitch.b => 'B',
    GamepadHintButtonGlitch.start => 'START',
    GamepadHintButtonGlitch.leftStick => 'L/R',
    GamepadHintButtonGlitch.rightStick => 'R',
    GamepadHintButtonGlitch.l3 => 'L3',
    GamepadHintButtonGlitch.r3 => 'R3',
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = active ? scheme.onPrimary : scheme.onSurfaceVariant;
    return AnimatedScale(
      scale: active ? 0.94 : 1,
      duration: const Duration(milliseconds: 90),
      curve: Curves.easeOut,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: active
                  ? scheme.primary
                  : scheme.surfaceContainerHighest.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: active
                    ? scheme.primary
                    : scheme.outlineVariant.withValues(alpha: 0.7),
              ),
            ),
            child: Text(
              glyphLabel(hint.glyph),
              style: TextStyle(
                color: fg,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                height: 1.1,
                letterSpacing: 0.2,
              ),
            ),
          ),
          const SizedBox(width: 5),
          Text(
            hint.label,
            style: TextStyle(
              color: active ? scheme.primary : scheme.onSurface,
              fontSize: 12,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}

/// Detail card for the focused item: thumbnail, title and info lines.
class GamepadDetailPanelGlitch extends StatelessWidget {
  const GamepadDetailPanelGlitch({super.key, required this.detail});

  final GamepadItemDetailGlitch detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final image = detail.image;
    return Container(
      width: 340,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.6),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (image != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image(
                image: image,
                width: 72,
                height: 108,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => Container(
                  width: 72,
                  height: 108,
                  color: scheme.surfaceContainerHighest,
                  child: Icon(
                    Icons.image_not_supported_outlined,
                    color: scheme.onSurfaceVariant,
                    size: 24,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  detail.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
                if ((detail.subtitle ?? '').isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    detail.subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.primary,
                    ),
                  ),
                ],
                for (final line in detail.lines.take(3)) ...[
                  const SizedBox(height: 3),
                  Text(
                    line,
                    maxLines: line == detail.lines.last ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.25,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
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
