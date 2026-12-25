import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:mangayomi/glitch/providers/video_enhance_glitch.dart';
import 'package:mangayomi/glitch/services/external_mpv_glitch.dart';
import 'package:mangayomi/glitch/services/x11_embed_glitch.dart';
import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:mangayomi/glitch/utils/toast_glitch.dart';

/// GLITCH: wraps the video surface and reports its rect (Flutter view
/// coordinates, logical pixels) to [ExternalMpvPlaybackGlitch] so the embedded
/// X11 mpv child window covers exactly the video area.
class X11EmbedHostGlitch extends StatefulWidget {
  const X11EmbedHostGlitch({
    super.key,
    required this.playback,
    required this.child,
  });

  final ExternalMpvPlaybackGlitch playback;
  final Widget child;

  @override
  State<X11EmbedHostGlitch> createState() => _X11EmbedHostGlitchState();
}

class _X11EmbedHostGlitchState extends State<X11EmbedHostGlitch> {
  final GlobalKey _key = GlobalKey();

  Rect? _measure() {
    final object = _key.currentContext?.findRenderObject();
    if (object is! RenderBox || !object.hasSize) return null;
    return object.localToGlobal(Offset.zero) & object.size;
  }

  void _sync() {
    if (!widget.playback.embedded) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(widget.playback.updateEmbedRect(_measure()));
    });
  }

  @override
  void initState() {
    super.initState();
    widget.playback.embedRectProvider = _measure;
  }

  @override
  void didUpdateWidget(covariant X11EmbedHostGlitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.playback, widget.playback)) {
      widget.playback.embedRectProvider = _measure;
    }
  }

  @override
  void dispose() {
    if (widget.playback.embedRectProvider == _measure) {
      widget.playback.embedRectProvider = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _sync(); // rebuilds (resize, docked layout) keep the area aligned
    return KeyedSubtree(key: _key, child: widget.child);
  }
}

/// Hands one episode to an external mpv (Vulkan output + adaptive MAKO) and
/// reports the last playback position when it exits.
///
/// On X11/XWayland the mpv output is embedded into a native child window of
/// the Flutter window (see [X11EmbedGlitch] and the runner's
/// `glitch/x11_embed` channel) so MAKO attaches inside the app window. On
/// Wayland, or when the child window cannot be created, mpv opens its own
/// window as before.
///
/// Returns false when the MAKO toggle is off or mpv is unavailable, so the
/// caller falls back to the in-app player.
class ExternalMpvPlaybackGlitch {
  ExternalMpvSessionGlitch? _session;
  int? _embedXid; // GLITCH: X11 child window hosting mpv (null = own window)
  Rect? _embedRect; // GLITCH: last rect sent for the embed area

  /// GLITCH: set by the player's host widget; returns the video surface rect
  /// in Flutter view coordinates (logical pixels).
  Rect? Function()? embedRectProvider;

  /// True while an embedded mpv occupies the X11 child area.
  bool get embedded => _session != null && _embedXid != null;

  Future<bool> openEpisode({
    required String resource,
    required Future<Map<String, String>?> Function() headers,
    required Duration start,
    required void Function(Duration position) onPosition,
    required void Function(Duration position) onExit,
    double? targetFps,
  }) async {
    if (!ExternalPlayerSettingsGlitch.mako.value) return false;
    await close();
    ExternalMpvSessionGlitch? session;
    int? embedXid;
    Rect? embedArea;
    try {
      final headersMap = await headers();
      final rect = embedRectProvider?.call();
      if (rect != null && rect.width >= 1 && rect.height >= 1) {
        embedXid = await X11EmbedGlitch.show(
          x: rect.left,
          y: rect.top,
          width: rect.width,
          height: rect.height,
        );
        if (embedXid != null) embedArea = rect;
      }
      session = await ExternalMpvGlitch.launch(
        url: resource,
        headers: headersMap,
        start: start,
        title: 'Mangayomi Glitch',
        targetFps: targetFps ?? displayRefreshRateGlitch(),
        onPosition: onPosition,
        wid: embedXid,
      );
      if (session == null && embedXid != null) {
        await X11EmbedGlitch.hide();
        embedXid = null;
        embedArea = null;
      }
    } catch (error) {
      if (embedXid != null) {
        await X11EmbedGlitch.hide();
        embedXid = null;
        embedArea = null;
      }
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
    _session = session;
    _embedXid = embedXid;
    _embedRect = embedArea;
    final areaEmbedded = embedXid != null;
    botToast(
      appKoGlitch
          ? (areaEmbedded
                ? '앱 창 안 mpv(MAKO 적응형)에서 재생합니다.'
                : '외부 mpv(MAKO 적응형)에서 재생합니다.')
          : (areaEmbedded
                ? 'Playing in embedded mpv (adaptive MAKO).'
                : 'Playing in external mpv (adaptive MAKO).'),
      second: 3,
    );
    unawaited(_watch(session, onExit));
    return true;
  }

  /// Moves/resizes the X11 embed area after a layout change (no-op when the
  /// current playback is not embedded).
  Future<void> updateEmbedRect(Rect? rect) async {
    if (_embedXid == null || rect == null) return;
    if (rect.width < 1 || rect.height < 1) return;
    final rounded = Rect.fromLTRB(
      rect.left.roundToDouble(),
      rect.top.roundToDouble(),
      rect.right.roundToDouble(),
      rect.bottom.roundToDouble(),
    );
    if (_embedRect == rounded) return;
    _embedRect = rounded;
    await X11EmbedGlitch.updateRect(
      x: rounded.left,
      y: rounded.top,
      width: rounded.width,
      height: rounded.height,
    );
  }

  Future<void> _watch(
    ExternalMpvSessionGlitch session,
    void Function(Duration position) onExit,
  ) async {
    final code = await session.process.exitCode;
    if (!identical(_session, session)) return;
    _session = null;
    final wasEmbedded = _embedXid != null;
    _embedXid = null;
    _embedRect = null;
    if (wasEmbedded) await X11EmbedGlitch.hide();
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
    final wasEmbedded = _embedXid != null;
    _session = null;
    _embedXid = null;
    _embedRect = null;
    await session?.close();
    if (wasEmbedded) await X11EmbedGlitch.hide();
  }
}
