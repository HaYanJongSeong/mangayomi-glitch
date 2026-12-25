import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/modules/widgets/gamepad_back_glitch.dart';
import 'package:mangayomi/glitch/services/gamepad_evdev_glitch.dart';
import 'package:mangayomi/glitch/services/gamepad_keyboard_glitch.dart';

void main() {
  testWidgets('GoRouter wiring: gamepad back pops a pushed page', (
    tester,
  ) async {
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: TextButton(
              autofocus: true,
              onPressed: () => context.push('/detail'),
              child: const Text('root'),
            ),
          ),
        ),
        GoRoute(
          path: '/detail',
          builder: (context, state) =>
              const Scaffold(body: Text('detail page')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => GamepadBackGlitch(
          onBack: () {
            if (!router.canPop()) return false;
            router.pop();
            return true;
          },
          child: child!,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('root'));
    await tester.pumpAndSettle();
    expect(find.text('detail page'), findsOneWidget);

    final injector = GamepadKeyInjectorGlitch();
    addTearDown(injector.dispose);
    injector.handleControl(GamepadControlGlitch.back, true);
    injector.handleControl(GamepadControlGlitch.back, false);
    await tester.pumpAndSettle();
    expect(find.text('detail page'), findsNothing);
    expect(find.text('root'), findsOneWidget);

    // A dialog sits on the root navigator, which router.canPop()/pop() sees.
    showDialog<void>(
      context: tester.element(find.text('root')),
      builder: (_) => const AlertDialog(content: Text('go dialog')),
    );
    await tester.pumpAndSettle();
    expect(find.text('go dialog'), findsOneWidget);
    injector.handleControl(GamepadControlGlitch.back, true);
    injector.handleControl(GamepadControlGlitch.back, false);
    await tester.pumpAndSettle();
    expect(find.text('go dialog'), findsNothing);
  });
  testWidgets('gamepad back pops a pushed route when nothing consumed it', (
    tester,
  ) async {
    final navKey = GlobalKey<NavigatorState>();
    var onBack = 0;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        builder: (context, child) => GamepadBackGlitch(
          onBack: () {
            onBack++;
            final nav = navKey.currentState;
            if (nav == null || !nav.canPop()) return false;
            nav.pop();
            return true;
          },
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              autofocus: true,
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(body: Text('detail')),
                ),
              ),
              child: const Text('home'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('home'));
    await tester.pumpAndSettle();
    expect(find.text('detail'), findsOneWidget);

    final injector = GamepadKeyInjectorGlitch();
    addTearDown(injector.dispose);
    injector.handleControl(GamepadControlGlitch.back, true);
    injector.handleControl(GamepadControlGlitch.back, false);
    await tester.pumpAndSettle();
    expect(onBack, 1);
    expect(find.text('detail'), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('gamepad back closes a dialog', (tester) async {
    final navKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        builder: (context, child) => GamepadBackGlitch(
          onBack: () {
            final nav = navKey.currentState;
            if (nav == null || !nav.canPop()) return false;
            nav.pop();
            return true;
          },
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              autofocus: true,
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => const AlertDialog(content: Text('dialog')),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('dialog'), findsOneWidget);

    final injector = GamepadKeyInjectorGlitch();
    addTearDown(injector.dispose);
    injector.handleControl(GamepadControlGlitch.back, true);
    injector.handleControl(GamepadControlGlitch.back, false);
    await tester.pumpAndSettle();
    expect(find.text('dialog'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('an inner widget that consumes gameButtonB keeps the back key', (
    tester,
  ) async {
    final navKey = GlobalKey<NavigatorState>();
    var onBack = 0;
    var inner = 0;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        builder: (context, child) => GamepadBackGlitch(
          onBack: () {
            onBack++;
            return false;
          },
          child: child!,
        ),
        home: Focus(
          autofocus: true,
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.gameButtonB) {
              inner++;
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: const SizedBox.expand(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final injector = GamepadKeyInjectorGlitch();
    addTearDown(injector.dispose);
    injector.handleControl(GamepadControlGlitch.back, true);
    injector.handleControl(GamepadControlGlitch.back, false);
    await tester.pump();
    expect(inner, 1);
    expect(onBack, 0);
  });

  testWidgets('at the root with nothing to pop back is not handled', (
    tester,
  ) async {
    var onBack = 0;
    var received = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => GamepadBackGlitch(
          onBack: () {
            onBack++;
            return false;
          },
          child: child!,
        ),
        home: Focus(
          autofocus: true,
          onKeyEvent: (node, event) {
            if (event is KeyUpEvent &&
                event.logicalKey == LogicalKeyboardKey.gameButtonB) {
              received++;
            }
            return KeyEventResult.ignored;
          },
          child: const SizedBox.expand(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final injector = GamepadKeyInjectorGlitch();
    addTearDown(injector.dispose);
    injector.handleControl(GamepadControlGlitch.back, true);
    injector.handleControl(GamepadControlGlitch.back, false);
    await tester.pump();
    expect(onBack, 1);
    expect(received, 1);
  });
}
