// GLITCH: in-app Linux gamepad (evdev) reader for the TV-style navigation
// keys the app already understands (arrows / select / back / play-pause).
//
// Reads the kernel's evdev event nodes directly (`/dev/input/event*`) instead
// of going through GTK key events, SDL or Steam Input. Devices are discovered
// by their gamepad button capabilities in sysfs (BTN_JOYSTICK..BTN_GAMEPAD),
// so keyboards, mice, touchpads and the app's own uinput tools are never
// opened. Each gamepad is read on its own isolate with blocking `read(2)`;
// abs ranges come from EVIOCGABS so both signed 16-bit sticks (xpad) and
// 0..255 sticks (hid-playstation etc.) normalise the same way.
//
// This file is pure Dart (dart:ffi + dart:isolate): no Flutter imports, so the
// decoder can be unit-tested without a widget binding and probed with the Dart
// CLI.
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart' as pffi;

/// The controls a gamepad contributes to the app's key navigation.
enum GamepadControlGlitch {
  up,
  down,
  left,
  right,
  confirm,
  back,
  playPause,
  menu,
  previousTab,
  nextTab,
}

/// Analog stick axes that drive the virtual mouse pointer.
enum GamepadPointerAxisGlitch { leftX, leftY, rightX, rightY }

/// Analog stick click buttons. [primary] is R3 (left mouse click) and
/// [secondary] is L3 (right mouse click), the mapping the pad UI documents.
enum GamepadPointerButtonGlitch { primary, secondary }

/// One pointer change decoded from evdev: an axis value or a stick click.
class GamepadPointerEventGlitch {
  const GamepadPointerEventGlitch.axis(this.axis, this.value)
    : button = null,
      pressed = false;

  const GamepadPointerEventGlitch.button(this.button, this.pressed)
    : axis = null,
      value = 0;

  final GamepadPointerAxisGlitch? axis;

  /// Normalised stick deflection, -1 (minimum) .. 1 (maximum).
  final double value;
  final GamepadPointerButtonGlitch? button;
  final bool pressed;

  @override
  bool operator ==(Object other) =>
      other is GamepadPointerEventGlitch &&
      other.axis == axis &&
      other.value == value &&
      other.button == button &&
      other.pressed == pressed;

  @override
  int get hashCode => Object.hash(axis, value, button, pressed);

  @override
  String toString() => axis != null
      ? 'GamepadPointerEventGlitch.axis($axis, $value)'
      : 'GamepadPointerEventGlitch.button($button, $pressed)';
}

/// One press / release transition of a [GamepadControlGlitch].
class GamepadInputEventGlitch {
  const GamepadInputEventGlitch(this.control, this.pressed);

  final GamepadControlGlitch control;
  final bool pressed;

  @override
  bool operator ==(Object other) =>
      other is GamepadInputEventGlitch &&
      other.control == control &&
      other.pressed == pressed;

  @override
  int get hashCode => Object.hash(control, pressed);

  @override
  String toString() => 'GamepadInputEventGlitch($control, $pressed)';
}

/// evdev type / code values used by gamepads (`linux/input-event-codes.h`).
abstract final class GamepadEvdevCodeGlitch {
  static const evKey = 0x01;
  static const evAbs = 0x03;

  static const absX = 0x00;
  static const absY = 0x01;
  static const absRx = 0x03;
  static const absRy = 0x04;
  static const absHat0X = 0x10;
  static const absHat0Y = 0x11;

  /// BTN_SOUTH / BTN_A — the primary (A / ✕) button.
  static const btnSouth = 0x130;

  /// BTN_EAST / BTN_B — the cancel/back (B / ○) button.
  static const btnEast = 0x131;

  /// BTN_START — the play/pause (Start / Options) button.
  static const btnStart = 0x13b;

  /// BTN_THUMBL / BTN_THUMBR — left and right stick clicks (L3 / R3).
  static const btnThumbL = 0x13d;
  static const btnThumbR = 0x13e;

  static const btnDpadUp = 0x220;
  static const btnDpadDown = 0x221;
  static const btnDpadLeft = 0x222;
  static const btnDpadRight = 0x223;

  /// First and last code of the joystick/gamepad key range.
  static const gamepadKeyMin = 0x120;
  static const gamepadKeyMax = 0x13f;
}

/// A decoded `struct input_event` (event type, code, value).
class GamepadRawEventGlitch {
  const GamepadRawEventGlitch({
    required this.type,
    required this.code,
    required this.value,
  });

  final int type;
  final int code;
  final int value;
}

/// Decodes one `struct input_event` from [bytes] at [offset].
///
/// The kernel struct is `struct timeval time; __u16 type; __u16 code;
/// __s32 value;` in the host byte order, so only the timeval size differs
/// between 64-bit (16 bytes) and 32-bit (8 bytes) platforms.
GamepadRawEventGlitch? parseGamepadInputEventGlitch(
  Uint8List bytes, {
  int offset = 0,
  int timevalSize = 16,
}) {
  final end = offset + timevalSize + 8;
  if (end > bytes.length) return null;
  final data = ByteData.sublistView(bytes, offset, end);
  return GamepadRawEventGlitch(
    type: data.getUint16(timevalSize, Endian.host),
    code: data.getUint16(timevalSize + 2, Endian.host),
    value: data.getInt32(timevalSize + 4, Endian.host),
  );
}

/// Axis range from `EVIOCGABS`; normalises either signed or unsigned sticks.
class GamepadAbsInfoGlitch {
  const GamepadAbsInfoGlitch({required this.minimum, required this.maximum});

  static const signed16 = GamepadAbsInfoGlitch(minimum: -32768, maximum: 32767);

  final int minimum;
  final int maximum;

  /// -1 (minimum), 0 (centre), 1 (maximum).
  double normalize(int value) {
    final span = maximum - minimum;
    if (span <= 0) return 0;
    final centre = (maximum + minimum) / 2;
    final normalised = ((value - centre) / (span / 2)).clamp(-1.0, 1.0);
    return normalised.toDouble();
  }
}

/// Turns raw evdev events of one device into semantic control transitions
/// and virtual-mouse pointer changes.
///
/// D-pad buttons and ABS_HAT0X/Y are merged into one set of active directions:
/// releasing one source keeps the direction held while another still points
/// there. The analog sticks no longer move focus — they drive the virtual
/// mouse ([handlePointerEvent]) and their clicks are the mouse buttons.
class GamepadEvdevDecoderGlitch {
  GamepadEvdevDecoderGlitch({Map<int, GamepadAbsInfoGlitch> absInfo = const {}})
    : _absInfo = {
        GamepadEvdevCodeGlitch.absX: GamepadAbsInfoGlitch.signed16,
        GamepadEvdevCodeGlitch.absY: GamepadAbsInfoGlitch.signed16,
        GamepadEvdevCodeGlitch.absRx: GamepadAbsInfoGlitch.signed16,
        GamepadEvdevCodeGlitch.absRy: GamepadAbsInfoGlitch.signed16,
        ...absInfo,
      };

  final Map<int, GamepadAbsInfoGlitch> _absInfo;
  final Set<int> _buttons = <int>{};
  final Map<int, int> _axes = <int, int>{};
  Set<GamepadControlGlitch> _active = <GamepadControlGlitch>{};
  final Map<GamepadPointerAxisGlitch, double> _pointerAxes =
      <GamepadPointerAxisGlitch, double>{};
  final Set<GamepadPointerButtonGlitch> _pointerButtons =
      <GamepadPointerButtonGlitch>{};

  /// Controls currently held down on this device.
  Set<GamepadControlGlitch> get active => Set.unmodifiable(_active);

  /// Stick click buttons currently held down on this device.
  Set<GamepadPointerButtonGlitch> get pointerButtons =>
      Set.unmodifiable(_pointerButtons);

  List<GamepadInputEventGlitch> handleEvent({
    required int type,
    required int code,
    required int value,
  }) {
    if (type == GamepadEvdevCodeGlitch.evKey) {
      if (value != 0) {
        _buttons.add(code);
      } else {
        _buttons.remove(code);
      }
    } else if (type == GamepadEvdevCodeGlitch.evAbs) {
      if (code != GamepadEvdevCodeGlitch.absX &&
          code != GamepadEvdevCodeGlitch.absY &&
          code != GamepadEvdevCodeGlitch.absHat0X &&
          code != GamepadEvdevCodeGlitch.absHat0Y) {
        return const [];
      }
      _axes[code] = value;
    } else {
      return const [];
    }
    return _emitTransitions(_computeActive());
  }

  /// Releases every held control (used when a device disappears).
  List<GamepadInputEventGlitch> reset() {
    _buttons.clear();
    _axes.clear();
    return _emitTransitions(const <GamepadControlGlitch>{});
  }

  /// Decodes the analog sticks and stick clicks into pointer changes.
  ///
  /// Axes are normalised with the same EVIOCGABS ranges as the controls, so
  /// signed 16-bit (xpad) and 0..255 sticks read alike. Small jitter below
  /// 0.004 is ignored. R3 is the primary (left) mouse button, L3 is the
  /// secondary (right) one.
  List<GamepadPointerEventGlitch> handlePointerEvent({
    required int type,
    required int code,
    required int value,
  }) {
    if (type == GamepadEvdevCodeGlitch.evAbs) {
      final axis = switch (code) {
        GamepadEvdevCodeGlitch.absX => GamepadPointerAxisGlitch.leftX,
        GamepadEvdevCodeGlitch.absY => GamepadPointerAxisGlitch.leftY,
        GamepadEvdevCodeGlitch.absRx => GamepadPointerAxisGlitch.rightX,
        GamepadEvdevCodeGlitch.absRy => GamepadPointerAxisGlitch.rightY,
        _ => null,
      };
      if (axis == null) return const [];
      final info = _absInfo[code] ?? GamepadAbsInfoGlitch.signed16;
      final normalised = info.normalize(value);
      final previous = _pointerAxes[axis] ?? 0;
      if ((normalised - previous).abs() < 0.004) return const [];
      _pointerAxes[axis] = normalised;
      return [GamepadPointerEventGlitch.axis(axis, normalised)];
    }
    if (type == GamepadEvdevCodeGlitch.evKey) {
      final button = switch (code) {
        GamepadEvdevCodeGlitch.btnThumbR => GamepadPointerButtonGlitch.primary,
        GamepadEvdevCodeGlitch.btnThumbL =>
          GamepadPointerButtonGlitch.secondary,
        _ => null,
      };
      if (button == null) return const [];
      final down = value != 0;
      if (down == _pointerButtons.contains(button)) return const [];
      if (down) {
        _pointerButtons.add(button);
      } else {
        _pointerButtons.remove(button);
      }
      return [GamepadPointerEventGlitch.button(button, down)];
    }
    return const [];
  }

  /// Centre the sticks and lift any stick click still held (device gone).
  List<GamepadPointerEventGlitch> resetPointer() {
    final events = <GamepadPointerEventGlitch>[];
    for (final axis in GamepadPointerAxisGlitch.values) {
      if ((_pointerAxes.remove(axis) ?? 0) != 0) {
        events.add(GamepadPointerEventGlitch.axis(axis, 0));
      }
    }
    for (final button in _pointerButtons.toList()) {
      events.add(GamepadPointerEventGlitch.button(button, false));
    }
    _pointerButtons.clear();
    return events;
  }

  List<GamepadInputEventGlitch> _emitTransitions(
    Set<GamepadControlGlitch> next,
  ) {
    final events = <GamepadInputEventGlitch>[];
    for (final control in GamepadControlGlitch.values) {
      if (_active.contains(control) && !next.contains(control)) {
        events.add(GamepadInputEventGlitch(control, false));
      }
    }
    for (final control in GamepadControlGlitch.values) {
      if (!_active.contains(control) && next.contains(control)) {
        events.add(GamepadInputEventGlitch(control, true));
      }
    }
    _active = next;
    return events;
  }

  Set<GamepadControlGlitch> _computeActive() {
    final active = <GamepadControlGlitch>{};
    if (_buttons.contains(0x13a)) active.add(GamepadControlGlitch.menu);
    if (_buttons.contains(0x136)) active.add(GamepadControlGlitch.previousTab);
    if (_buttons.contains(0x137)) active.add(GamepadControlGlitch.nextTab);
    if (_buttons.contains(GamepadEvdevCodeGlitch.btnSouth)) {
      active.add(GamepadControlGlitch.confirm);
    }
    if (_buttons.contains(GamepadEvdevCodeGlitch.btnEast)) {
      active.add(GamepadControlGlitch.back);
    }
    if (_buttons.contains(GamepadEvdevCodeGlitch.btnStart)) {
      active.add(GamepadControlGlitch.playPause);
    }
    if (_buttons.contains(GamepadEvdevCodeGlitch.btnDpadUp)) {
      active.add(GamepadControlGlitch.up);
    }
    if (_buttons.contains(GamepadEvdevCodeGlitch.btnDpadDown)) {
      active.add(GamepadControlGlitch.down);
    }
    if (_buttons.contains(GamepadEvdevCodeGlitch.btnDpadLeft)) {
      active.add(GamepadControlGlitch.left);
    }
    if (_buttons.contains(GamepadEvdevCodeGlitch.btnDpadRight)) {
      active.add(GamepadControlGlitch.right);
    }

    final hatX = _axes[GamepadEvdevCodeGlitch.absHat0X] ?? 0;
    if (hatX < 0) {
      active.add(GamepadControlGlitch.left);
    } else if (hatX > 0) {
      active.add(GamepadControlGlitch.right);
    }
    final hatY = _axes[GamepadEvdevCodeGlitch.absHat0Y] ?? 0;
    if (hatY < 0) {
      active.add(GamepadControlGlitch.up);
    } else if (hatY > 0) {
      active.add(GamepadControlGlitch.down);
    }
    return active;
  }
}

/// Finds readable evdev gamepads via sysfs capabilities.
abstract final class GamepadEvdevScannerGlitch {
  static final _eventName = RegExp(r'^event\d+$');

  /// Whether a sysfs `capabilities/key` bitmap contains a joystick/gamepad
  /// button. The kernel prints the bitmap highest word first, each word in
  /// hex; codes 0x120..0x13f all live in word 4. Combined with
  /// [hasGamepadAxesGlitch] this rejects keyboards, mice and uinput
  /// "keyboard+mouse" aggregate devices (which also set extra button bits but
  /// have no ABS axes).
  static bool hasGamepadButtonsGlitch(String keyBitmap) => _bitmapHasAny(
    keyBitmap,
    Iterable<int>.generate(
      GamepadEvdevCodeGlitch.gamepadKeyMax -
          GamepadEvdevCodeGlitch.gamepadKeyMin +
          1,
      (i) => GamepadEvdevCodeGlitch.gamepadKeyMin + i,
    ),
  );

  /// Whether a sysfs `capabilities/abs` bitmap has the left stick or hat axes.
  static bool hasGamepadAxesGlitch(String absBitmap) => _bitmapHasAny(
    absBitmap,
    const [0x00, 0x01, 0x10, 0x11], // ABS_X, ABS_Y, ABS_HAT0X, ABS_HAT0Y
  );

  static bool _bitmapHasAny(String bitmap, Iterable<int> codes) {
    final words = bitmap
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList()
        .reversed
        .toList();
    if (words.isEmpty) return false;
    final parsed = <int, BigInt>{};
    for (final code in codes) {
      final wordIndex = code ~/ 64;
      if (words.length <= wordIndex) continue;
      final word = parsed[wordIndex] ??= () {
        try {
          return BigInt.parse(words[wordIndex], radix: 16);
        } on FormatException {
          return BigInt.zero;
        }
      }();
      if (((word >> (code % 64)) & BigInt.one) == BigInt.one) return true;
    }
    return false;
  }

  /// Event device paths (`/dev/input/eventN`) that are gamepads.
  static List<String> scan({
    String devInput = '/dev/input',
    String sysInput = '/sys/class/input',
  }) {
    final dir = Directory(devInput);
    if (!dir.existsSync()) return const [];
    final paths = <String>[];
    List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } on FileSystemException {
      return const [];
    }
    for (final entry in entries) {
      final name = entry.path.split('/').last;
      if (!_eventName.hasMatch(name)) continue;
      final base = '$sysInput/$name/device/capabilities';
      try {
        final key = File('$base/key').readAsStringSync();
        if (!hasGamepadButtonsGlitch(key)) continue;
        final abs = File('$base/abs').readAsStringSync();
        if (!hasGamepadAxesGlitch(abs)) continue;
      } on FileSystemException {
        continue;
      }
      paths.add(entry.path);
    }
    paths.sort();
    return paths;
  }

  /// Human name of an event device (`Microsoft X-Box 360 pad`), for logs.
  static String? nameOf(
    String eventPath, {
    String sysInput = '/sys/class/input',
  }) {
    final name = eventPath.split('/').last;
    try {
      return File('$sysInput/$name/device/name').readAsStringSync().trim();
    } on FileSystemException {
      return null;
    }
  }
}

/// Arguments sent to [gamepadEvdevReaderMainGlitch].
class GamepadEvdevReaderArgsGlitch {
  const GamepadEvdevReaderArgsGlitch(this.eventPath, this.sendPort);

  final String eventPath;
  final SendPort sendPort;
}

const int _oCloexec = 0x80000;
const int _inputAbsInfoSize = 24; // 6 * s32
const int _pollIn = 0x001;
const int _pollErr = 0x008;
const int _pollHup = 0x010;
const int _pollNval = 0x020;
const int _eintr = 4;

/// How long the reader isolate waits for input before giving the VM a chance
/// to interrupt it (isolate kill / app shutdown).
const int _pollTimeoutMs = 250;

int _eviocgabs(int axis) =>
    (2 << 30) | (_inputAbsInfoSize << 16) | (0x45 << 8) | (0x40 + axis);

class _LibcGlitch {
  _LibcGlitch(this._lib);

  final ffi.DynamicLibrary _lib;

  static _LibcGlitch? _instance;

  static _LibcGlitch get instance => _instance ??= _LibcGlitch._load();

  static _LibcGlitch _load() {
    for (final name in const ['libc.so.6', 'libc.so']) {
      try {
        return _LibcGlitch(ffi.DynamicLibrary.open(name));
      } catch (_) {
        // Try the next soname, then the process itself.
      }
    }
    return _LibcGlitch(ffi.DynamicLibrary.process());
  }

  late final int Function(ffi.Pointer<ffi.Char>, int) _open = _lib
      .lookupFunction<
        ffi.Int32 Function(ffi.Pointer<ffi.Char>, ffi.Int32),
        int Function(ffi.Pointer<ffi.Char>, int)
      >('open');

  late final int Function(int, ffi.Pointer<ffi.Uint8>, int) _read = _lib
      .lookupFunction<
        ffi.IntPtr Function(ffi.Int32, ffi.Pointer<ffi.Uint8>, ffi.IntPtr),
        int Function(int, ffi.Pointer<ffi.Uint8>, int)
      >('read');

  late final int Function(int, int, ffi.Pointer<ffi.Uint8>) _ioctl = _lib
      .lookupFunction<
        ffi.Int32 Function(ffi.Int32, ffi.UintPtr, ffi.Pointer<ffi.Uint8>),
        int Function(int, int, ffi.Pointer<ffi.Uint8>)
      >('ioctl');

  late final void Function(int) _close = _lib
      .lookupFunction<ffi.Int32 Function(ffi.Int32), int Function(int)>(
        'close',
      );

  late final int Function(ffi.Pointer<ffi.Uint8>, int, int) _poll = _lib
      .lookupFunction<
        ffi.Int32 Function(ffi.Pointer<ffi.Uint8>, ffi.UintPtr, ffi.Int32),
        int Function(ffi.Pointer<ffi.Uint8>, int, int)
      >('poll');

  late final ffi.Pointer<ffi.Int32> Function() _errnoLocation = _lib
      .lookupFunction<
        ffi.Pointer<ffi.Int32> Function(),
        ffi.Pointer<ffi.Int32> Function()
      >('__errno_location');

  int open(String path) {
    final native = path.toNativeUtf8();
    try {
      return _open(native.cast(), _oCloexec);
    } finally {
      pffi.calloc.free(native);
    }
  }

  int read(int fd, ffi.Pointer<ffi.Uint8> buffer, int count) =>
      _read(fd, buffer, count);

  int ioctl(int fd, int request, ffi.Pointer<ffi.Uint8> arg) =>
      _ioctl(fd, request, arg);

  int poll(ffi.Pointer<ffi.Uint8> fds, int nfds, int timeoutMs) =>
      _poll(fds, nfds, timeoutMs);

  int get errno => _errnoLocation().value;

  void close(int fd) => _close(fd);
}

/// Isolate entry point: owns one `/dev/input/eventN` fd and streams semantic
/// `[controlIndex, pressed]` messages (a List<int> per transition) to the
/// main isolate. Exits cleanly when the device disappears or cannot be read.
void gamepadEvdevReaderMainGlitch(GamepadEvdevReaderArgsGlitch args) {
  final libc = _LibcGlitch.instance;
  final fd = libc.open(args.eventPath);
  if (fd < 0) {
    args.sendPort.send(<Object>[-2, args.eventPath, libc.errno]);
    return;
  }
  final verboseLog = Platform.environment['MANGAYOMI_GAMEPAD_LOG'] == '1';
  final infoBuf = pffi.calloc<ffi.Uint8>(_inputAbsInfoSize);
  final timevalSize = ffi.sizeOf<ffi.IntPtr>() == 8 ? 16 : 8;
  final eventSize = timevalSize + 8;
  final eventBuf = pffi.calloc<ffi.Uint8>(eventSize);
  final pollBuf = pffi.calloc<ffi.Uint8>(8);
  GamepadEvdevDecoderGlitch? decoder;
  try {
    final absInfo = <int, GamepadAbsInfoGlitch>{};
    for (final axis in const [
      GamepadEvdevCodeGlitch.absX,
      GamepadEvdevCodeGlitch.absY,
      GamepadEvdevCodeGlitch.absRx,
      GamepadEvdevCodeGlitch.absRy,
      GamepadEvdevCodeGlitch.absHat0X,
      GamepadEvdevCodeGlitch.absHat0Y,
    ]) {
      if (libc.ioctl(fd, _eviocgabs(axis), infoBuf) != 0) continue;
      final ints = infoBuf.cast<ffi.Int32>();
      final minimum = ints[1];
      final maximum = ints[2];
      if (maximum > minimum) {
        absInfo[axis] = GamepadAbsInfoGlitch(
          minimum: minimum,
          maximum: maximum,
        );
      }
    }
    decoder = GamepadEvdevDecoderGlitch(absInfo: absInfo);
    final bytes = eventBuf.asTypedList(eventSize);
    // struct pollfd { int fd; short events; short revents; } — 8 bytes.
    final pollView = ByteData.sublistView(pollBuf.asTypedList(8));
    pollView.setInt32(0, fd, Endian.host);
    pollView.setInt16(4, _pollIn, Endian.host);
    while (true) {
      // Wait with a timeout instead of a blocking read(2): the isolate then
      // reaches a VM safepoint regularly, so Isolate.kill and app shutdown
      // (closing the window) don't hang waiting for a stuck native call.
      pollView.setInt16(6, 0, Endian.host);
      final ready = libc.poll(pollBuf, 1, _pollTimeoutMs);
      if (ready < 0) {
        if (libc.errno == _eintr) continue;
        return;
      }
      if (ready == 0) continue;
      final revents = pollView.getInt16(6, Endian.host);
      if ((revents & _pollIn) == 0) {
        if ((revents & (_pollErr | _pollHup | _pollNval)) != 0) return;
        continue;
      }
      var got = 0;
      while (got < eventSize) {
        final n = libc.read(fd, eventBuf + got, eventSize - got);
        if (n <= 0) return;
        got += n;
      }
      final raw = parseGamepadInputEventGlitch(bytes, timevalSize: timevalSize);
      if (raw == null) continue;
      if (verboseLog &&
          (raw.type == GamepadEvdevCodeGlitch.evKey ||
              raw.type == GamepadEvdevCodeGlitch.evAbs)) {
        args.sendPort.send(<Object>[
          -1,
          args.eventPath,
          raw.type,
          raw.code,
          raw.value,
        ]);
      }
      for (final event in decoder.handleEvent(
        type: raw.type,
        code: raw.code,
        value: raw.value,
      )) {
        args.sendPort.send(<int>[event.control.index, event.pressed ? 1 : 0]);
      }
      for (final event in decoder.handlePointerEvent(
        type: raw.type,
        code: raw.code,
        value: raw.value,
      )) {
        if (event.axis case final axis?) {
          // [-3, axisIndex, normalisedValue]
          args.sendPort.send(<Object>[-3, axis.index, event.value]);
        } else if (event.button case final button?) {
          // [-4, buttonIndex, pressed]
          args.sendPort.send(<Object>[-4, button.index, event.pressed ? 1 : 0]);
        }
      }
    }
  } finally {
    final current = decoder;
    if (current != null) {
      for (final event in current.resetPointer()) {
        if (event.axis case final axis?) {
          args.sendPort.send(<Object>[-3, axis.index, event.value]);
        } else if (event.button case final button?) {
          args.sendPort.send(<Object>[-4, button.index, event.pressed ? 1 : 0]);
        }
      }
      for (final event in current.reset()) {
        args.sendPort.send(<int>[event.control.index, event.pressed ? 1 : 0]);
      }
    }
    pffi.calloc.free(eventBuf);
    pffi.calloc.free(pollBuf);
    pffi.calloc.free(infoBuf);
    libc.close(fd);
  }
}

/// Starts the evdev reader isolate for one gamepad.
Future<Isolate> spawnGamepadEvdevReaderGlitch({
  required String eventPath,
  required SendPort sendPort,
  SendPort? onExit,
  SendPort? onError,
}) => Isolate.spawn<GamepadEvdevReaderArgsGlitch>(
  gamepadEvdevReaderMainGlitch,
  GamepadEvdevReaderArgsGlitch(eventPath, sendPort),
  onExit: onExit,
  onError: onError,
  errorsAreFatal: true,
  debugName: 'gamepad:${eventPath.split('/').last}',
);
