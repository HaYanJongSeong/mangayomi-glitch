import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/anime/utils/playback_recovery_controller_glitch.dart';
import 'package:mangayomi/models/video.dart';
import 'package:mangayomi/modules/anime/utils/video_prefs.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  test('switches through alternatives on network failures and records calls', () async {
    var now = DateTime(2026, 1, 1, 12);
    final opened = <String>[];
    final switched = <String>[];
    final controller = PlaybackRecoveryControllerGlitch(
      currentPosition: () => const Duration(seconds: 42),
      hardwareDecodingEnabled: () => true,
      applyCompat: (action, position) async {},
      openSource: (prefs, position) async {
        opened.add('${prefs.videoTrack!.id}@${position.inSeconds}');
      },
      onSwitched: (candidate, viaCompat) {
        if (!viaCompat) switched.add(candidate.url);
      },
      clock: () => now,
    )..configureVideos([
        Video('https://a', '1080p', 'https://a'),
        Video('https://b', '1080p (2)', 'https://b'),
        Video('https://c', '720p', 'https://c'),
      ]);

    await controller.handleError('Failed to open https://a');
    expect(opened, ['https://b@42']);
    expect(switched, ['https://b']);

    now = now.add(const Duration(seconds: 3));
    await controller.handleError('Failed to open https://b');
    expect(opened, ['https://b@42', 'https://c@42']);
    expect(switched, ['https://b', 'https://c']);

    // Max attempts reached (default 3 includes initial? policy counts switches).
    now = now.add(const Duration(seconds: 3));
    await controller.handleError('Failed to open https://c');
    expect(opened.length, 2);
  });

  test('compat fallback runs before source switching and only once per source', () async {
    var now = DateTime(2026, 1, 1);
    final compatCalls = <String>[];
    final openings = <String>[];
    var hardware = true;
    final controller = PlaybackRecoveryControllerGlitch(
      currentPosition: () => Duration.zero,
      hardwareDecodingEnabled: () => hardware,
      applyCompat: (action, position) async {
        compatCalls.add(action.reason);
        expect(action.properties['hwdec'], 'no');
        hardware = false;
      },
      openSource: (prefs, position) async {
        openings.add(prefs.videoTrack!.id);
      },
      clock: () => now,
    )..configureVideos([
        Video('https://a', '1080p', 'https://a'),
        Video('https://b', '1080p (2)', 'https://b'),
      ]);

    const error = "Failed to initialize a decoder for codec 'hevc'";
    await controller.handleError(error);
    expect(compatCalls, ['software-decoding']);
    expect(openings, isEmpty);

    now = now.add(const Duration(seconds: 1));
    await controller.handleError(error);
    expect(compatCalls.length, 1);
    expect(openings, ['https://b']);
  });

  test('audio decoder and subtitle errors are left to their own recovery', () async {
    final openings = <String>[];
    final controller = PlaybackRecoveryControllerGlitch(
      currentPosition: () => Duration.zero,
      hardwareDecodingEnabled: () => true,
      applyCompat: (action, position) async {},
      openSource: (prefs, position) async {
        openings.add(prefs.videoTrack!.id);
      },
      clock: () => DateTime(2026, 1, 1),
    )..configureVideos([
        Video('https://a', '1080p', 'https://a'),
        Video('https://b', '1080p (2)', 'https://b'),
      ]);

    await controller.handleError(
      "Failed to initialize a decoder for codec 'truehd'",
    );
    await controller.handleError('Failed to load subtitle file');
    expect(openings, isEmpty);
  });

  test('manual user selection resets attempts and preserves preferred quality', () async {
    var now = DateTime(2026, 1, 1);
    final opened = <String>[];
    final controller = PlaybackRecoveryControllerGlitch(
      currentPosition: () => Duration.zero,
      hardwareDecodingEnabled: () => true,
      applyCompat: (action, position) async {},
      openSource: (prefs, position) async {
        opened.add(prefs.videoTrack!.title!);
      },
      clock: () => now,
    )..configureVideos([
        Video('https://a', '1080p', 'https://a'),
        Video('https://b', '1080p (2)', 'https://b'),
        Video('https://c', '720p', 'https://c'),
        Video('https://d', '480p', 'https://d'),
      ]);

    await controller.handleError('Failed to open https://a');
    expect(opened, ['1080p (2)']);

    // User explicitly picks 720p: recovery state resets and preference follows.
    controller.noteUserSelection(
      VideoPrefs(
        videoTrack: VideoTrack('https://c', '720p', '720p'),
        isLocal: false,
      ),
    );
    expect(controller.policy.preferredQuality, '720p');
    expect(controller.policy.attempts, 0);

    // The grace window ignores stale errors from the old source.
    now = now.add(const Duration(milliseconds: 100));
    await controller.handleError('Failed to open https://b');
    expect(opened, ['1080p (2)']);

    now = now.add(const Duration(seconds: 1));
    await controller.handleError('Failed to open https://c');
    // Closest remainder to 720p is 480p, not the old 1080p preference.
    expect(opened, ['1080p (2)', '480p']);
    expect(controller.policy.preferredQuality, '720p');
  });
}
