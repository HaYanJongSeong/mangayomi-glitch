import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/gamepad_evdev_glitch.dart';

Uint8List rawEvent({
  required int type,
  required int code,
  required int value,
  int timevalSize = 16,
}) {
  final bytes = Uint8List(timevalSize + 8);
  final data = ByteData.sublistView(bytes);
  data.setUint16(timevalSize, type, Endian.host);
  data.setUint16(timevalSize + 2, code, Endian.host);
  data.setInt32(timevalSize + 4, value, Endian.host);
  return bytes;
}

List<GamepadInputEventGlitch> key(
  GamepadEvdevDecoderGlitch decoder,
  int code,
  bool down,
) => decoder.handleEvent(
  type: GamepadEvdevCodeGlitch.evKey,
  code: code,
  value: down ? 1 : 0,
);

List<GamepadInputEventGlitch> abs(
  GamepadEvdevDecoderGlitch decoder,
  int code,
  int value,
) => decoder.handleEvent(
  type: GamepadEvdevCodeGlitch.evAbs,
  code: code,
  value: value,
);

void main() {
  const e = GamepadEvdevCodeGlitch.evKey;
  const absType = GamepadEvdevCodeGlitch.evAbs;

  group('parseGamepadInputEventGlitch', () {
    test('reads a 64-bit input_event (16-byte timeval)', () {
      final parsed = parseGamepadInputEventGlitch(
        rawEvent(
          type: absType,
          code: GamepadEvdevCodeGlitch.absX,
          value: -32768,
        ),
      );
      expect(parsed, isNotNull);
      expect(parsed!.type, absType);
      expect(parsed.code, GamepadEvdevCodeGlitch.absX);
      expect(parsed.value, -32768);
    });

    test('reads a 32-bit input_event (8-byte timeval)', () {
      final parsed = parseGamepadInputEventGlitch(
        rawEvent(
          type: e,
          code: GamepadEvdevCodeGlitch.btnSouth,
          value: 1,
          timevalSize: 8,
        ),
        timevalSize: 8,
      );
      expect(parsed!.type, e);
      expect(parsed.code, GamepadEvdevCodeGlitch.btnSouth);
      expect(parsed.value, 1);
    });

    test('ignores a short buffer', () {
      expect(
        parseGamepadInputEventGlitch(Uint8List(12), timevalSize: 16),
        isNull,
      );
    });
  });

  group('GamepadEvdevDecoderGlitch buttons', () {
    test('A / B / Start map to confirm / back / playPause with release', () {
      final d = GamepadEvdevDecoderGlitch();
      expect(key(d, GamepadEvdevCodeGlitch.btnSouth, true), [
        const GamepadInputEventGlitch(GamepadControlGlitch.confirm, true),
      ]);
      expect(key(d, GamepadEvdevCodeGlitch.btnSouth, true), isEmpty);
      expect(key(d, GamepadEvdevCodeGlitch.btnSouth, false), [
        const GamepadInputEventGlitch(GamepadControlGlitch.confirm, false),
      ]);
      expect(key(d, GamepadEvdevCodeGlitch.btnEast, true), [
        const GamepadInputEventGlitch(GamepadControlGlitch.back, true),
      ]);
      expect(key(d, GamepadEvdevCodeGlitch.btnStart, true), [
        const GamepadInputEventGlitch(GamepadControlGlitch.playPause, true),
      ]);
      expect(d.reset(), [
        const GamepadInputEventGlitch(GamepadControlGlitch.back, false),
        const GamepadInputEventGlitch(GamepadControlGlitch.playPause, false),
      ]);
      expect(d.active, isEmpty);
    });

    test('unrelated keys and event types are ignored', () {
      final d = GamepadEvdevDecoderGlitch();
      expect(key(d, 0x2e /* KEY_C */, true), isEmpty);
      expect(
        d.handleEvent(type: 0x00 /* EV_SYN */, code: 0, value: 0),
        isEmpty,
      );
      expect(key(d, GamepadEvdevCodeGlitch.btnSouth, false), isEmpty);
    });
  });

  group('GamepadEvdevDecoderGlitch directions', () {
    test('d-pad buttons release after both a key and a hat source let go', () {
      final d = GamepadEvdevDecoderGlitch();
      expect(key(d, GamepadEvdevCodeGlitch.btnDpadLeft, true), [
        const GamepadInputEventGlitch(GamepadControlGlitch.left, true),
      ]);
      // The hat repeats the same direction: no extra transition.
      expect(abs(d, GamepadEvdevCodeGlitch.absHat0X, -1), isEmpty);
      expect(key(d, GamepadEvdevCodeGlitch.btnDpadLeft, false), isEmpty);
      expect(abs(d, GamepadEvdevCodeGlitch.absHat0X, 0), [
        const GamepadInputEventGlitch(GamepadControlGlitch.left, false),
      ]);
    });

    test('hat axes map to directions with their polarity', () {
      final d = GamepadEvdevDecoderGlitch();
      expect(abs(d, GamepadEvdevCodeGlitch.absHat0Y, -1), [
        const GamepadInputEventGlitch(GamepadControlGlitch.up, true),
      ]);
      expect(abs(d, GamepadEvdevCodeGlitch.absHat0Y, 1), [
        const GamepadInputEventGlitch(GamepadControlGlitch.up, false),
        const GamepadInputEventGlitch(GamepadControlGlitch.down, true),
      ]);
      expect(abs(d, GamepadEvdevCodeGlitch.absHat0X, 1), [
        const GamepadInputEventGlitch(GamepadControlGlitch.right, true),
      ]);
      expect(abs(d, GamepadEvdevCodeGlitch.absHat0Y, 0), [
        const GamepadInputEventGlitch(GamepadControlGlitch.down, false),
      ]);
      expect(abs(d, GamepadEvdevCodeGlitch.absHat0X, 0), [
        const GamepadInputEventGlitch(GamepadControlGlitch.right, false),
      ]);
    });

    test(
      'left stick drives the pointer instead of moving focus',
      () {
        final d = GamepadEvdevDecoderGlitch(
          absInfo: const {
            GamepadEvdevCodeGlitch.absX: GamepadAbsInfoGlitch(
              minimum: -32768,
              maximum: 32767,
            ),
            GamepadEvdevCodeGlitch.absY: GamepadAbsInfoGlitch(
              minimum: -32768,
              maximum: 32767,
            ),
          },
        );
        // The stick never produces focus-navigation controls.
        expect(abs(d, GamepadEvdevCodeGlitch.absX, -32768), isEmpty);
        expect(abs(d, GamepadEvdevCodeGlitch.absY, -32768), isEmpty);
        expect(d.active, isEmpty);
        // It reports normalised pointer axes instead.
        expect(
          d.handlePointerEvent(
            type: absType,
            code: GamepadEvdevCodeGlitch.absX,
            value: -32768,
          ),
          [
            const GamepadPointerEventGlitch.axis(
              GamepadPointerAxisGlitch.leftX,
              -1.0,
            ),
          ],
        );
        expect(
          d.handlePointerEvent(
            type: absType,
            code: GamepadEvdevCodeGlitch.absY,
            value: 32767,
          ),
          [
            const GamepadPointerEventGlitch.axis(
              GamepadPointerAxisGlitch.leftY,
              1.0,
            ),
          ],
        );
        // Right stick axes are reported too.
        final rightX = d.handlePointerEvent(
          type: absType,
          code: GamepadEvdevCodeGlitch.absRx,
          value: 16384,
        );
        expect(rightX, hasLength(1));
        expect(rightX.single.axis, GamepadPointerAxisGlitch.rightX);
        expect(rightX.single.value, closeTo(0.5, 0.001));
        // Tiny jitter is ignored.
        expect(
          d.handlePointerEvent(
            type: absType,
            code: GamepadEvdevCodeGlitch.absRx,
            value: 16400,
          ),
          isEmpty,
        );
        // resetPointer centres every non-zero axis.
        expect(d.resetPointer(), [
          const GamepadPointerEventGlitch.axis(
            GamepadPointerAxisGlitch.leftX,
            0,
          ),
          const GamepadPointerEventGlitch.axis(
            GamepadPointerAxisGlitch.leftY,
            0,
          ),
          const GamepadPointerEventGlitch.axis(
            GamepadPointerAxisGlitch.rightX,
            0,
          ),
        ]);
      },
    );

    test('unsigned 0..255 sticks normalise pointer axes from EVIOCGABS', () {
      final d = GamepadEvdevDecoderGlitch(
        absInfo: const {
          GamepadEvdevCodeGlitch.absX: GamepadAbsInfoGlitch(
            minimum: 0,
            maximum: 255,
          ),
          GamepadEvdevCodeGlitch.absY: GamepadAbsInfoGlitch(
            minimum: 0,
            maximum: 255,
          ),
        },
      );
      // Centre 128 and small drift are ignored.
      expect(
        d.handlePointerEvent(
          type: absType,
          code: GamepadEvdevCodeGlitch.absX,
          value: 128,
        ),
        isEmpty,
      );
      expect(
        d.handlePointerEvent(
          type: absType,
          code: GamepadEvdevCodeGlitch.absX,
          value: 0,
        ),
        [
          const GamepadPointerEventGlitch.axis(
            GamepadPointerAxisGlitch.leftX,
            -1.0,
          ),
        ],
      );
      // Y grows downward: 255 is down (positive), 0 is up (negative).
      expect(
        d.handlePointerEvent(
          type: absType,
          code: GamepadEvdevCodeGlitch.absY,
          value: 255,
        ),
        [
          const GamepadPointerEventGlitch.axis(
            GamepadPointerAxisGlitch.leftY,
            1.0,
          ),
        ],
      );
    });

    test('R3 is the left click (primary), L3 the right click (secondary)', () {
      final d = GamepadEvdevDecoderGlitch();
      expect(
        d.handlePointerEvent(
          type: e,
          code: GamepadEvdevCodeGlitch.btnThumbR,
          value: 1,
        ),
        [
          const GamepadPointerEventGlitch.button(
            GamepadPointerButtonGlitch.primary,
            true,
          ),
        ],
      );
      expect(d.pointerButtons, {GamepadPointerButtonGlitch.primary});
      expect(
        d.handlePointerEvent(
          type: e,
          code: GamepadEvdevCodeGlitch.btnThumbL,
          value: 1,
        ),
        [
          const GamepadPointerEventGlitch.button(
            GamepadPointerButtonGlitch.secondary,
            true,
          ),
        ],
      );
      expect(
        d.handlePointerEvent(
          type: e,
          code: GamepadEvdevCodeGlitch.btnThumbR,
          value: 0,
        ),
        [
          const GamepadPointerEventGlitch.button(
            GamepadPointerButtonGlitch.primary,
            false,
          ),
        ],
      );
      // A duplicate release is ignored.
      expect(
        d.handlePointerEvent(
          type: e,
          code: GamepadEvdevCodeGlitch.btnThumbR,
          value: 0,
        ),
        isEmpty,
      );
      expect(d.resetPointer(), [
        const GamepadPointerEventGlitch.button(
          GamepadPointerButtonGlitch.secondary,
          false,
        ),
      ]);
      expect(d.pointerButtons, isEmpty);
    });
  });

  group('GamepadEvdevScannerGlitch', () {
    const xboxKeys = 'f 0 0 0 0 0 0 7cdb000000000000 0 0 0 0';
    const keyboardKeys =
        '1000000000007 ff9f207ac14057ff febeffdfffefffff fffffffffffffffe';
    const puckKeys = '30000 0 0 e080ffdf01cfffff fffffffffffffffe';

    test('recognises gamepad button bitmaps only', () {
      expect(
        GamepadEvdevScannerGlitch.hasGamepadButtonsGlitch(xboxKeys),
        isTrue,
      );
      expect(
        GamepadEvdevScannerGlitch.hasGamepadButtonsGlitch(keyboardKeys),
        isFalse,
      );
      expect(
        GamepadEvdevScannerGlitch.hasGamepadButtonsGlitch(puckKeys),
        isFalse,
      );
      expect(GamepadEvdevScannerGlitch.hasGamepadButtonsGlitch('0'), isFalse);
      expect(GamepadEvdevScannerGlitch.hasGamepadButtonsGlitch('zz'), isFalse);
      expect(GamepadEvdevScannerGlitch.hasGamepadAxesGlitch('3003f'), isTrue);
      expect(GamepadEvdevScannerGlitch.hasGamepadAxesGlitch('0'), isFalse);
    });

    test('scans event nodes by sysfs capabilities and ignores others', () {
      final root = Directory.systemTemp.createTempSync('gamepad_scan_');
      addTearDown(() => root.deleteSync(recursive: true));
      final dev = Directory('${root.path}/dev')..createSync();
      final sys = Directory('${root.path}/sys');
      for (final name in ['event3', 'event12', 'event30']) {
        File('${dev.path}/$name').writeAsStringSync('');
      }
      File('${dev.path}/js0').writeAsStringSync('');
      File('${dev.path}/event0').writeAsStringSync('');
      void caps(String event, String key, {String abs = '0'}) {
        final dir = Directory('${sys.path}/$event/device/capabilities')
          ..createSync(recursive: true);
        File('${dir.path}/key').writeAsStringSync(key);
        File('${dir.path}/abs').writeAsStringSync(abs);
      }

      caps('event3', keyboardKeys);
      caps('event12', xboxKeys, abs: '3003f');
      caps('event30', puckKeys);
      // A uinput keyboard+mouse aggregate also carries button bits but no
      // ABS axes: it must not be opened as a gamepad.
      caps('event0', xboxKeys);
      Directory('${sys.path}/event12/device').createSync(recursive: true);
      File('${sys.path}/event12/device/name').writeAsStringSync('Test Pad\n');

      final found = GamepadEvdevScannerGlitch.scan(
        devInput: dev.path,
        sysInput: sys.path,
      );
      expect(found, ['${dev.path}/event12']);
      expect(
        GamepadEvdevScannerGlitch.nameOf(
          '${dev.path}/event12',
          sysInput: sys.path,
        ),
        'Test Pad',
      );
    });
  });
}
