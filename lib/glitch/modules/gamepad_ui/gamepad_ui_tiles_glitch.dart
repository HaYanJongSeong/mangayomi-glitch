import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/glitch/modules/gamepad_ui/gamepad_ui_settings_glitch.dart';
import 'package:mangayomi/glitch/services/gamepad_keyboard_glitch.dart';
import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:mangayomi/glitch/utils/toast_glitch.dart';

/// Settings for the pad-optimised UI (Glitch › Gamepad).
class GamepadUiTilesGlitch extends ConsumerWidget {
  const GamepadUiTilesGlitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    final settings = ref.watch(gamepadUiSettingsProviderGlitch);
    Future<void> save({
      bool? hintBar,
      bool? focusHighlight,
      bool? detailPanel,
    }) async {
      try {
        await ref
            .read(gamepadUiSettingsProviderGlitch.notifier)
            .updateValues(
              hintBar: hintBar,
              focusHighlight: focusHighlight,
              detailPanel: detailPanel,
            );
      } catch (_) {
        if (context.mounted) toastSaveFailedGlitch(context);
      }
    }

    return Column(
      children: [
        ValueListenableBuilder<bool>(
          valueListenable: GamepadGlitch.connected,
          builder: (context, connected, _) => ShioriSettingRow(
            title: ko ? '연결 상태' : 'Connection',
            subtitle: connected
                ? (ko ? '게임패드가 연결되어 있습니다.' : 'A gamepad is connected.')
                : (ko
                      ? '게임패드가 연결되면 패드 UI가 켜집니다.'
                      : 'The pad UI turns on when a gamepad is connected.'),
            trailing: Text(
              connected ? (ko ? '연결됨' : 'Connected') : (ko ? '없음' : 'None'),
            ),
            enabled: false,
          ),
        ),
        ShioriSwitchRow(
          title: ko ? '버튼 힌트 바' : 'Button hint bar',
          subtitle: ko
              ? '게임패드가 연결됐을 때만 화면 아래에 버튼 안내를 표시합니다.'
              : 'Shows button hints at the bottom only while a gamepad is connected.',
          value: settings.hintBar,
          onChanged: (value) => save(hintBar: value),
        ),
        ShioriSwitchRow(
          title: ko ? '강한 포커스 표시' : 'Strong focus highlight',
          subtitle: ko
              ? '선택 항목에 외곽선·글로우를 그리고, 화면 밖이면 자동으로 스크롤합니다.'
              : 'Draws an outline and glow on the focused item and scrolls it into view.',
          value: settings.focusHighlight,
          onChanged: (value) => save(focusHighlight: value),
        ),
        ShioriSwitchRow(
          title: ko ? '선택 항목 상세' : 'Selected item details',
          subtitle: ko
              ? '선택한 항목의 제목·썸네일·정보를 카드로 보여줍니다.'
              : 'Shows the focused item’s title, thumbnail and info in a card.',
          value: settings.detailPanel,
          onChanged: (value) => save(detailPanel: value),
        ),
      ],
    );
  }
}
