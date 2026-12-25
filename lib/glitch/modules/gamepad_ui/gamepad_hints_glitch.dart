import 'package:mangayomi/glitch/services/gamepad_keyboard_glitch.dart';

/// One entry of the pad hint bar: which button glyph and what it does on the
/// current screen.
class GamepadHintGlitch {
  const GamepadHintGlitch(this.glyph, this.label);

  final GamepadHintButtonGlitch glyph;
  final String label;

  @override
  bool operator ==(Object other) =>
      other is GamepadHintGlitch && other.glyph == glyph && other.label == label;

  @override
  int get hashCode => Object.hash(glyph, label);
}

/// Button hints for the current route.
///
/// The mappings are the real ones the app already handles: D-pad and hat are
/// arrow keys (focus traversal; page turn in the reader; seek/volume in the
/// player), A is Enter, B is the back key, Start is mediaPlayPause, and the
/// sticks/clicks drive the virtual mouse.
List<GamepadHintGlitch> gamepadHintsGlitch(
  String location, {
  required bool ko,
}) {
  final path = location.toLowerCase();
  if (path.contains('animeplayer')) {
    return [
      GamepadHintGlitch(
        GamepadHintButtonGlitch.dpad,
        ko ? '탐색·볼륨' : 'Seek / volume',
      ),
      GamepadHintGlitch(GamepadHintButtonGlitch.a, ko ? '선택' : 'Select'),
      GamepadHintGlitch(GamepadHintButtonGlitch.b, ko ? '뒤로' : 'Back'),
      GamepadHintGlitch(
        GamepadHintButtonGlitch.start,
        ko ? '재생/일시정지' : 'Play / pause',
      ),
      GamepadHintGlitch(
        GamepadHintButtonGlitch.leftStick,
        ko ? 'L/R 스틱 커서' : 'L/R stick cursor',
      ),
      GamepadHintGlitch(
        GamepadHintButtonGlitch.r3,
        ko ? '왼쪽 클릭' : 'Left click',
      ),
      GamepadHintGlitch(
        GamepadHintButtonGlitch.l3,
        ko ? '오른쪽 클릭' : 'Right click',
      ),
    ];
  }
  if (path.contains('reader')) {
    return [
      GamepadHintGlitch(
        GamepadHintButtonGlitch.dpad,
        ko ? '이전/다음 쪽' : 'Previous / next page',
      ),
      GamepadHintGlitch(GamepadHintButtonGlitch.a, ko ? '선택' : 'Select'),
      GamepadHintGlitch(GamepadHintButtonGlitch.b, ko ? '뒤로' : 'Back'),
      GamepadHintGlitch(
        GamepadHintButtonGlitch.leftStick,
        ko ? 'L/R 스틱 커서' : 'L/R stick cursor',
      ),
      GamepadHintGlitch(
        GamepadHintButtonGlitch.r3,
        ko ? '왼쪽 클릭' : 'Left click',
      ),
      GamepadHintGlitch(
        GamepadHintButtonGlitch.l3,
        ko ? '오른쪽 클릭' : 'Right click',
      ),
    ];
  }
  return [
    GamepadHintGlitch(GamepadHintButtonGlitch.dpad, ko ? '이동' : 'Move'),
    GamepadHintGlitch(GamepadHintButtonGlitch.a, ko ? '선택' : 'Select'),
    GamepadHintGlitch(GamepadHintButtonGlitch.b, ko ? '뒤로' : 'Back'),
    GamepadHintGlitch(
      GamepadHintButtonGlitch.leftStick,
      ko ? 'L/R 스틱 커서' : 'L/R stick cursor',
    ),
    GamepadHintGlitch(
      GamepadHintButtonGlitch.r3,
      ko ? '왼쪽 클릭' : 'Left click',
    ),
    GamepadHintGlitch(
      GamepadHintButtonGlitch.l3,
      ko ? '오른쪽 클릭' : 'Right click',
    ),
  ];
}
