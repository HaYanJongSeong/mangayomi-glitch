import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/modules/gamepad_ui/gamepad_ui_overlay_glitch.dart';
import 'package:mangayomi/glitch/modules/widgets/gamepad_back_glitch.dart';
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

class _LibraryPage extends StatelessWidget {
  const _LibraryPage({required this.libraryNode});

  final FocusNode libraryNode;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: ElevatedButton(
        focusNode: libraryNode,
        autofocus: true,
        onPressed: () {},
        child: const Text('보관함 버튼'),
      ),
    ),
  );
}

class _BrowsePage extends StatelessWidget {
  const _BrowsePage({
    required this.browseNode,
    required this.popupTriggerNode,
  });

  final FocusNode browseNode;
  final FocusNode popupTriggerNode;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ElevatedButton(
            focusNode: browseNode,
            onPressed: () {},
            child: const Text('탐색 항목'),
          ),
          ElevatedButton(
            focusNode: popupTriggerNode,
            onPressed: () => showDialog<void>(
              context: context,
              useRootNavigator: false,
              builder: (dialogContext) => AlertDialog(
                content: TextButton(
                  autofocus: true,
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('팝업 버튼'),
                ),
              ),
            ),
            child: const Text('팝업 열기'),
          ),
        ],
      ),
    ),
  );
}

class _MorePage extends StatelessWidget {
  const _MorePage({required this.moreNode});

  final FocusNode moreNode;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: ElevatedButton(
        focusNode: moreNode,
        onPressed: () => context.push('/settings'),
        child: const Text('설정 열기'),
      ),
    ),
  );
}

class _SettingsPage extends StatelessWidget {
  const _SettingsPage({required this.settingsNode});

  final FocusNode settingsNode;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: ElevatedButton(
        focusNode: settingsNode,
        onPressed: () {},
        child: const Text('설정 화면'),
      ),
    ),
  );
}

void main() {
  setUp(() => GamepadGlitch.connected.value = true);
  tearDown(() => GamepadGlitch.connected.value = false);

  testWidgets(
    'pad returns focus to the visible tab, keeps popups, and restores focus '
    'after settings navigation',
    (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final libraryNode = FocusNode(debugLabel: 'library-content');
      final browseNode = FocusNode(debugLabel: 'browse-content');
      final popupTriggerNode = FocusNode(debugLabel: 'popup-trigger');
      final moreNode = FocusNode(debugLabel: 'more-content');
      final settingsNode = FocusNode(debugLabel: 'settings-content');
      addTearDown(() {
        libraryNode.dispose();
        browseNode.dispose();
        popupTriggerNode.dispose();
        moreNode.dispose();
        settingsNode.dispose();
      });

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
                    builder: (_, _) => _LibraryPage(libraryNode: libraryNode),
                  ),
                ],
              ),
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: '/browse',
                    builder: (_, _) => _BrowsePage(
                      browseNode: browseNode,
                      popupTriggerNode: popupTriggerNode,
                    ),
                  ),
                ],
              ),
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: '/more',
                    builder: (_, _) => _MorePage(moreNode: moreNode),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: '/settings',
            builder: (_, _) => _SettingsPage(settingsNode: settingsNode),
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
          builder: (context, child) => GamepadBackGlitch(
            onBack: () {
              if (!router.canPop()) return false;
              router.pop();
              return true;
            },
            child: GamepadUiOverlayGlitch(child: child!),
          ),
        ),
      );
      await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pump();
      expect(libraryNode.hasPrimaryFocus, isTrue);

      final injector = GamepadKeyInjectorGlitch();
      addTearDown(injector.dispose);

      Future<void> press(GamepadControlGlitch control) async {
        injector.handleControl(control, true);
        injector.handleControl(control, false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pump();
      }

      // Enter the bar, move to Browse and select it.
      await press(GamepadControlGlitch.down);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'bottom-nav-0');
      await press(GamepadControlGlitch.right);
      await press(GamepadControlGlitch.confirm);
      expect(find.text('탐색 항목'), findsOneWidget);

      // Up from the bar must focus the visible Browse page, not the offstage
      // library button the bar was originally entered from.
      await press(GamepadControlGlitch.up);
      expect(
        FocusManager.instance.primaryFocus,
        browseNode,
        reason: 'focus must land on the visible tab, not the hidden library',
      );

      // Open a popup in the branch navigator; Menu must not pull focus to the
      // bar behind the popup.
      popupTriggerNode.requestFocus();
      await tester.pump();
      await press(GamepadControlGlitch.confirm);
      expect(find.text('팝업 버튼'), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<FloatingNavBar>(),
        isNull,
      );
      await press(GamepadControlGlitch.menu);
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<FloatingNavBar>(),
        isNull,
        reason: 'bar must not steal pad focus while a popup is open',
      );
      expect(find.text('팝업 버튼'), findsOneWidget);

      // Confirm closes the popup and focus returns to its trigger.
      await press(GamepadControlGlitch.confirm);
      expect(find.text('팝업 버튼'), findsNothing);
      expect(popupTriggerNode.hasPrimaryFocus, isTrue);

      // Switch to More via the bar, then up into the visible More page.
      await press(GamepadControlGlitch.menu);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'bottom-nav-1');
      await press(GamepadControlGlitch.right);
      await press(GamepadControlGlitch.confirm);
      expect(find.text('설정 열기'), findsOneWidget);
      await press(GamepadControlGlitch.up);
      expect(FocusManager.instance.primaryFocus, moreNode);

      // A opens Settings; the pushed page gets a focused widget for the pad.
      await press(GamepadControlGlitch.confirm);
      expect(find.text('설정 화면'), findsOneWidget);
      expect(
        settingsNode.hasPrimaryFocus,
        isTrue,
        reason: 'a pushed route needs a starting focus for the pad',
      );

      // B pops back and returns focus to the settings trigger.
      await press(GamepadControlGlitch.back);
      expect(find.text('설정 화면'), findsNothing);
      expect(find.text('설정 열기'), findsOneWidget);
      expect(
        moreNode.hasPrimaryFocus,
        isTrue,
        reason: 'closing the pushed page must restore the trigger focus',
      );
    },
  );
}
