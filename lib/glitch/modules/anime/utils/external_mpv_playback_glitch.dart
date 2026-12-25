import 'dart:async';

import 'package:mangayomi/glitch/providers/video_enhance_glitch.dart';
import 'package:mangayomi/glitch/services/external_mpv_glitch.dart';
import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:mangayomi/glitch/utils/toast_glitch.dart';

/// Hands one episode to an external mpv (Vulkan output + adaptive MAKO) and
/// reports the last playback position when it exits.
///
/// Returns false when the MAKO toggle is off or mpv is unavailable, so the
/// caller falls back to the in-app player.
class ExternalMpvPlaybackGlitch {
  ExternalMpvSessionGlitch? _session;

  Future<bool> openEpisode({
    required String resource,
    required Future<Map<String, String>?> Function() headers,
    required Duration start,
    required void Function(Duration position) onPosition,
    required void Function(Duration position) onExit,
    double? targetFps,
  }) async {
    if (!ExternalPlayerSettingsGlitch.mako.value) return false;
    ExternalMpvSessionGlitch? session;
    try {
      session = await ExternalMpvGlitch.launch(
        url: resource,
        headers: await headers(),
        start: start,
        title: 'Mangayomi Glitch',
        targetFps: targetFps ?? displayRefreshRateGlitch(),
        onPosition: onPosition,
      );
    } catch (error) {
      botToast(
        appKoGlitch
            ? '외부 mpv를 실행하지 못했습니다: $error'
            : 'Could not start external mpv: $error',
        second: 5,
      );
    }
    if (session == null) {
      botToast(
        appKoGlitch
            ? 'mpv를 찾지 못해 앱 플레이어로 재생합니다.'
            : 'mpv was not found; playing in the in-app player.',
        second: 5,
      );
      return false;
    }
    await close();
    _session = session;
    botToast(
      appKoGlitch
          ? '외부 mpv(MAKO 적응형)에서 재생합니다.'
          : 'Playing in external mpv (adaptive MAKO).',
      second: 3,
    );
    unawaited(_watch(session, onExit));
    return true;
  }

  Future<void> _watch(
    ExternalMpvSessionGlitch session,
    void Function(Duration position) onExit,
  ) async {
    final code = await session.process.exitCode;
    if (!identical(_session, session)) return;
    _session = null;
    final last = session.lastPosition;
    if (last != null) onExit(last);
    if (code != 0) {
      botToast(
        appKoGlitch
            ? '외부 mpv가 오류로 종료되었습니다 (코드 $code).'
            : 'External mpv exited with code $code.',
        second: 4,
      );
    }
  }

  Future<void> close() async {
    final session = _session;
    _session = null;
    await session?.close();
  }
}
