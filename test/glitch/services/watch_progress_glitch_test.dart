import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/watch_progress_glitch.dart';

void main() {
  test('rejects damaged persisted playback values', () {
    expect(parsePlaybackMsGlitch(null), isNull);
    expect(parsePlaybackMsGlitch(''), isNull);
    expect(parsePlaybackMsGlitch('abc'), isNull);
    expect(parsePlaybackMsGlitch('-5'), isNull);
    expect(parsePlaybackMsGlitch('NaN'), isNull);
    expect(parsePlaybackMsGlitch('99999999999999'), isNull);
    expect(parsePlaybackMsGlitch('49000'), 49000);

    expect(sanitizePlaybackPositionGlitch(null), isNull);
    expect(sanitizePlaybackPositionGlitch(''), '');
    expect(sanitizePlaybackPositionGlitch('abc'), '0');
    expect(sanitizePlaybackPositionGlitch('49000'), '49000');
    expect(sanitizePlaybackDurationGlitch('abc'), isNull);
    expect(sanitizePlaybackDurationGlitch('0'), isNull);
    expect(sanitizePlaybackDurationGlitch('1440000'), '1440000');
  });

  test('clamps positions past the end back inside the video', () {
    expect(
      sanitizePlaybackPositionGlitch(
        '5000000',
        durationMs: '1440000',
      ),
      '0',
    );
    // A crash just before the end leaves a position that would jump to the
    // credits; back it up so completion still runs naturally.
    expect(
      sanitizePlaybackPositionGlitch(
        '1439000',
        durationMs: '1440000',
      ),
      '1435000',
    );
    expect(
      sanitizePlaybackPositionGlitch(
        '60000',
        durationMs: '1440000',
      ),
      '60000',
    );
    // Completed episodes keep their recorded value; the controller opens them
    // at zero anyway.
    expect(
      sanitizePlaybackPositionGlitch(
        '1439000',
        durationMs: '1440000',
        isRead: true,
      ),
      '1439000',
    );
  });

  test('resume position is zero for completed or damaged episodes', () {
    expect(
      playbackResumePositionGlitch(
        savedMs: '60000',
        isRead: true,
      ),
      Duration.zero,
    );
    expect(
      playbackResumePositionGlitch(savedMs: 'nope'),
      Duration.zero,
    );
    expect(
      playbackResumePositionGlitch(
        savedMs: '60000',
        durationMs: '1440000',
      ),
      const Duration(seconds: 60),
    );
    expect(
      playbackResumePositionGlitch(savedMs: '60000'),
      const Duration(seconds: 60),
    );
  });

  test('checkpoint policy skips idle and end-of-video frames', () {
    const duration = Duration(minutes: 24);
    expect(
      shouldCheckpointPlaybackGlitch(
        position: Duration.zero,
        duration: duration,
      ),
      isFalse,
    );
    expect(
      shouldCheckpointPlaybackGlitch(
        position: const Duration(seconds: 10),
        duration: Duration.zero,
      ),
      isFalse,
    );
    expect(
      shouldCheckpointPlaybackGlitch(
        position: const Duration(seconds: 10),
        duration: duration,
        lastSaved: const Duration(seconds: 8),
      ),
      isFalse,
    );
    expect(
      shouldCheckpointPlaybackGlitch(
        position: const Duration(seconds: 10),
        duration: duration,
        lastSaved: const Duration(seconds: 5),
      ),
      isTrue,
    );
    expect(
      shouldCheckpointPlaybackGlitch(
        position: duration - const Duration(milliseconds: 100),
        duration: duration,
      ),
      isFalse,
    );
    expect(
      playbackProgressMsGlitch(
        const Duration(seconds: 30),
        const Duration(seconds: 20),
      ),
      '20000',
    );
  });

  test('checkpoint scheduler writes progress and periodically history', () {
    var playing = true;
    var position = Duration.zero;
    const duration = Duration(minutes: 24);
    final saved = <Duration>[];
    var historySaves = 0;
    final tracker = WatchProgressCheckpointGlitch(
      read: () => (position: position, duration: duration, playing: playing),
      savePosition: (pos, _) => saved.add(pos),
      saveHistory: () => historySaves++,
      historyEvery: 2,
      minDelta: const Duration(seconds: 3),
    );

    position = const Duration(seconds: 5);
    tracker.tick();
    expect(saved, [const Duration(seconds: 5)]);
    expect(historySaves, 0);

    // Small movement is not written again.
    position = const Duration(seconds: 6);
    tracker.tick();
    expect(saved.length, 1);

    // Paused playback writes nothing.
    playing = false;
    position = const Duration(seconds: 20);
    tracker.tick();
    expect(saved.length, 1);

    playing = true;
    tracker.tick();
    expect(saved.length, 2);
    expect(historySaves, 1);

    // Seeking backwards is also checkpointed.
    position = const Duration(seconds: 5);
    tracker.tick();
    expect(saved.last, const Duration(seconds: 5));
    tracker.stop();
  });

  test('backward seek after a long pause still saves', () {
    var position = const Duration(seconds: 100);
    final saves = <Duration>[];
    final tracker = WatchProgressCheckpointGlitch(
      read: () => (
        position: position,
        duration: const Duration(minutes: 24),
        playing: true,
      ),
      savePosition: (pos, _) => saves.add(pos),
      saveHistory: () {},
    );
    tracker.tick();
    position = const Duration(seconds: 20);
    tracker.tick();
    expect(saves.length, 2);
    expect(saves.last, const Duration(seconds: 20));
    tracker.stop();
  });
}
