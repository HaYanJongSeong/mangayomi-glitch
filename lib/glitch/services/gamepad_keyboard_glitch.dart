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
import 'package:flutter/widgets.dart'
    show
        FocusManager,
        FocusNode,
        FocusScopeNode,
        ModalRoute,
        EditableText,
        EditableTextState,
        Scrollable,
        WidgetsBinding;
import 'package:mangayomi/modules/widgets/floating_nav/floating_nav_item.dart';
import 'package:mangayomi/modules/widgets/floating_nav_bar.dart'
    show dispatchBottomPad;
import 'package:mangayomi/glitch/services/gamepad_evdev_glitch.dart';
import 'package:mangayomi/glitch/services/gamepad_pointer_glitch.dart';
import 'package:mangayomi/utils/log/logger.dart';
import 'package:window_manager/window_manager.dart';

// Diagnostics are always written to the app log (visible when "Enable logs"
// is on in settings) and printed to the terminal in debug builds or when
// `MANGAYOMI_GAMEPAD_LOG=1` is set in the environment of a release build.
// Unit tests run in debug mode but do not need the stdout copy.
bool get gamepadDiagnosticsVerboseGlitch =>
    Platform.environment['MANGAYOMI_GAMEPAD_LOG'] == '1' ||
    (kDebugMode && Platform.environment['FLUTTER_TEST'] != 'true');

void gamepadLogGlitch(String message) {
  final line = '[gamepad] $message';
  AppLogger.log(line);
  if (gamepadDiagnosticsVerboseGlitch) debugPrint(line);
}

/// Logical key each gamepad control presses.
const gamepadLogicalKeysGlitch = <GamepadControlGlitch, LogicalKeyboardKey>{
  GamepadControlGlitch.up: LogicalKeyboardKey.arrowUp,
  GamepadControlGlitch.down: LogicalKeyboardKey.arrowDown,
  GamepadControlGlitch.left: LogicalKeyboardKey.arrowLeft,
  GamepadControlGlitch.right: LogicalKeyboardKey.arrowRight,
  GamepadControlGlitch.confirm: LogicalKeyboardKey.enter,
  GamepadControlGlitch.back: LogicalKeyboardKey.gameButtonB,
  GamepadControlGlitch.playPause: LogicalKeyboardKey.mediaPlayPause,
  GamepadControlGlitch.menu: LogicalKeyboardKey.gameButtonSelect,
  GamepadControlGlitch.previousTab: LogicalKeyboardKey.gameButtonLeft1,
  GamepadControlGlitch.nextTab: LogicalKeyboardKey.gameButtonRight1,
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
  GamepadControlGlitch.menu: PhysicalKeyboardKey.gameButtonSelect,
  GamepadControlGlitch.previousTab: PhysicalKeyboardKey.gameButtonLeft1,
  GamepadControlGlitch.nextTab: PhysicalKeyboardKey.gameButtonRight1,
};

int _gamepadKeyStamp = 0;

bool _focusVisibleBar() {
  final origin = FocusManager.instance.primaryFocus?.context;
  if (origin == null ||
      !origin.mounted ||
      origin.findAncestorWidgetOfExactType<EditableText>() != null) {
    return false;
  }
  final route = ModalRoute.of(origin);
  if (route == null || !route.isCurrent || !route.isFirst) {
    return false;
  }
  for (final node in FocusManager.instance.rootScope.descendants) {
    final target = node.context;
    if (target == null ||
        !target.mounted ||
        !node.canRequestFocus ||
        node.skipTraversal) {
      continue;
    }
    final item = target.findAncestorWidgetOfExactType<FloatingNavItem>();
    if (item == null ||
        !item.selected ||
        ModalRoute.of(target)?.isCurrent != true) {
      continue;
    }
    if (target.findRenderObject()?.attached != true || node.rect.isEmpty) {
      continue;
    }
    node.requestFocus();
    return true;
  }
  return false;
}

bool _hasActiveImeCompositionGlitch() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  final state = context.findAncestorStateOfType<EditableTextState>();
  if (state == null) return false;
  final composing = state.widget.controller.value.composing;
  return composing.isValid && !composing.isCollapsed;
}

bool _isGamepadKeyEventGlitch(KeyEvent event) =>
    gamepadPhysicalKeysGlitch.values.contains(event.physicalKey);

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
  // While a Korean (or any IME) composition is active in the focused text
  // field, injected pad keys must not reach text editing shortcuts: an arrow
  // commits/breaks the composition and Enter submits half a syllable. Swallow
  // the pad event and leave the IME alone until the composition settles.
  if (_isGamepadKeyEventGlitch(event) && _hasActiveImeCompositionGlitch()) {
    return true;
  }
  if (dispatchBottomPad(event)) return true;
  // ignore: deprecated_member_use
  final handler = ServicesBinding.instance.keyEventManager.keyMessageHandler;
  if (handler == null) return false;
  // ignore: deprecated_member_use
  final handled = handler(KeyMessage(<KeyEvent>[event], null));
  final origin = FocusManager.instance.primaryFocus;
  if (event is KeyDownEvent &&
      event.logicalKey == LogicalKeyboardKey.arrowDown &&
      origin != null &&
      origin is! FocusScopeNode) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (FocusManager.instance.primaryFocus != origin) return;
      final ctx = origin.context;
      if (ctx == null ||
          !ctx.mounted ||
          ctx.findAncestorWidgetOfExactType<EditableText>() != null ||
          ctx.findAncestorWidgetOfExactType<FloatingNavItem>() != null) {
        return;
      }
      final route = ModalRoute.of(ctx);
      if (route == null || !route.isCurrent || !route.isFirst) return;
      final position = Scrollable.maybeOf(ctx)?.position;
      if (position != null &&
          (position.isScrollingNotifier.value || position.extentAfter > 1)) {
        return;
      }
      _focusVisibleBar();
    });
    WidgetsBinding.instance.scheduleFrame();
  }
  return handled;
}

/// Gives the gamepad a starting point on desktop screens that never requested
/// focus: when only a focus scope is focused (no widget inside it), the first
/// direction press focuses the first focusable widget so later presses
/// traverse normally. Returns true when focus was moved.
bool focusFirstWidgetForGamepadGlitch() {
  final manager = FocusManager.instance;
  final current = manager.primaryFocus;
  if (current is! FocusScopeNode) return false;
  final seen = <FocusNode>{};
  // Prefer the scope that currently owns focus (the visible route); fall back
  // to the root scope for screens whose scope has no focusable child yet.
  for (final scope in [current, manager.rootScope]) {
    for (final node in scope.traversalDescendants) {
      if (!seen.add(node)) continue;
      if (node is FocusScopeNode ||
          node.context == null ||
          node.skipTraversal ||
          !node.canRequestFocus) {
        continue;
      }
      node.requestFocus();
      return true;
    }
  }
  return false;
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
      // Holding down crosses the nested page route even if it keeps
      // consuming arrow keys on an unrelated focus target.
      if (control == GamepadControlGlitch.down &&
          dispatch == injectGamepadKeyEventGlitch &&
          FocusManager.instance.primaryFocus?.context
                  ?.findAncestorWidgetOfExactType<FloatingNavItem>() !=
              null) {
        return;
      }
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
    final handled = dispatch(event);
    if (gamepadDiagnosticsVerboseGlitch && edge != _KeyEdge.repeat) {
      final focus = FocusManager.instance.primaryFocus;
      gamepadLogGlitch(
        'inject ${control.name} ${edge.name} -> ${logical.keyLabel} '
        'handled=$handled focus=${focus?.debugLabel ?? focus?.runtimeType}',
      );
    }
    if (!handled &&
        edge == _KeyEdge.down &&
        _isDirection(control) &&
        focusFirstWidgetForGamepadGlitch()) {
      gamepadLogGlitch(
        'no focused widget: moved focus to '
        '${FocusManager.instance.primaryFocus?.debugLabel ?? FocusManager.instance.primaryFocus?.runtimeType}',
      );
    }
  }

  static bool _isDirection(GamepadControlGlitch control) => switch (control) {
    GamepadControlGlitch.up ||
    GamepadControlGlitch.down ||
    GamepadControlGlitch.left ||
    GamepadControlGlitch.right => true,
    _ => false,
  };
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

  /// Whether at least one gamepad reader is attached (overlay visibility).
  static final ValueNotifier<bool> connected = ValueNotifier<bool>(false);

  /// Virtual mouse pointer driven by the analog sticks (R3 left click,
  /// L3 right click).
  static final GamepadPointerGlitch pointer = GamepadPointerGlitch();

  final Map<String, _ReaderHandleGlitch> _readers =
      <String, _ReaderHandleGlitch>{};
  final Set<String> _opening = <String>{};
  final Set<String> _unreadable = <String>{};
  Timer? _scanTimer;
  bool _disposed = false;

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

  String? _lastFound;
  int _minimizedDropped = 0;
  bool _windowMinimized = false;

  void _start() {
    // Like a remote control, the gamepad drives the app whenever it is on
    // screen, even if another window (chat, browser, ...) currently owns the
    // keyboard focus. Only a minimized window ignores input, so a hidden app
    // never navigates or toggles playback by itself.
    windowManager.addListener(this);
    pointer.setEnabled(true);
    gamepadLogGlitch(
      'adapter starting (diagnostics=${gamepadDiagnosticsVerboseGlitch ? 1 : 0})',
    );
    windowManager.isMinimized().then(
      (minimized) {
        if (_disposed) return;
        gamepadLogGlitch('initial window minimized=$minimized');
        _windowMinimized = minimized;
      },
      onError: (Object error) {
        gamepadLogGlitch('initial isMinimized failed: $error (assuming shown)');
      },
    );
    _scanTimer = Timer.periodic(scanInterval, (_) => _scan());
    _scan();
  }

  @override
  void onWindowFocus() {
    gamepadLogGlitch('window focus event (focused=true)');
  }

  @override
  void onWindowBlur() {
    gamepadLogGlitch('window focus event (focused=false; input stays active)');
  }

  @override
  void onWindowMinimize() {
    gamepadLogGlitch('window minimized (input paused)');
    _windowMinimized = true;
    injector.releaseAll();
    pointer.setEnabled(false);
  }

  @override
  void onWindowRestore() {
    gamepadLogGlitch('window restored (input resumed)');
    _windowMinimized = false;
    pointer.setEnabled(true);
  }

  void _updateConnected() {
    final value = _readers.isNotEmpty;
    if (connected.value != value) connected.value = value;
  }

  void _scan() {
    if (_disposed) return;
    final found = GamepadEvdevScannerGlitch.scan();
    final foundKey = found.join(',');
    if (foundKey != _lastFound) {
      _lastFound = foundKey;
      final names = found
          .map(
            (p) =>
                '${p.split('/').last}(${GamepadEvdevScannerGlitch.nameOf(p) ?? '?'})',
          )
          .join(', ');
      gamepadLogGlitch('scan found ${found.length}: $names');
    }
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
          gamepadLogGlitch('$path is not readable (no seat ACL?); skipping');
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
        onError: exits.sendPort,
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
      handle.exitsSubscription = exits.listen((message) {
        if (message is List) {
          gamepadLogGlitch(
            'reader error ${path.split('/').last}: ${message.join(' ')}',
          );
        }
        _onReaderExit(path, handle);
      });
      final name = GamepadEvdevScannerGlitch.nameOf(path) ?? 'gamepad';
      _updateConnected();
      gamepadLogGlitch('attached "$name" ($path)');
    } catch (error) {
      _opening.remove(path);
      isolate?.kill(priority: Isolate.immediate);
      events.close();
      exits.close();
      gamepadLogGlitch('could not read $path: $error');
    }
  }

  void _onMessage(dynamic message) {
    // Reader isolate could not open the device: [-2, path, errno]
    if (message is List && message.length == 3 && message[0] == -2) {
      gamepadLogGlitch(
        'reader could not open ${message[1]} (errno=${message[2]})',
      );
      return;
    }
    // Verbose raw stream from the reader isolate (MANGAYOMI_GAMEPAD_LOG=1):
    // [-1, path, type, code, value]
    if (message is List &&
        message.length == 5 &&
        message[0] == -1 &&
        message[2] is int &&
        message[3] is int &&
        message[4] is int) {
      if (gamepadDiagnosticsVerboseGlitch) {
        final path = message[1] as String;
        gamepadLogGlitch(
          'raw ${path.split('/').last} type=${message[2]} '
          'code=${(message[3] as int).toRadixString(16)} value=${message[4]}',
        );
      }
      return;
    }
    // Pointer axis from the reader isolate: [-3, axisIndex, normalisedValue]
    if (message is List &&
        message.length == 3 &&
        message[0] == -3 &&
        message[1] is int &&
        message[2] is num) {
      final index = message[1] as int;
      if (index < 0 || index >= GamepadPointerAxisGlitch.values.length) return;
      if (_windowMinimized) return;
      pointer.handleAxis(
        GamepadPointerAxisGlitch.values[index],
        (message[2] as num).toDouble(),
      );
      return;
    }
    // Pointer stick click: [-4, buttonIndex, pressed]
    if (message is List &&
        message.length == 3 &&
        message[0] == -4 &&
        message[1] is int &&
        message[2] is int) {
      final index = message[1] as int;
      if (index < 0 || index >= GamepadPointerButtonGlitch.values.length) {
        return;
      }
      if (_windowMinimized) return;
      pointer.handleButton(
        GamepadPointerButtonGlitch.values[index],
        message[2] == 1,
      );
      return;
    }
    if (message is! List || message.length != 2) return;
    final index = message[0];
    final pressed = message[1];
    if (index is! int ||
        index < 0 ||
        index >= GamepadControlGlitch.values.length) {
      return;
    }
    if (pressed is! int) return;
    final control = GamepadControlGlitch.values[index];
    final isPressed = pressed == 1;
    if (_windowMinimized) {
      _minimizedDropped++;
      if (_minimizedDropped == 1 || _minimizedDropped % 25 == 0) {
        gamepadLogGlitch(
          'ignored ${control.name} ${isPressed ? "press" : "release"}: '
          'window minimized (dropped=$_minimizedDropped)',
        );
      }
      return;
    }
    if (gamepadDiagnosticsVerboseGlitch) {
      gamepadLogGlitch(
        'control ${control.name} ${isPressed ? "press" : "release"}',
      );
    }
    injector.handleControl(control, isPressed);
  }

  void _onReaderExit(String path, _ReaderHandleGlitch handle) {
    if (_readers[path] == handle) _readers.remove(path);
    _opening.remove(path);
    handle.close();
    injector.releaseAll();
    pointer.releaseAll();
    _updateConnected();
    gamepadLogGlitch('detached ${path.split('/').last}');
  }

  void _drop(String path) {
    final handle = _readers.remove(path);
    if (handle == null) return;
    handle.close();
    injector.releaseAll();
    pointer.releaseAll();
    _updateConnected();
  }

  /// Stops reading and releases any held keys (app teardown / tests).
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
    pointer.releaseAll();
    injector.dispose();
    _updateConnected();
    if (identical(_instance, this)) _instance = null;
  }
}
