import 'package:mangayomi/glitch/modules/anime/utils/playback_compat_glitch.dart';
import 'package:mangayomi/glitch/modules/anime/utils/playback_recovery_glitch.dart';
import 'package:mangayomi/models/video.dart' as vid;
import 'package:mangayomi/modules/anime/utils/video_prefs.dart';
import 'package:media_kit/media_kit.dart';

typedef PlaybackCompatApplyGlitch =
    Future<void> Function(
      PlaybackCompatActionGlitch action,
      Duration position,
    );

/// Orchestrates the pure recovery/compatibility policy against player
/// callbacks. Kept outside the view so the view only wires a few hooks.
class PlaybackRecoveryControllerGlitch {
  PlaybackRecoveryControllerGlitch({
    PlaybackRecoveryGlitch? policy,
    required this.currentPosition,
    required this.hardwareDecodingEnabled,
    required this.applyCompat,
    required this.openSource,
    this.onSwitched,
    DateTime Function()? clock,
    this.errorGrace = const Duration(milliseconds: 500),
    this.userSelectionGrace = const Duration(milliseconds: 400),
  }) : policy = policy ?? PlaybackRecoveryGlitch(),
       _clock = clock ?? DateTime.now;

  final PlaybackRecoveryGlitch policy;
  final Duration Function() currentPosition;
  final bool Function() hardwareDecodingEnabled;
  final PlaybackCompatApplyGlitch applyCompat;
  final Future<void> Function(VideoPrefs prefs, Duration position) openSource;
  final void Function(
    PlaybackRecoveryCandidateGlitch candidate,
    bool viaCompat,
  )?
  onSwitched;
  final DateTime Function() _clock;
  final Duration errorGrace;
  final Duration userSelectionGrace;

  final Set<String> _compatApplied = {};
  bool _busy = false;
  DateTime? _ignoreErrorsUntil;
  String? _activeUrl;

  bool get enabled => policy.hasCandidates;

  void configureVideos(List<vid.Video> videos, {String? currentUrl}) {
    if (videos.isEmpty) {
      policy.configure(const []);
      _activeUrl = null;
      return;
    }
    policy.configure(
      [
        for (final video in videos)
          PlaybackRecoveryCandidateGlitch(
            url: video.url,
            quality: video.quality,
            headers: video.headers,
          ),
      ],
      currentUrl: currentUrl ?? videos.first.url,
    );
    _activeUrl = policy.currentUrl;
    _compatApplied.clear();
    _busy = false;
    _ignoreErrorsUntil = null;
  }

  void sourceOpened(String? url) {
    if (url != null) _activeUrl = url;
  }

  void noteUserSelection(VideoPrefs prefs) {
    final url = prefs.videoTrack?.id;
    if (url == null || !policy.isCandidate(url)) return;
    policy.noteUserSelection(url, quality: prefs.videoTrack?.title);
    _activeUrl = url;
    _compatApplied.clear();
    _ignoreErrorsUntil = _clock().add(userSelectionGrace);
  }

  VideoPrefs prefsForCandidate(PlaybackRecoveryCandidateGlitch candidate) =>
      VideoPrefs(
        videoTrack: VideoTrack(
          candidate.url,
          candidate.quality,
          candidate.quality,
        ),
        headers: candidate.headers,
        isLocal: false,
      );

  Future<void> handleError(String error) async {
    if (!policy.hasCandidates || _busy) return;
    final now = _clock();
    final ignoreUntil = _ignoreErrorsUntil;
    if (ignoreUntil != null && now.isBefore(ignoreUntil)) return;
    final currentUrl = _activeUrl;
    if (currentUrl == null || !policy.isCandidate(currentUrl)) return;
    final kind = classifyPlaybackFailureGlitch(error);
    if (!isPlaybackRecoveryEligibleGlitch(kind)) return;

    final compat = playbackCompatActionGlitch(
      kind: kind,
      hardwareDecodingEnabled:
          hardwareDecodingEnabled() && !_compatApplied.contains('hwdec'),
    );
    if (compat != null) {
      final key = '$currentUrl|${compat.reason}';
      if (_compatApplied.add(key)) {
        _busy = true;
        _ignoreErrorsUntil = now.add(errorGrace);
        try {
          await applyCompat(compat, currentPosition());
          if (compat.properties.containsKey('hwdec')) {
            _compatApplied.add('hwdec');
          }
          onSwitched?.call(
            PlaybackRecoveryCandidateGlitch(
              url: currentUrl,
              quality: policy.preferredQuality ?? '',
            ),
            true,
          );
        } catch (_) {
        } finally {
          _busy = false;
        }
        return;
      }
    }

    final next = policy.nextCandidate(failedUrl: currentUrl, now: now);
    if (next == null) return;
    _busy = true;
    _ignoreErrorsUntil = now.add(errorGrace);
    try {
      _compatApplied.removeWhere((key) => key.startsWith('${next.url}|'));
      _activeUrl = next.url;
      await openSource(prefsForCandidate(next), currentPosition());
      onSwitched?.call(next, false);
    } catch (_) {
    } finally {
      _busy = false;
    }
  }
}
