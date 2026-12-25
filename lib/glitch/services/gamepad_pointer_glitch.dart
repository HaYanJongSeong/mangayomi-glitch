// GLITCH: virtual mouse pointer driven by the gamepad's analog sticks.
//
// Both sticks move an in-app cursor and the stick clicks press the mouse
// buttons (R3 = left click, L3 = right click, per the pad UI). Pointer events
// are injected through Flutter's own GestureBinding at the virtual cursor
// position, so every widget (buttons, covers, reader pages, player controls)
// reacts exactly as it does to a real mouse — without touching the desktop
// cursor or other applications, and without needing a uinput device.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:mangayomi/glitch/services/gamepad_evdev_glitch.dart';

/// Immutable snapshot of the virtual mouse pointer for the UI overlay.
class GamepadPointerStateGlitch {
  const GamepadPointerStateGlitch({
    required this.position,
    required this.visible,
    required this.leftPressed,
    required this.rightPressed,
    required this.leftStickActive,
    required this.rightStickActive,
    required this.serial,
  });

  static const initial = GamepadPointerStateGlitch(
    position: Offset(640, 360),
    visible: false,
    leftPressed: false,
    rightPressed: false,
    leftStickActive: false,
    rightStickActive: false,
    serial: 0,
  );

  final Offset position;
  final bool visible;

  /// Primary (left) mouse button — gamepad R3.
  final bool leftPressed;

  /// Secondary (right) mouse button — gamepad L3.
  final bool rightPressed;

  final bool leftStickActive;
  final bool rightStickActive;

  /// Changes on every state update, so listeners rebuild even when two
  /// identical states arrive.
  final int serial;

  @override
  bool operator ==(Object other) =>
      other is GamepadPointerStateGlitch &&
      other.position == position &&
      other.visible == visible &&
      other.leftPressed == leftPressed &&
      other.rightPressed == rightPressed &&
      other.leftStickActive == leftStickActive &&
      other.rightStickActive == rightStickActive &&
      other.serial == serial;

  @override
  int get hashCode => Object.hash(
    position,
    visible,
    leftPressed,
    rightPressed,
    leftStickActive,
    rightStickActive,
    serial,
  );
}

/// Moves an in-app cursor from the analog sticks and clicks at its position.
class GamepadPointerGlitch {
  GamepadPointerGlitch({
    this.maxSpeed = 1000,
    this.pointerId = 0x7f000001,
    this.idleHide = const Duration(seconds: 4),
    this.clickHold = const Duration(milliseconds: 60),
    this.moveInterval = const Duration(milliseconds: 16),
  });

  /// Stick deflection below this does not move the cursor.
  static const double deadzone = 0.18;

  final int pointerId;
  final Duration moveInterval;
  final double maxSpeed;
  final Duration idleHide;
  final Duration clickHold;

  final ValueNotifier<GamepadPointerStateGlitch> state =
      ValueNotifier<GamepadPointerStateGlitch>(
        GamepadPointerStateGlitch.initial,
      );

  final Map<GamepadPointerAxisGlitch, double> _axes =
      <GamepadPointerAxisGlitch, double>{
        GamepadPointerAxisGlitch.leftX: 0,
        GamepadPointerAxisGlitch.leftY: 0,
        GamepadPointerAxisGlitch.rightX: 0,
        GamepadPointerAxisGlitch.rightY: 0,
      };
  final Set<GamepadPointerButtonGlitch> _pressed =
      <GamepadPointerButtonGlitch>{};
  final Map<GamepadPointerButtonGlitch, Timer> _clickTimers =
      <GamepadPointerButtonGlitch, Timer>{};
  final Stopwatch _movementClock = Stopwatch();
  final Stopwatch _clock = Stopwatch()..start();
  Timer? _ticker;
  Timer? _hideTimer;
  Offset? _position;
  bool _visible = false;
  bool _added = false;
  bool _enabled = true;
  bool _disposed = false;
  int _serial = 0;

  @visibleForTesting
  Offset? get position => _position;

  @visibleForTesting
  void debugPlace(Offset position) {
    _position = position;
    _ensurePointerAdded();
    _show();
    _sync();
  }

  @visibleForTesting
  void debugAdvance(Duration elapsed) {
    _advance(elapsed.inMicroseconds / Duration.microsecondsPerSecond);
  }

  /// While the window is minimized the pointer ignores input and lifts any
  /// held button/stick.
  void setEnabled(bool enabled) {
    if (_disposed || _enabled == enabled) return;
    _enabled = enabled;
    if (!enabled) releaseAll();
  }

  void handleAxis(GamepadPointerAxisGlitch axis, double value) {
    if (_disposed) return;
    _axes[axis] = value.clamp(-1.0, 1.0).toDouble();
    _syncStick();
  }

  void handleButton(GamepadPointerButtonGlitch button, bool pressed) {
    if (_disposed || !_enabled) return;
    if (pressed) {
      _press(button);
    } else {
      _release(button);
    }
  }

  /// Stops movement and releases click buttons (window minimized, focus lost,
  /// device removed).
  void releaseAll() {
    for (final timer in _clickTimers.values) {
      timer.cancel();
    }
    _clickTimers.clear();
    for (final button in _pressed.toList()) {
      _dispatchUp(button);
    }
    _pressed.clear();
    for (final axis in _axes.keys.toList()) {
      _axes[axis] = 0;
    }
    _stopTicker();
    if (_visible) {
      _visible = false;
      _hideTimer?.cancel();
    }
    _sync();
  }

  void dispose() {
    if (_disposed) return;
    releaseAll();
    _disposed = true;
    _hideTimer?.cancel();
    state.dispose();
  }

  void _press(GamepadPointerButtonGlitch button) {
    _clickTimers.remove(button)?.cancel();
    if (!_pressed.add(button)) return;
    _ensurePosition();
    _ensurePointerAdded();
    _show();
    _dispatchDown(button);
    _sync();
    // Even if the release event never arrives (unplug, focus loss), lift the
    // button after a short press so a click cannot stay stuck.
    _clickTimers[button] = Timer(clickHold, () {
      _clickTimers.remove(button);
      if (_pressed.remove(button)) {
        _dispatchUp(button);
        _sync();
        _scheduleHide();
      }
    });
  }

  void _release(GamepadPointerButtonGlitch button) {
    _clickTimers.remove(button)?.cancel();
    if (!_pressed.remove(button)) return;
    _dispatchUp(button);
    _sync();
    _scheduleHide();
  }

  Offset _vector() {
    final left = Offset(
      _axes[GamepadPointerAxisGlitch.leftX]!,
      _axes[GamepadPointerAxisGlitch.leftY]!,
    );
    final right = Offset(
      _axes[GamepadPointerAxisGlitch.rightX]!,
      _axes[GamepadPointerAxisGlitch.rightY]!,
    );
    // Either stick moves the cursor; the more deflected one wins when both
    // are touched at once.
    final raw = left.distance >= right.distance ? left : right;
    final magnitude = raw.distance;
    if (magnitude <= deadzone) return Offset.zero;
    final scaled = ((magnitude - deadzone) / (1 - deadzone)).clamp(0.0, 1.0);
    final curve = math.pow(scaled, 1.6).toDouble();
    return raw / magnitude * curve;
  }

  void _syncStick() {
    final moving = _vector() != Offset.zero;
    if (moving && _enabled) {
      _show();
      if (_ticker == null) {
        _movementClock
          ..reset()
          ..start();
        _ticker = Timer.periodic(moveInterval, (_) => _tick());
      }
    } else {
      _stopTicker();
      if (!_pressed.contains(GamepadPointerButtonGlitch.primary) &&
          !_pressed.contains(GamepadPointerButtonGlitch.secondary)) {
        _scheduleHide();
      }
    }
    _sync();
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
    _movementClock.stop();
  }

  void _tick() {
    if (_disposed || !_enabled) return;
    final elapsed = _movementClock.elapsedMicroseconds;
    _movementClock.reset();
    final seconds = (elapsed <= 0 ? moveInterval.inMicroseconds : elapsed) /
        Duration.microsecondsPerSecond;
    _advance(seconds);
  }

  void _advance(double seconds) {
    if (_disposed || !_enabled) return;
    final vector = _vector();
    if (vector == Offset.zero) return;
    _ensurePosition();
    final size = _viewSize();
    const margin = 4.0;
    final current = _position!;
    final delta = vector * maxSpeed * seconds;
    final nextPos = Offset(
      (current.dx + delta.dx).clamp(margin, math.max(margin, size.width - margin)),
      (current.dy + delta.dy).clamp(margin, math.max(margin, size.height - margin)),
    );
    final applied = nextPos - current;
    if (applied == Offset.zero) return;
    _position = nextPos;
    _ensurePointerAdded();
    _dispatchHover(applied);
    _show();
    _sync();
  }

  void _show() {
    _visible = true;
    _hideTimer?.cancel();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(idleHide, () {
      if (_disposed) return;
      if (_pressed.isNotEmpty || _vector() != Offset.zero) return;
      if (!_visible) return;
      _visible = false;
      _sync();
    });
  }

  void _ensurePosition() {
    _position ??= _centerOfView();
  }

  Size _viewSize() {
    final dispatcher = PlatformDispatcher.instance;
    final view =
        dispatcher.implicitView ??
        (dispatcher.views.isEmpty ? null : dispatcher.views.first);
    if (view == null) return const Size(1280, 720);
    final ratio = view.devicePixelRatio;
    if (ratio <= 0) return const Size(1280, 720);
    final size = view.physicalSize / ratio;
    if (size.width < 1 || size.height < 1) return const Size(1280, 720);
    return size;
  }

  Offset _centerOfView() {
    final size = _viewSize();
    return Offset(size.width / 2, size.height / 2);
  }

  int get _viewId {
    final dispatcher = PlatformDispatcher.instance;
    return dispatcher.implicitView?.viewId ??
        (dispatcher.views.isEmpty ? 0 : dispatcher.views.first.viewId);
  }

  Duration get _timeStamp => _clock.elapsed;

  void _ensurePointerAdded() {
    if (_added) return;
    _added = true;
    _dispatch(
      PointerAddedEvent(
        viewId: _viewId,
        pointer: pointerId,
        kind: PointerDeviceKind.mouse,
        position: _position ?? _centerOfView(),
      ),
    );
  }

  void _dispatchHover(Offset delta) {
    _dispatch(
      PointerHoverEvent(
        viewId: _viewId,
        pointer: pointerId,
        kind: PointerDeviceKind.mouse,
        position: _position!,
        delta: delta,
        timeStamp: _timeStamp,
      ),
    );
  }

  int _buttonsFor(GamepadPointerButtonGlitch button) =>
      button == GamepadPointerButtonGlitch.primary
      ? kPrimaryButton
      : kSecondaryButton;

  void _dispatchDown(GamepadPointerButtonGlitch button) {
    _dispatch(
      PointerDownEvent(
        viewId: _viewId,
        pointer: pointerId,
        kind: PointerDeviceKind.mouse,
        position: _position!,
        buttons: _buttonsFor(button),
        timeStamp: _timeStamp,
      ),
    );
  }

  void _dispatchUp(GamepadPointerButtonGlitch button) {
    _dispatch(
      PointerUpEvent(
        viewId: _viewId,
        pointer: pointerId,
        kind: PointerDeviceKind.mouse,
        position: _position!,
        buttons: 0,
        timeStamp: _timeStamp,
      ),
    );
  }

  void _dispatch(PointerEvent event) {
    GestureBinding.instance.handlePointerEvent(event);
  }

  void _sync() {
    state.value = GamepadPointerStateGlitch(
      position: _position ?? _centerOfView(),
      visible: _visible,
      leftPressed: _pressed.contains(GamepadPointerButtonGlitch.primary),
      rightPressed: _pressed.contains(GamepadPointerButtonGlitch.secondary),
      leftStickActive: _stickActive(
        GamepadPointerAxisGlitch.leftX,
        GamepadPointerAxisGlitch.leftY,
      ),
      rightStickActive: _stickActive(
        GamepadPointerAxisGlitch.rightX,
        GamepadPointerAxisGlitch.rightY,
      ),
      serial: ++_serial,
    );
  }

  bool _stickActive(GamepadPointerAxisGlitch x, GamepadPointerAxisGlitch y) {
    final vector = Offset(_axes[x]!, _axes[y]!);
    return vector.distance > deadzone;
  }
}
