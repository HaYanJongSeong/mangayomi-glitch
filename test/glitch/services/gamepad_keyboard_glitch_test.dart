import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/services/gamepad_evdev_glitch.dart';
import 'package:mangayomi/glitch/services/gamepad_keyboard_glitch.dart';

void main() {
  test(
    'every gamepad control maps to a logical key and a unique physical id',
    () {
      expect(
        gamepadLogicalKeysGlitch.keys.toSet(),
        GamepadControlGlitch.values.toSet(),
      );
      expect(
        gamepadPhysicalKeysGlitch.keys.toSet(),
        GamepadControlGlitch.values.toSet(),
      );
      final physical = gamepadPhysicalKeysGlitch.values
          .map((k) => k.usbHidUsage)
          .toSet();
      expect(physical.length, GamepadControlGlitch.values.length);
      expect(
        gamepadLogicalKeysGlitch[GamepadControlGlitch.up],
        LogicalKeyboardKey.arrowUp,
      );
      expect(
        gamepadLogicalKeysGlitch[GamepadControlGlitch.down],
        LogicalKeyboardKey.arrowDown,
      );
      expect(
        gamepadLogicalKeysGlitch[GamepadControlGlitch.left],
        LogicalKeyboardKey.arrowLeft,
      );
      expect(
        gamepadLogicalKeysGlitch[GamepadControlGlitch.right],
        LogicalKeyboardKey.arrowRight,
      );
      expect(
        gamepadLogicalKeysGlitch[GamepadControlGlitch.confirm],
        LogicalKeyboardKey.enter,
      );
      expect(
        gamepadLogicalKeysGlitch[GamepadControlGlitch.back],
        LogicalKeyboardKey.gameButtonB,
      );
      expect(
        gamepadLogicalKeysGlitch[GamepadControlGlitch.playPause],
        LogicalKeyboardKey.mediaPlayPause,
      );
    },
  );

  group('GamepadKeyInjectorGlitch', () {
    test('press and release emit down then up with gamepad physical ids', () {
      final events = <KeyEvent>[];
      final injector = GamepadKeyInjectorGlitch(
        dispatch: (event) {
          events.add(event);
          return true;
        },
      );
      injector.handleControl(GamepadControlGlitch.right, true);
      injector.handleControl(GamepadControlGlitch.right, true); // duplicate
      injector.handleControl(GamepadControlGlitch.right, false);
      injector.handleControl(GamepadControlGlitch.right, false); // stray up
      expect(events.length, 2);
      expect(events[0], isA<KeyDownEvent>());
      expect(events[0].logicalKey, LogicalKeyboardKey.arrowRight);
      expect(
        events[0].physicalKey,
        gamepadPhysicalKeysGlitch[GamepadControlGlitch.right],
      );
      expect(events[0].physicalKey, isNot(PhysicalKeyboardKey.arrowRight));
      expect(events[1], isA<KeyUpEvent>());
      expect(events[1].physicalKey, events[0].physicalKey);
    });

    test('releaseAll lifts held controls and dispose cancels timers', () {
      final events = <KeyEvent>[];
      final injector = GamepadKeyInjectorGlitch(
        dispatch: (event) {
          events.add(event);
          return true;
        },
      );
      injector.handleControl(GamepadControlGlitch.left, true);
      injector.handleControl(GamepadControlGlitch.confirm, true);
      injector.releaseAll();
      expect(injector.pressedControls, isEmpty);
      expect(events.whereType<KeyUpEvent>().map((e) => e.logicalKey).toSet(), {
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.enter,
      });
      injector.dispose();
      injector.handleControl(GamepadControlGlitch.up, true);
      expect(events.length, 4);
    });

    testWidgets('holding a direction repeats; confirm and play do not', (
      tester,
    ) async {
      final events = <KeyEvent>[];
      final injector = GamepadKeyInjectorGlitch(
        dispatch: (event) {
          events.add(event);
          return true;
        },
      );
      addTearDown(injector.dispose);

      injector.handleControl(GamepadControlGlitch.right, true);
      expect(events.map((e) => e.runtimeType), [KeyDownEvent]);
      await tester.pump(const Duration(milliseconds: 399));
      expect(events.length, 1);
      await tester.pump(const Duration(milliseconds: 1));
      expect(events.length, 2);
      expect(events[1], isA<KeyRepeatEvent>());
      expect(events[1].logicalKey, LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 100));
      expect(events.length, 3);
      expect(events[2], isA<KeyRepeatEvent>());
      injector.handleControl(GamepadControlGlitch.right, false);
      expect(events.length, 4);
      expect(events[3], isA<KeyUpEvent>());
      await tester.pump(const Duration(milliseconds: 500));
      expect(events.length, 4);

      injector.handleControl(GamepadControlGlitch.confirm, true);
      injector.handleControl(GamepadControlGlitch.playPause, true);
      await tester.pump(const Duration(seconds: 1));
      expect(events.length, 6);
      expect(events[4], isA<KeyDownEvent>());
      expect(events[5], isA<KeyDownEvent>());
      injector.handleControl(GamepadControlGlitch.confirm, false);
      injector.handleControl(GamepadControlGlitch.playPause, false);
      expect(events.length, 8);
    });
  });

  group('gamepad keys drive existing Flutter navigation', () {
    testWidgets('d-pad moves focus vertically like arrow keys', (tester) async {
      final nodes = List.generate(3, (i) => FocusNode(debugLabel: 'b$i'));
      addTearDown(() {
        for (final n in nodes) {
          n.dispose();
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                for (var i = 0; i < 3; i++)
                  ElevatedButton(
                    focusNode: nodes[i],
                    autofocus: i == 0,
                    onPressed: () {},
                    child: Text('button$i'),
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(nodes[0].hasPrimaryFocus, isTrue);

      final injector = GamepadKeyInjectorGlitch();
      addTearDown(injector.dispose);
      injector.handleControl(GamepadControlGlitch.down, true);
      injector.handleControl(GamepadControlGlitch.down, false);
      await tester.pumpAndSettle();
      expect(nodes[1].hasPrimaryFocus, isTrue);

      injector.handleControl(GamepadControlGlitch.down, true);
      injector.handleControl(GamepadControlGlitch.down, false);
      await tester.pumpAndSettle();
      expect(nodes[2].hasPrimaryFocus, isTrue);

      injector.handleControl(GamepadControlGlitch.up, true);
      injector.handleControl(GamepadControlGlitch.up, false);
      await tester.pumpAndSettle();
      expect(nodes[1].hasPrimaryFocus, isTrue);
    });

    testWidgets('d-pad moves focus horizontally and confirm activates it', (
      tester,
    ) async {
      final nodes = List.generate(3, (_) => FocusNode());
      addTearDown(() {
        for (final n in nodes) {
          n.dispose();
        }
      });
      var pressed = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                for (var i = 0; i < 3; i++)
                  ElevatedButton(
                    focusNode: nodes[i],
                    autofocus: i == 0,
                    onPressed: i == 1 ? () => pressed++ : () {},
                    child: Text('button$i'),
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final injector = GamepadKeyInjectorGlitch();
      addTearDown(injector.dispose);
      injector.handleControl(GamepadControlGlitch.right, true);
      injector.handleControl(GamepadControlGlitch.right, false);
      await tester.pumpAndSettle();
      expect(nodes[1].hasPrimaryFocus, isTrue);

      injector.handleControl(GamepadControlGlitch.confirm, true);
      await tester.pumpAndSettle();
      injector.handleControl(GamepadControlGlitch.confirm, false);
      await tester.pumpAndSettle();
      expect(pressed, 1);
    });

    testWidgets('confirm activates the focused button exactly once', (
      tester,
    ) async {
      var pressed = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ElevatedButton(
                autofocus: true,
                onPressed: () => pressed++,
                child: const Text('ok'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final injector = GamepadKeyInjectorGlitch();
      addTearDown(injector.dispose);
      injector.handleControl(GamepadControlGlitch.confirm, true);
      injector.handleControl(GamepadControlGlitch.confirm, false);
      await tester.pumpAndSettle();
      expect(pressed, 1);
    });

    testWidgets('Start triggers mediaPlayPause shortcut (player play/pause)', (
      tester,
    ) async {
      var toggles = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.mediaPlayPause): () =>
                  toggles++,
            },
            child: const Focus(autofocus: true, child: SizedBox.expand()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final injector = GamepadKeyInjectorGlitch();
      addTearDown(injector.dispose);
      injector.handleControl(GamepadControlGlitch.playPause, true);
      injector.handleControl(GamepadControlGlitch.playPause, false);
      await tester.pump();
      expect(toggles, 1);
    });

    testWidgets('a gamepad arrow does not release a held physical arrow', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Focus(autofocus: true, child: SizedBox.expand()),
        ),
      );
      await tester.pumpAndSettle();
      final injector = GamepadKeyInjectorGlitch();
      addTearDown(injector.dispose);

      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.arrowRight,
        physicalKey: PhysicalKeyboardKey.arrowRight,
      );
      expect(
        HardwareKeyboard.instance.physicalKeysPressed,
        contains(PhysicalKeyboardKey.arrowRight),
      );
      injector.handleControl(GamepadControlGlitch.right, true);
      expect(
        HardwareKeyboard.instance.logicalKeysPressed,
        contains(LogicalKeyboardKey.arrowRight),
      );
      injector.handleControl(GamepadControlGlitch.right, false);
      expect(
        HardwareKeyboard.instance.physicalKeysPressed,
        contains(PhysicalKeyboardKey.arrowRight),
      );
      expect(
        HardwareKeyboard.instance.logicalKeysPressed,
        contains(LogicalKeyboardKey.arrowRight),
      );
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.arrowRight,
        physicalKey: PhysicalKeyboardKey.arrowRight,
      );
      expect(
        HardwareKeyboard.instance.logicalKeysPressed,
        isNot(contains(LogicalKeyboardKey.arrowRight)),
      );
    });

    testWidgets('first direction press focuses the first widget on a fresh screen', (
      tester,
    ) async {
      final first = FocusNode(debugLabel: 'first');
      final second = FocusNode(debugLabel: 'second');
      addTearDown(() {
        first.dispose();
        second.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TextButton(
                  focusNode: first,
                  onPressed: () {},
                  child: const Text('first'),
                ),
                TextButton(
                  focusNode: second,
                  onPressed: () {},
                  child: const Text('second'),
                ),
              ],
            ),
          ),
        ),
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());
      expect(focusFirstWidgetForGamepadGlitch(), isTrue);
      await tester.pump();
      expect(first.hasPrimaryFocus, isTrue);
      expect(focusFirstWidgetForGamepadGlitch(), isFalse);
      expect(first.hasPrimaryFocus, isTrue);
    });
  });
}
