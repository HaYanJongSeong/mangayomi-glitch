import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/services/gamepad_evdev_glitch.dart';
import 'package:mangayomi/glitch/services/gamepad_keyboard_glitch.dart';
import 'package:mangayomi/modules/widgets/floating_nav_bar.dart';
import 'package:shiori/shiori.dart';

class _PadShell extends StatelessWidget {
  const _PadShell({required this.shell});

  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: true,
      body: shell,
      bottomNavigationBar: SizedBox(
        width: MediaQuery.sizeOf(context).width,
        child: FloatingNavBar(
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.collections_bookmark_outlined),
              label: '보관함',
            ),
            NavigationDestination(
              icon: Icon(Icons.notifications_outlined),
              label: '활동',
            ),
            NavigationDestination(
              icon: Icon(Icons.explore_outlined),
              label: '탐색',
            ),
            NavigationDestination(icon: Icon(Icons.more_horiz), label: '더보기'),
          ],
          currentIndex: shell.currentIndex,
          onSelected: (index) => shell.goBranch(index),
          showLabels: true,
        ),
      ),
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({required this.label, this.empty = false});

  final String label;
  final bool empty;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: empty
          ? Stack(
              fit: StackFit.expand,
              children: [
                ShioriEmptyState(
                  key: const ValueKey('library-empty-browse'),
                  icon: Symbols.collections_bookmark_rounded,
                  title: '비어 있음',
                  message: '보관함이 비어 있어요',
                  actionLabel: '탐색',
                  onAction: () {},
                ),
                Positioned(
                  bottom: 125,
                  left: 920,
                  child: Focus(child: SizedBox(width: 80, height: 40)),
                ),
              ],
            )
          : Center(child: Text(label)),
    );
  }
}

void main() {
  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final router = GoRouter(
      initialLocation: '/MangaLibrary',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) => _PadShell(shell: shell),
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/MangaLibrary',
                  builder: (_, _) => const _Page(label: '만화', empty: true),
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/AnimeLibrary',
                  builder: (_, _) => const _Page(label: '활동'),
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/browse',
                  builder: (_, _) => const _Page(label: '탐색 화면'),
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/more',
                  builder: (_, _) => const _Page(label: '더보기 화면'),
                ),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        theme: buildShioriTheme(
          brightness: Brightness.dark,
          colors: FlexColor.schemesList[2].dark,
          tintSurfaces: false,
          blendLevel: 10,
          density: ShioriDensity.phone,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('repro: d-pad down from the empty library button reaches the bar', (
    tester,
  ) async {
    await pumpApp(tester);
    final injector = GamepadKeyInjectorGlitch();
    addTearDown(injector.dispose);

    // Focus the blue 탐색 button like the pad user did.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final button = find.byType(ShioriButton);
    expect(button, findsOneWidget);
    final focus = FocusManager.instance.primaryFocus;
    debugPrint(
      'focus after tab: ${focus?.debugLabel} rect=${focus?.rect} button=${tester.getRect(button)}',
    );

    injector.handleControl(GamepadControlGlitch.down, true);
    injector.handleControl(GamepadControlGlitch.down, false);
    await tester.pumpAndSettle();
    final after = FocusManager.instance.primaryFocus;
    debugPrint('focus after down: ${after?.debugLabel} rect=${after?.rect}');
    final bar = find.byType(FloatingNavBar);
    final barRect = tester.getRect(bar);
    expect(barRect.contains(after!.rect.center), isTrue);
    Future<void> press(GamepadControlGlitch control) async {
      injector.handleControl(control, true);
      injector.handleControl(control, false);
      await tester.pumpAndSettle();
    }

    injector.handleControl(GamepadControlGlitch.down, true);
    await tester.pump(const Duration(milliseconds: 500));
    injector.handleControl(GamepadControlGlitch.down, false);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, after);
    await press(GamepadControlGlitch.up);
    expect(FocusManager.instance.primaryFocus, focus);
    await press(GamepadControlGlitch.down);
    expect(FocusManager.instance.primaryFocus, after);
    await press(GamepadControlGlitch.back);
    expect(FocusManager.instance.primaryFocus, focus);
    await press(GamepadControlGlitch.menu);
    expect(FocusManager.instance.primaryFocus, after);
    await press(GamepadControlGlitch.previousTab);
    expect(FocusManager.instance.primaryFocus!.debugLabel, 'bottom-nav-3');
    await press(GamepadControlGlitch.nextTab);
    expect(FocusManager.instance.primaryFocus, after);
    await press(GamepadControlGlitch.right);
    await press(GamepadControlGlitch.right);
    await press(GamepadControlGlitch.right);
    await press(GamepadControlGlitch.left);
    expect(find.text('탐색 화면'), findsNothing);
    await press(GamepadControlGlitch.confirm);
    expect(find.text('탐색 화면'), findsOneWidget);
  });
  testWidgets(
    'native arrows enter the real bar and activate each destination',
    (tester) async {
      await pumpApp(tester);
      Future<void> key(LogicalKeyboardKey value) async {
        await tester.sendKeyEvent(value);
        await tester.pumpAndSettle();
      }

      await key(LogicalKeyboardKey.tab);
      final origin = FocusManager.instance.primaryFocus;
      await key(LogicalKeyboardKey.arrowDown);
      final bar = tester.getRect(find.byType(FloatingNavBar));
      expect(
        bar.contains(FocusManager.instance.primaryFocus!.rect.center),
        isTrue,
      );
      await key(LogicalKeyboardKey.arrowUp);
      expect(FocusManager.instance.primaryFocus, origin);
      await key(LogicalKeyboardKey.arrowDown);
      for (var i = 1; i <= 3; i++) {
        await key(LogicalKeyboardKey.arrowRight);
        expect(FocusManager.instance.primaryFocus!.debugLabel, 'bottom-nav-$i');
      }
      await key(LogicalKeyboardKey.enter);
      expect(find.text('더보기 화면'), findsOneWidget);
    },
  );
}
