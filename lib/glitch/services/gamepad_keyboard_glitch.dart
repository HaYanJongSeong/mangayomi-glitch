// GLITCH: Linux gamepad → HardwareKeyboard adapter.
//
// A gamepad press is turned into the same logical key a keyboard/remote would
// send (arrows for d-pad/left stick, Enter for A, gameButtonB for B,
// mediaPlayPause for Start) and injected through Flutter's global key path:
// HardwareKeyboard records the pressed state and FocusManager dispatches the
// event to the focused node and its ancestors — the exact path a real key
// takes. Existing arrows/Enter/dialog/player/reader/TV navigation therefore
// keeps working unchanged, and no screen needs gamepad-specific code.
//
// Injected events use their own physical key ids (see
// [gamepadPhysicalKeysGlitch]) so a real keyboard key and a gamepad key for
// the same logical arrow stay independent in HardwareKeyboard's pressed map.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mangayomi/glitch/services/gamepad_evdev_glitch.dart';
import 'package:mangayomi/utils/log/logger.dart';
import 'package:window_manager/window_manager.dart';

/// Logical key each gamepad control presses.
const gamepadLogicalKeysGlitch = <GamepadControlGlitch, LogicalKeyboardKey>{
  GamepadControlGlitch.up: LogicalKeyboardKey.arrowUp,
  GamepadControlGlitch.down: LogicalKeyboardKey.arrowDown,
  GamepadControlGlitch.left: LogicalKeyboardKey.arrowLeft,
  GamepadControlGlitch.right: LogicalKeyboardKey.arrowRight,
  GamepadControlGlitch.confirm: LogicalKeyboardKey.enter,
  GamepadControlGlitch.back: LogicalKeyboardKey.gameButtonB,
  GamepadControlGlitch.playPause: LogicalKeyboardKey.mediaPlayPause,
};

/// Synthetic physical ids for injected events. The `0x0067` prefix does not
/// collide with real HID keyboard usages (0x0007....), Android key ids
/// (0x0005....) or any other platform key id, so HardwareKeyboard never
/// confuses a gamepad press with a held physical key.
const gamepadPhysicalKeysGlitch = <GamepadControlGlitch, PhysicalKeyboardKey>{
  GamepadControlGlitch.up: PhysicalKeyboardKey(0x0067616d0001),
  GamepadControlGlitch.down: PhysicalKeyboardKey(0x0067616d0002),
  GamepadControlGlitch.left: PhysicalKeyboardKey(0x0067616d0003),
  GamepadControlGlitch.right: PhysicalKeyboardKey(0x0067616d0004),
  GamepadControlGlitch.confirm: PhysicalKeyboardKey(0x0067616d0005),
  GamepadControlGlitch.back: PhysicalKeyboardKey(0x0067616d0006),
  GamepadControlGlitch.playPause: PhysicalKeyboardKey(0x0067616d0007),
};

int _gamepadKeyStamp = 0;

/// Injects [event] the way the engine delivers a native key: first update
/// [HardwareKeyboard]'s state (and its global handlers), then hand the event
/// to the FocusManager's key-message handler through `KeyEventManager`, which
/// is the same `keyMessageHandler` the engine's key messages reach.
///
/// `KeyMessage` / `keyMessageHandler` are deprecated in Flutter (the legacy
/// key-message envelope), but the FocusManager still registers its handler
/// there and that is the only app-side entry into the focus traversal /
/// Shortcuts pipeline. Keeping the call in this one function makes a future
/// API migration local.
bool injectGamepadKeyEventGlitch(KeyEvent event) {
  HardwareKeyboard.instance.handleKeyEvent(event);
  // ignore: deprecated_member_use
  final handler = ServicesBinding.instance.keyEventManager.keyMessageHandler;
  if (handler == null) return false;
  // ignore: deprecated_member_use
  return handler(KeyMessage(<KeyEvent>[event], null));
}

enum _KeyEdge { down, repeat, up }

/// Turns press/release controls into key events, adding keyboard-style
/// repeats while a direction is held. Confirm/back/play do not repeat, so a
/// held button never activates twice or pops two routes.
class GamepadKeyInjectorGlitch {
  GamepadKeyInjectorGlitch({
    this.dispatch = injectGamepadKeyEventGlitch,
    this.repeatDelay = const Duration(milliseconds: 400),
    this.repeatInterval = const Duration(milliseconds: 100),
  });

  final bool Function(KeyEvent event) dispatch;
  final Duration repeatDelay;
  final Duration repeatInterval;

  final Set<GamepadControlGlitch> _pressed = <GamepadControlGlitch>{};
  final Map<GamepadControlGlitch, Timer> _repeats =
      <GamepadControlGlitch, Timer>{};
  bool _disposed = false;

  /// Controls currently held down after handling events.
  @visibleForTesting
  Set<GamepadControlGlitch> get pressedControls => Set.unmodifiable(_pressed);

  void handle(GamepadInputEventGlitch event) =>
      handleControl(event.control, event.pressed);

  void handleControl(GamepadControlGlitch control, bool pressed) {
    if (_disposed) return;
    if (pressed) {
      if (!_pressed.add(control)) return;
      _emit(control, _KeyEdge.down);
      if (_repeatsWhileHeld(control)) _scheduleRepeat(control);
    } else {
      if (!_pressed.remove(control)) return;
      _repeats.remove(control)?.cancel();
      _emit(control, _KeyEdge.up);
    }
  }

  /// Releases every held control (e.g. the gamepad was unplugged mid-press).
  void releaseAll() {
    for (final control in _pressed.toList()) {
      _repeats.remove(control)?.cancel();
      _emit(control, _KeyEdge.up);
    }
    _pressed.clear();
  }

  void dispose() {
    if (_disposed) return;
    releaseAll();
    _disposed = true;
  }

  static bool _repeatsWhileHeld(GamepadControlGlitch control) =>
      switch (control) {
        GamepadControlGlitch.up ||
        GamepadControlGlitch.down ||
        GamepadControlGlitch.left ||
        GamepadControlGlitch.right => true,
        _ => false,
      };

  void _scheduleRepeat(GamepadControlGlitch control) {
    _repeats[control]?.cancel();
    _repeats[control] = Timer(repeatDelay, () {
      if (_disposed || !_pressed.contains(control)) return;
      _emit(control, _KeyEdge.repeat);
      _repeats[control] = Timer.periodic(repeatInterval, (_) {
        if (_disposed || !_pressed.contains(control)) {
          _repeats.remove(control)?.cancel();
          return;
        }
        _emit(control, _KeyEdge.repeat);
      });
    });
  }

  void _emit(GamepadControlGlitch control, _KeyEdge edge) {
    final logical = gamepadLogicalKeysGlitch[control]!;
    final physical = gamepadPhysicalKeysGlitch[control]!;
    final timeStamp = Duration(microseconds: ++_gamepadKeyStamp);
    final KeyEvent event = switch (edge) {
      _KeyEdge.down => KeyDownEvent(
        physicalKey: physical,
        logicalKey: logical,
        timeStamp: timeStamp,
      ),
      _KeyEdge.repeat => KeyRepeatEvent(
        physicalKey: physical,
        logicalKey: logical,
        timeStamp: timeStamp,
      ),
      _KeyEdge.up => KeyUpEvent(
        physicalKey: physical,
        logicalKey: logical,
        timeStamp: timeStamp,
      ),
    };
    dispatch(event);
  }
}

class _ReaderHandleGlitch {
  _ReaderHandleGlitch(this.isolate, this.events, this.exits);

  final Isolate isolate;
  final ReceivePort events;
  final ReceivePort exits;
  StreamSubscription<dynamic>? eventsSubscription;
  StreamSubscription<dynamic>? exitsSubscription;
  bool closed = false;

  void close() {
    if (closed) return;
    closed = true;
    eventsSubscription?.cancel();
    exitsSubscription?.cancel();
    events.close();
    exits.close();
    isolate.kill(priority: Isolate.immediate);
  }
}

/// The Linux-only app-wide gamepad adapter.
///
/// Scans `/dev/input` every [scanInterval] for evdev gamepads, keeps one
/// reader isolate per device (hotplug handled both ways), and forwards its
/// control transitions to [injector]. Started once from post-launch; inert on
/// other platforms and when `MANGAYOMI_GAMEPAD=0` is in the environment.
class GamepadGlitch with WindowListener {
  GamepadGlitch._() : injector = GamepadKeyInjectorGlitch();

  static GamepadGlitch? _instance;

  /// The running adapter, or null when not started / not supported.
  static GamepadGlitch? get instance => _instance;

  /// Linux desktop unless explicitly disabled with `MANGAYOMI_GAMEPAD=0`.
  static bool get supported =>
      !kIsWeb &&
      Platform.isLinux &&
      Platform.environment['MANGAYOMI_GAMEPAD'] != '0';

  final GamepadKeyInjectorGlitch injector;
  final Duration scanInterval = const Duration(seconds: 2);
  final Map<String, _ReaderHandleGlitch> _readers =
      <String, _ReaderHandleGlitch>{};
  final Set<String> _opening = <String>{};
  final Set<String> _unreadable = <String>{};
  Timer? _scanTimer;
  bool _disposed = false;
  bool _windowFocused = true;

  /// Event device paths currently being read (for diagnostics/tests).
  Iterable<String> get readerPaths => _readers.keys;

  /// Starts the singleton adapter; returns null when unsupported.
  static GamepadGlitch? start() {
    if (_instance != null) return _instance;
    if (!supported) return null;
    final adapter = GamepadGlitch._();
    _instance = adapter;
    adapter._start();
    return adapter;
  }

  void _start() {
    // Like a real keyboard, gamepad keys only act while the window is focused;
    // losing focus also lifts anything held so no arrow stays stuck down.
    windowManager.addListener(this);
    windowManager.isFocused().then((focused) {
      if (!_disposed) _windowFocused = focused;
    }, onError: (Object _) {});
    _scanTimer = Timer.periodic(scanInterval, (_) => _scan());
    _scan();
  }

  @override
  void onWindowFocus() => _windowFocused = true;

  @override
  void onWindowBlur() {
    _windowFocused = false;
    injector.releaseAll();
  }

  void _scan() {
    if (_disposed) return;
    final found = GamepadEvdevScannerGlitch.scan();
    for (final path in _readers.keys.toList()) {
      if (!found.contains(path)) _drop(path);
    }
    _unreadable.removeWhere((path) => !found.contains(path));
    for (final path in found) {
      if (_readers.containsKey(path) || _opening.contains(path)) continue;
      // Gamepads get a logind uaccess ACL for the active seat. Without it the
      // device can still be enumerated by sysfs but not opened: skip it here
      // instead of spawning an isolate that immediately exits, every rescan.
      if (!_canOpen(path)) {
        if (_unreadable.add(path)) {
          AppLogger.log(
            '[gamepad] $path is not readable (no seat ACL?); skipping',
          );
        }
        continue;
      }
      _unreadable.remove(path);
      unawaited(_open(path));
    }
  }

  static bool _canOpen(String path) {
    try {
      final file = File(path).openSync();
      file.closeSync();
      return true;
    } on FileSystemException {
      return false;
    }
  }

  Future<void> _open(String path) async {
    _opening.add(path);
    final events = ReceivePort();
    final exits = ReceivePort();
    Isolate? isolate;
    try {
      isolate = await spawnGamepadEvdevReaderGlitch(
        eventPath: path,
        sendPort: events.sendPort,
        onExit: exits.sendPort,
      );
      if (_disposed || !_opening.remove(path)) {
        isolate.kill(priority: Isolate.immediate);
        events.close();
        exits.close();
        return;
      }
      final handle = _ReaderHandleGlitch(isolate, events, exits);
      _readers[path] = handle;
      handle.eventsSubscription = events.listen(_onMessage);
      handle.exitsSubscription = exits.listen(
        (_) => _onReaderExit(path, handle),
      );
      final name = GamepadEvdevScannerGlitch.nameOf(path) ?? 'gamepad';
      AppLogger.log('[gamepad] attached "$name" ($path)');
      if (kDebugMode) debugPrint('[gamepad] attached "$name" ($path)');
    } catch (error) {
      _opening.remove(path);
      isolate?.kill(priority: Isolate.immediate);
      events.close();
      exits.close();
      AppLogger.log(
        '[gamepad] could not read $path: $error',
        logLevel: LogLevel.error,
      );
    }
  }

  void _onMessage(dynamic message) {
    if (!_windowFocused) return;
    if (message is! List || message.length != 2) return;
    final index = message[0];
    final pressed = message[1];
    if (index is! int ||
        index < 0 ||
        index >= GamepadControlGlitch.values.length) {
      return;
    }
    if (pressed is! int) return;
    injector.handleControl(GamepadControlGlitch.values[index], pressed == 1);
  }

  void _onReaderExit(String path, _ReaderHandleGlitch handle) {
    if (_readers[path] == handle) _readers.remove(path);
    _opening.remove(path);
    handle.close();
    injector.releaseAll();
    AppLogger.log('[gamepad] detached $path');
  }

  void _drop(String path) {
    final handle = _readers.remove(path);
    if (handle == null) return;
    handle.close();
    injector.releaseAll();
  }

  /// Stops reading and releases any held keys. Tests / app teardown only.
  @visibleForTesting
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    windowManager.removeListener(this);
    _scanTimer?.cancel();
    for (final handle in _readers.values.toList()) {
      handle.close();
    }
    _readers.clear();
    _opening.clear();
    injector.dispose();
    if (identical(_instance, this)) _instance = null;
  }
}
