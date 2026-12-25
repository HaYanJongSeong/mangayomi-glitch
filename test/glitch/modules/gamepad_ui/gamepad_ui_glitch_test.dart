import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/modules/gamepad_ui/gamepad_detail_glitch.dart';
import 'package:mangayomi/glitch/modules/gamepad_ui/gamepad_hints_glitch.dart';
import 'package:mangayomi/glitch/modules/gamepad_ui/gamepad_ui_overlay_glitch.dart';
import 'package:mangayomi/glitch/modules/gamepad_ui/gamepad_ui_settings_glitch.dart';
import 'package:mangayomi/glitch/services/gamepad_keyboard_glitch.dart';

void main() {
  group('gamepadHintsGlitch', () {
    test('shows screen-specific hints for player, reader and other screens', () {
      final player = gamepadHintsGlitch('/animePlayerView', ko: true);
      expect(
        player.map((h) => h.glyph),
        containsAll([
          GamepadHintButtonGlitch.dpad,
          GamepadHintButtonGlitch.a,
          GamepadHintButtonGlitch.b,
          GamepadHintButtonGlitch.start,
          GamepadHintButtonGlitch.leftStick,
          GamepadHintButtonGlitch.r3,
          GamepadHintButtonGlitch.l3,
        ]),
      );
      expect(player.any((h) => h.label.contains('재생')), isTrue);

      final reader = gamepadHintsGlitch('/mangaReaderView', ko: true);
      expect(reader.any((h) => h.label.contains('쪽')), isTrue);
      expect(
        reader.any((h) => h.glyph == GamepadHintButtonGlitch.start),
        isFalse,
      );

      final home = gamepadHintsGlitch('/MangaLibrary', ko: false);
      expect(home.first.label, 'Move');
      expect(home.any((h) => h.label == 'Back'), isTrue);
      expect(
        home.any((h) => h.glyph == GamepadHintButtonGlitch.leftStick),
        isTrue,
      );
    });

    test('either stick highlights the shared stick hint', () {
      expect(
        GamepadHintBarGlitch.isActive(GamepadHintButtonGlitch.leftStick, {
          GamepadHintButtonGlitch.rightStick,
        }),
        isTrue,
      );
      expect(
        GamepadHintBarGlitch.isActive(GamepadHintButtonGlitch.a, {
          GamepadHintButtonGlitch.b,
        }),
        isFalse,
      );
    });
  });

  group('GamepadHintBarGlitch', () {
    testWidgets('renders every hint and highlights the pressed button', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: GamepadHintBarGlitch(
                hints: gamepadHintsGlitch('/MangaLibrary', ko: true),
                pressed: {GamepadHintButtonGlitch.a},
              ),
            ),
          ),
        ),
      );
      expect(find.text('D-PAD'), findsOneWidget);
      expect(find.text('A'), findsOneWidget);
      expect(find.text('선택'), findsOneWidget);
      expect(find.text('뒤로'), findsOneWidget);
      expect(find.text('L/R'), findsOneWidget);
      expect(find.text('R3'), findsOneWidget);
      expect(find.text('L3'), findsOneWidget);
      final scale = tester.widget<AnimatedScale>(
        find.ancestor(
          of: find.text('A'),
          matching: find.byType(AnimatedScale),
        ),
      );
      expect(scale.scale, lessThan(1));
    });
  });

  group('GamepadDetailPanelGlitch', () {
    testWidgets('shows the title, subtitle and info lines', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: GamepadDetailPanelGlitch(
              detail: GamepadItemDetailGlitch(
                title: '테스트 작품',
                subtitle: '테스트 소스',
                lines: ['작가 홍길동', '장르 액션, 판타지'],
              ),
            ),
          ),
        ),
      );
      expect(find.text('테스트 작품'), findsOneWidget);
      expect(find.text('테스트 소스'), findsOneWidget);
      expect(find.text('작가 홍길동'), findsOneWidget);
      expect(find.text('장르 액션, 판타지'), findsOneWidget);
    });
  });

  group('GamepadDetailScopeGlitch', () {
    testWidgets('publishes detail to descendants', (tester) async {
      GamepadItemDetailGlitch? seen;
      await tester.pumpWidget(
        MaterialApp(
          home: GamepadDetailScopeGlitch(
            detail: const GamepadItemDetailGlitch(title: '작품'),
            child: Builder(
              builder: (context) {
                seen = GamepadDetailScopeGlitch.maybeOf(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      expect(seen?.title, '작품');
    });
  });

  group('GamepadUiSettingsStoreGlitch', () {
    test('defaults to everything on and round-trips changes', () async {
      final dir = Directory.systemTemp.createTempSync('gamepad_ui_settings_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = GamepadUiSettingsStoreGlitch(() async => dir);
      expect(await store.load(), GamepadUiSettingsGlitch.defaults);
      const changed = GamepadUiSettingsGlitch(
        hintBar: false,
        focusHighlight: true,
        detailPanel: false,
      );
      await store.save(changed);
      expect(await store.load(), changed);
    });
  });
}
