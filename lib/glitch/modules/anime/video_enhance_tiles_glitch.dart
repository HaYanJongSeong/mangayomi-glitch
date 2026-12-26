import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:shiori/shiori.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/modules/anime/video_enhance_glitch.dart';
import 'package:mangayomi/glitch/modules/browse/extension/extension_upscale_tile_glitch.dart';
import 'package:mangayomi/glitch/services/external_mpv_glitch.dart';
import 'package:mangayomi/glitch/utils/duo_glitch.dart';
import 'package:mangayomi/glitch/utils/toast_glitch.dart';

class VideoEnhanceTileGlitch extends ConsumerWidget {
  const VideoEnhanceTileGlitch(this.option, {super.key});
  final VideoEnhanceGlitch option;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    final setting = ref.watch(videoEnhanceProviderGlitch(option));
    return ShioriSwitchRow(
      title: option.title(ko),
      value: setting.asData?.value ?? false,
      onChanged: !setting.hasValue
          ? null
          : (value) async {
              try {
                await ref
                    .read(videoEnhanceProviderGlitch(option).notifier)
                    .set(value);
              } catch (_) {
                if (context.mounted) toastSaveFailedGlitch(context);
              }
            },
    );
  }
}

class VideoModeTileGlitch<T extends UpscaleChoiceGlitch>
    extends ConsumerWidget {
  const VideoModeTileGlitch({
    super.key,
    required this.provider,
    required this.title,
    required this.choices,
    this.subtitle,
  });
  final AsyncNotifierProvider<VideoModeSettingGlitch<T>, T> provider;
  final String Function(bool ko) title;
  final List<T> choices;
  final String? Function(T mode, bool ko)? subtitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    final setting = ref.watch(provider);
    final saved = setting.asData?.value;
    final current = choices.contains(saved) ? saved! : choices.first;
    final currentSubtitle = subtitle?.call(current, ko);
    return ShioriSettingRow(
      title: title(ko),
      subtitle: currentSubtitle,
      trailing: Text(current.title(ko)),
      enabled: setting.hasValue,
      onTap: () async {
        final picked = await showShioriChoice<T>(
          context,
          title: title(ko),
          selected: current,
          options: [
            for (final mode in choices)
              ShioriChoice(
                mode,
                mode.title(ko),
                subtitle: subtitle?.call(mode, ko),
              ),
          ],
        );
        if (picked == null || picked == current) return;
        try {
          await ref.read(provider.notifier).set(picked);
        } catch (_) {
          if (context.mounted) toastSaveFailedGlitch(context);
        }
      },
    );
  }
}

class VideoEnhanceSectionGlitch extends StatelessWidget {
  const VideoEnhanceSectionGlitch({super.key, this.padding, this.sourceId});
  final EdgeInsetsGeometry? padding;
  final int? sourceId;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          padding ?? const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Column(
        children: [
          VideoUpscaleTilesGlitch(sourceId: sourceId),
          const VideoEnhanceTileGlitch(VideoEnhanceGlitch.overlay),
        ],
      ),
    );
  }
}

class VideoUpscaleTilesGlitch extends ConsumerWidget {
  const VideoUpscaleTilesGlitch({super.key, this.sourceId});
  final int? sourceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final choices = ref.watch(videoUpscaleChoicesProviderGlitch);
    return Column(
      children: [
        if (frameInterpolationAdaptiveSupportedGlitch()) ...[
          if (!Platform.isLinux)
            const FrameInterpolationAdaptiveTileGlitch(),
          const MakoFrameInterpolationTileGlitch(),
        ],
        if (sourceId case final id?)
          ExtensionUpscaleTileGlitch(
            sourceId: id,
            provider: extensionVideoUpscaleProviderGlitch,
            choices: choices,
            inherited: ref
                .watch(effectiveVideoUpscaleProviderGlitch(null))
                .asData
                ?.value,
          ),
        VideoModeTileGlitch(
          provider: videoUpscaleModeProviderGlitch,
          title: (ko) => ko ? '기본 업스케일' : 'Default upscale',
          choices: choices,
        ),
      ],
    );
  }
}

/// On/off switch for the built-in adaptive frame interpolation.
///
/// There are no user-facing levels (Low/High are gone): the runtime targets
/// the display refresh rate, does nothing when the source is already at or
/// above it, and turns itself off under load.
class FrameInterpolationAdaptiveTileGlitch extends ConsumerWidget {
  const FrameInterpolationAdaptiveTileGlitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    final setting = ref.watch(videoInterpolationAdaptiveProviderGlitch);
    return ShioriSwitchRow(
      title: ko ? '프레임 보간 (적응형)' : 'Frame interpolation (adaptive)',
      subtitle: ko
          ? '디스플레이 주사율에 맞춰 보간 · 원본 fps가 주사율 이상이면 끔 · 부하 시 자동 해제'
          : 'Interpolates up to the display refresh · off when the source is already there · turns off under load',
      value: setting.asData?.value ?? false,
      onChanged: !setting.hasValue
          ? null
          : (value) async {
              try {
                await ref
                    .read(videoInterpolationAdaptiveProviderGlitch.notifier)
                    .set(value);
              } catch (_) {
                if (context.mounted) toastSaveFailedGlitch(context);
              }
            },
    );
  }
}

/// On/off switch for adaptive MAKO frame generation through an external mpv
/// (Vulkan output). Independent from the built-in toggle.
class MakoFrameInterpolationTileGlitch extends StatelessWidget {
  const MakoFrameInterpolationTileGlitch({super.key});

  @override
  Widget build(BuildContext context) {
    final ko = context.koGlitch;
    return ValueListenableBuilder<bool>(
      valueListenable: ExternalPlayerSettingsGlitch.mako,
      builder: (context, value, _) => ShioriSwitchRow(
        title: ko
            ? 'MAKO 프레임 보간 (적응형)'
            : 'MAKO frame interpolation (adaptive)',
        subtitle: ExternalPlayerSettingsGlitch.engineActive
            ? (ko
                  ? 'Vulkan 엔진으로 모든 영상을 앱 안에서 재생합니다.'
                  : 'All videos play in the app with the Vulkan engine.')
            : defaultTargetPlatform == TargetPlatform.linux
            ? (ko ? '기본값: MAKO 적응형 60fps · 비활성 시 원본 재생 · 변경 후 재시작' : 'MAKO adaptive 60 fps by default. Restart after changes.')
            : ko
            ? 'X11/XWayland에서 앱 안에 mpv(Vulkan) 표시 · 화면 주사율에 맞춰 조절 · Wayland 등 미지원 시 내장 재생'
            : 'Embedded mpv (Vulkan) on X11/XWayland · targets display refresh · built-in playback on Wayland or when unavailable',
        value: value,
        onChanged: (value) async {
          try {
            await ExternalPlayerSettingsGlitch.set(value);
            if (context.mounted && defaultTargetPlatform == TargetPlatform.linux) {
              botToast(
                ko
                    ? 'MAKO 엔진 설정을 적용하려면 앱을 다시 시작하세요.'
                    : 'Restart the app to apply the MAKO engine setting.',
                second: 4,
              );
            }
          } catch (_) {
            if (context.mounted) toastSaveFailedGlitch(context);
          }
        },
      ),
    );
  }
}

Rect videoPictureRectGlitch(Size box, Size video, BoxFit fit) {
  if (video.isEmpty || box.isEmpty) return Offset.zero & box;
  final size = applyBoxFit(fit, video, box).destination;
  return Alignment.center
      .inscribe(size, Offset.zero & box)
      .intersect(Offset.zero & box);
}

class VideoStatsOverlayGlitch extends StatelessWidget {
  const VideoStatsOverlayGlitch(
    this.stats, {
    super.key,
    this.fit = BoxFit.contain,
  });
  final ValueListenable<VideoStatsGlitch?> stats;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final ko = context.koGlitch;
    return ValueListenableBuilder<VideoStatsGlitch?>(
      valueListenable: stats,
      builder: (context, value, _) {
        if (value == null) return const SizedBox.shrink();
        final video = Size(value.width.toDouble(), value.height.toDouble());
        if (video.isEmpty) return const SizedBox.shrink();
        final padding = MediaQuery.paddingOf(context);
        final safe = DuoGlitch.current ? padding.copyWith(right: 0) : padding;
        return Positioned.fill(
          child: IgnorePointer(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final box = constraints.biggest;
                final picture = videoPictureRectGlitch(box, video, fit);
                return Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    padding: EdgeInsets.only(
                      top: math.max(picture.top, safe.top) + ShioriSpace.s8,
                      right:
                          math.max(box.width - picture.right, safe.right) +
                          ShioriSpace.s8,
                    ),
                    child: _label(value.lines(ko).join('\n')),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _label(String text) => DecoratedBox(
    decoration: BoxDecoration(
      color: ShioriScrim.underText,
      // shiori: compact diagnostic HUD must not cover video content
      borderRadius: BorderRadius.circular(4),
    ),
    child: Padding(
      // shiori: compact diagnostic HUD, tighter than the spacing scale
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          // shiori: compact diagnostic HUD, independent of player controls
          fontSize: 10,
          height: 1.3,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    ),
  );
}

class ShadersGateGlitch extends ConsumerWidget {
  const ShadersGateGlitch({
    super.key,
    required this.child,
    this.sourceId,
    this.muted = false,
  });
  final Widget child;
  final int? sourceId;
  final bool muted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locked =
        (ref
                .watch(effectiveVideoUpscaleProviderGlitch(sourceId))
                .asData
                ?.value ??
            VideoUpscaleModeGlitch.off) !=
        VideoUpscaleModeGlitch.off;
    if (!locked) return child;
    final ko = context.koGlitch;
    final title = ko
        ? '업스케일 사용 중에는 셰이더를 끕니다.'
        : 'Shaders are off while upscale is on.';
    if (muted) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(ShioriSpace.s24),
          child: Text(
            title,
            style: TextStyle(color: context.shiori.color.fgMuted),
          ),
        ),
      );
    }
    return ShioriSettingRow(enabled: false, title: title);
  }
}
