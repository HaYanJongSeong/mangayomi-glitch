import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// App-wide handler for the gamepad Back button (injected as
/// [LogicalKeyboardKey.gameButtonB]).
///
/// The desktop app otherwise has no keyboard "back": Escape only dismisses
/// modal barriers (DismissIntent), and the TV back wrapper is only enabled on
/// a television. A focusable route, dialog, menu or reader that already
/// consumes gameButtonB handles it first; only when every inner handler
/// ignores the key does this ancestor call [onBack], which mirrors the mouse
/// back button ([GoRouter.canPop] → [GoRouter.pop]).
class GamepadBackGlitch extends StatelessWidget {
  const GamepadBackGlitch({
    super.key,
    required this.onBack,
    required this.child,
  });

  final bool Function() onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: (node, event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.gameButtonB &&
          onBack()) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: child,
  );
}
