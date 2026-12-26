part of '../../../../modules/anime/anime_player_view.dart';

// GLITCH: wiring for automatic playback recovery and decoder compatibility
// fallback. All policy lives in playback_recovery_glitch.dart /
// playback_compat_glitch.dart / playback_recovery_controller_glitch.dart.

extension _AnimePlayerRecoveryWiringGlitch on _AnimeStreamPageState {
  void _initPlaybackRecoveryGlitch() {
    _recoveryGlitch = PlaybackRecoveryControllerGlitch(
      currentPosition: () => _currentPosition.value,
      hardwareDecodingEnabled: () => enableHardwareAccel && hwdecMode != 'no',
      applyCompat: (action, position) async {
        final platform = _player.platform;
        if (platform is NativePlayer) {
          for (final entry in action.properties.entries) {
            try {
              await platform.setProperty(entry.key, entry.value);
            } catch (_) {}
          }
        }
        final prefs = _video.value;
        if (mounted && prefs != null) await _openMedia(prefs, position);
      },
      openSource: (prefs, position) async {
        _video.value = prefs;
        await _openMedia(prefs, position);
      },
      onSwitched: (candidate, viaCompat) {
        if (viaCompat || !mounted) return;
        BotToast.showText(
          text: appKoGlitch
              ? '재생 실패 — 대체 화질(${candidate.quality})로 이어갑니다.'
              : 'Playback failed — trying ${candidate.quality}.',
          duration: const Duration(seconds: 3),
        );
      },
    );
    if (!widget.isLocal && !widget.isTorrent && widget.videos.isNotEmpty) {
      _recoveryGlitch.configureVideos(widget.videos);
    }
  }

  void _recoveryUserSelectionGlitch(VideoPrefs prefs) {
    if (!_recoveryGlitch.enabled) return;
    _recoveryGlitch.noteUserSelection(prefs);
  }

  void _recoverySourceOpenedGlitch(VideoPrefs prefs) {
    _recoveryGlitch.sourceOpened(prefs.videoTrack?.id);
  }

  Future<void> _handlePlaybackFailureGlitch(String error) async {
    if (widget.isLocal || widget.isTorrent || _routeExitInProgress) return;
    await _recoveryGlitch.handleError(error);
  }
}
