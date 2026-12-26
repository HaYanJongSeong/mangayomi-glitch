import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/glitch/services/gamepad_evdev_glitch.dart';
import 'package:mangayomi/glitch/services/gamepad_keyboard_glitch.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/modules/library/widgets/search_text_form_field.dart';

void main() {
  testWidgets('pad input does not disturb Hangul composition in search field', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        home: Scaffold(
          body: Row(children: [SeachFormTextField(
            controller: controller,
            autofocus: true,
            onChanged: (_) {},
            onPressed: () {},
            onSuffixPressed: () {},
          )]),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // A Korean syllable is mid-composition in the search field.
    const composingValue = TextEditingValue(
      text: '검색',
      selection: TextSelection.collapsed(offset: 2),
      composing: TextRange(start: 1, end: 2),
    );
    controller.value = composingValue;
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorStateOfType<EditableTextState>(),
      isNotNull,
    );

    final injector = GamepadKeyInjectorGlitch();
    addTearDown(injector.dispose);

    Future<void> press(GamepadControlGlitch control) async {
      injector.handleControl(control, true);
      injector.handleControl(control, false);
      await tester.pump();
    }

    for (final control in [
      GamepadControlGlitch.left,
      GamepadControlGlitch.right,
      GamepadControlGlitch.up,
      GamepadControlGlitch.down,
      GamepadControlGlitch.confirm,
      GamepadControlGlitch.menu,
    ]) {
      await press(control);
      expect(
        controller.value,
        composingValue,
        reason: '${control.name} must not commit or move Hangul composition',
      );
    }

    // Once composition has settled, the pad's text keys work again.
    controller.value = const TextEditingValue(
      text: '검색',
      selection: TextSelection.collapsed(offset: 2),
    );
    await tester.pump();
    await press(GamepadControlGlitch.left);
    expect(controller.value.selection.baseOffset, 1);
  });
}
