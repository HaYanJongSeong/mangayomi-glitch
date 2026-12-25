import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/modules/gamepad_ui/gamepad_ui_overlay_glitch.dart';
import 'package:mangayomi/glitch/services/gamepad_keyboard_glitch.dart';
import 'package:mangayomi/glitch/services/gamepad_pointer_glitch.dart';

void main() {
  setUp(() {
    GamepadGlitch.connected.value = false;
    GamepadGlitch.pointer.state.value = GamepadPointerStateGlitch.initial;
  });

  tearDown(() {
    GamepadGlitch.connected.value = false;
    GamepadGlitch.pointer.state.value = GamepadPointerStateGlitch.initial;
  });

  Finder focusRing() => find.byWidgetPredicate(
    (w) =>
        w is CustomPaint &&
        w.painter.runtimeType.toString() == '_FocusRingPainter',
  );

  Finder cursor() => find.byWidgetPredicate(
    (w) =>
        w is CustomPaint &&
        w.painter.runtimeType.toString() == '_CursorPainter',
  );

  Widget app({required Widget child}) => MaterialApp(
    home: GamepadUiOverlayGlitch(
      child: Scaffold(body: Center(child: child)),
    ),
  );

  testWidgets('draws no pad overlay while no gamepad is connected', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        child: Focus(
          autofocus: true,
          child: const SizedBox(width: 80, height: 40),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(focusRing(), findsNothing);
    expect(cursor(), findsNothing);
  });

  testWidgets('draws only the focus ring around the focused widget', (
    tester,
  ) async {
    GamepadGlitch.connected.value = true;
    await tester.pumpWidget(
      app(
        child: Focus(
          autofocus: true,
          child: const SizedBox(width: 80, height: 40),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(focusRing(), findsOneWidget);
    expect(cursor(), findsNothing);
    // The old pad chrome (hint chips, detail card) must not come back.
    expect(find.text('D-PAD'), findsNothing);
    expect(find.text('이동'), findsNothing);
    expect(find.byIcon(Icons.image_not_supported_outlined), findsNothing);
  });

  testWidgets('shows the virtual cursor with its click ring', (tester) async {
    GamepadGlitch.connected.value = true;
    GamepadGlitch.pointer.state.value = const GamepadPointerStateGlitch(
      position: Offset(120, 90),
      visible: true,
      leftPressed: true,
      rightPressed: false,
      leftStickActive: true,
      rightStickActive: false,
      serial: 1,
    );
    await tester.pumpWidget(
      app(child: const SizedBox(width: 80, height: 40)),
    );
    await tester.pump();
    expect(cursor(), findsOneWidget);
    final sized = tester.widget<SizedBox>(
      find
          .ancestor(of: cursor(), matching: find.byType(SizedBox))
          .first,
    );
    expect(sized.width, 28);
  });

  testWidgets('focus highlight is re-measured after a window resize', (
    tester,
  ) async {
    GamepadGlitch.connected.value = true;
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    await tester.pumpWidget(
      app(
        child: Focus(
          autofocus: true,
          child: const SizedBox(width: 80, height: 40),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    Rect highlightedRect() {
      final widget = tester.widget(
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_FocusSpotlightGlitch',
        ),
      ) as dynamic;
      return widget.rect as Rect;
    }

    final before = highlightedRect();
    expect(before.center.dx, closeTo(400, 1));
    expect(before.center.dy, closeTo(300, 1));

    // Going fullscreen changes the window size without moving focus.
    tester.view.physicalSize = const Size(1600, 1000);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final after = highlightedRect();
    expect(after.center.dx, closeTo(800, 1));
    expect(after.center.dy, closeTo(500, 1));
    expect(after.center, isNot(before.center));
  });
}
