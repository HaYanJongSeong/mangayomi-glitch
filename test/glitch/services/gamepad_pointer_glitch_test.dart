import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/services/gamepad_evdev_glitch.dart';
import 'package:mangayomi/glitch/services/gamepad_pointer_glitch.dart';

void main() {
  testWidgets('stick deflection moves the virtual cursor', (tester) async {
    final pointer = GamepadPointerGlitch();
    pointer.debugPlace(const Offset(100, 100));
    expect(pointer.state.value.visible, isTrue);

    // Inside the deadzone nothing moves.
    pointer.handleAxis(GamepadPointerAxisGlitch.leftX, 0.1);
    pointer.debugAdvance(const Duration(milliseconds: 100));
    expect(pointer.position, const Offset(100, 100));
    expect(pointer.state.value.leftStickActive, isFalse);

    // Full deflection moves right; the right stick works too.
    pointer.handleAxis(GamepadPointerAxisGlitch.leftX, 1.0);
    expect(pointer.state.value.leftStickActive, isTrue);
    pointer.debugAdvance(const Duration(milliseconds: 100));
    expect(pointer.position!.dx, greaterThan(100));
    expect(pointer.position!.dy, 100);

    pointer.handleAxis(GamepadPointerAxisGlitch.leftX, 0);
    pointer.handleAxis(GamepadPointerAxisGlitch.rightY, -1.0);
    expect(pointer.state.value.rightStickActive, isTrue);
    pointer.debugAdvance(const Duration(milliseconds: 100));
    expect(pointer.position!.dy, lessThan(100));

    // Centring the sticks stops the ticker and schedules the idle hide.
    pointer.handleAxis(GamepadPointerAxisGlitch.rightY, 0);
    expect(pointer.state.value.rightStickActive, isFalse);
    await tester.pump(const Duration(seconds: 5));
    expect(pointer.state.value.visible, isFalse);
    pointer.dispose();
  });

  testWidgets('R3 is the left click and L3 the right click', (tester) async {
    var taps = 0;
    var secondaryTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: GestureDetector(
              key: const ValueKey('target'),
              behavior: HitTestBehavior.opaque,
              onTap: () => taps++,
              onSecondaryTap: () => secondaryTaps++,
              child: const SizedBox(width: 160, height: 80),
            ),
          ),
        ),
      ),
    );
    final center = tester.getCenter(find.byKey(const ValueKey('target')));
    final pointer = GamepadPointerGlitch();
    // Widget tests drop device-sourced pointer events unless propagation is
    // enabled; the app itself runs without this test binding.
    tester.binding.shouldPropagateDevicePointerEvents = true;
    pointer.debugPlace(center);

    pointer.handleButton(GamepadPointerButtonGlitch.primary, true);
    expect(pointer.state.value.leftPressed, isTrue);
    await tester.pump();
    pointer.handleButton(GamepadPointerButtonGlitch.primary, false);
    await tester.pump();
    expect(pointer.state.value.leftPressed, isFalse);
    expect(taps, 1);

    pointer.handleButton(GamepadPointerButtonGlitch.secondary, true);
    expect(pointer.state.value.rightPressed, isTrue);
    await tester.pump();
    pointer.handleButton(GamepadPointerButtonGlitch.secondary, false);
    await tester.pump();
    expect(secondaryTaps, 1);

    tester.binding.shouldPropagateDevicePointerEvents = false;
    pointer.dispose();
  });

  testWidgets('a click is released even if the release event is lost', (
    tester,
  ) async {
    final pointer = GamepadPointerGlitch(
      clickHold: const Duration(milliseconds: 60),
    );
    pointer.debugPlace(const Offset(10, 10));
    pointer.handleButton(GamepadPointerButtonGlitch.primary, true);
    expect(pointer.state.value.leftPressed, isTrue);
    await tester.pump(const Duration(milliseconds: 70));
    expect(pointer.state.value.leftPressed, isFalse);
    pointer.dispose();
  });

  testWidgets('minimizing releases held clicks and ignores input', (
    tester,
  ) async {
    final pointer = GamepadPointerGlitch();
    pointer.debugPlace(const Offset(100, 100));
    pointer.handleButton(GamepadPointerButtonGlitch.primary, true);
    expect(pointer.state.value.leftPressed, isTrue);
    pointer.setEnabled(false);
    expect(pointer.state.value.leftPressed, isFalse);
    expect(pointer.state.value.visible, isFalse);

    pointer.handleAxis(GamepadPointerAxisGlitch.leftX, 1.0);
    pointer.debugAdvance(const Duration(milliseconds: 100));
    expect(pointer.position, const Offset(100, 100));
    pointer.dispose();
  });
}
