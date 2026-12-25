import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/glitch/providers/player_input_glitch.dart';
import 'package:mangayomi/glitch/services/external_mpv_glitch.dart';
import 'package:mangayomi/glitch/utils/toast_glitch.dart';

class PlayerInputTilesGlitch extends ConsumerWidget {
  const PlayerInputTilesGlitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    final value =
        ref.watch(playerInputProviderGlitch).asData?.value ??
        PlayerInputGlitch.current;
    Future<void> save({bool? clickControls, int? seekSeconds}) async {
      try {
        await ref
            .read(playerInputProviderGlitch.notifier)
            .set(clickControls: clickControls, seekSeconds: seekSeconds);
      } catch (_) {
        if (context.mounted) toastSaveFailedGlitch(context);
      }
    }

    return Column(
      children: [
        ShioriSwitchRow(
          title: ko ? '클릭으로 컨트롤 표시' : 'Show controls on click',
          value: value.clickControls,
          onChanged: (v) => save(clickControls: v),
        ),
        ShioriSettingRow(
          title: ko ? '방향키 탐색 간격' : 'Arrow key seek interval',
          trailing: Text(
            ko ? '${value.seekSeconds}초' : '${value.seekSeconds} s',
          ),
          onTap: () async {
            final text = await showShioriPrompt(
              context,
              title: ko ? '방향키 탐색 간격' : 'Arrow key seek interval',
              confirmLabel: ko ? '확인' : 'OK',
              initialValue: '${value.seekSeconds}',
              message: ko
                  ? '1–$playerSeekMaxSecondsGlitch초'
                  : '1–$playerSeekMaxSecondsGlitch s',
              keyboardType: TextInputType.number,
              validator: (text) =>
                  validPlayerSeekSecondsGlitch(int.tryParse(text.trim()))
                  ? null
                  : (ko
                        ? '1–$playerSeekMaxSecondsGlitch초'
                        : '1–$playerSeekMaxSecondsGlitch s'),
            );
            final seconds = text == null ? null : int.parse(text.trim());
            if (seconds != null && context.mounted) {
              await save(seekSeconds: seconds);
            }
          },
        ),
        ValueListenableBuilder<ExternalPlayerModeGlitch>(
          valueListenable: ExternalPlayerSettingsGlitch.mode,
          builder: (context, mode, _) => ShioriSettingRow(
            title: ko
                ? '외부 플레이어 (MAKO/lsfg)'
                : 'External player (MAKO/lsfg)',
            subtitle: mode == ExternalPlayerModeGlitch.off
                ? (ko
                      ? '외부 mpv(Vulkan 출력)로 재생해 MAKO/lsfg 프레임 생성을 씁니다. 앱 내장 플레이어는 OpenGL이라 Vulkan 레이어가 붙지 않습니다.'
                      : 'Plays in an external mpv (Vulkan output) so MAKO/lsfg frame generation can attach; the embedded player is OpenGL.')
                : mode.subtitle(ko),
            trailing: Text(mode.title(ko)),
            onTap: () async {
              final picked = await showShioriChoice<ExternalPlayerModeGlitch>(
                context,
                title: ko
                    ? '외부 플레이어 (MAKO/lsfg)'
                    : 'External player (MAKO/lsfg)',
                selected: mode,
                options: [
                  for (final option in ExternalPlayerModeGlitch.values)
                    ShioriChoice(
                      option,
                      option.title(ko),
                      subtitle: option.subtitle(ko),
                    ),
                ],
              );
              if (picked == null || picked == mode) return;
              try {
                await ExternalPlayerSettingsGlitch.set(picked);
              } catch (_) {
                if (context.mounted) toastSaveFailedGlitch(context);
              }
            },
          ),
        ),
      ],
    );
  }
}
