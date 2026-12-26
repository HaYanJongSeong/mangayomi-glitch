import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/anime/utils/playback_compat_glitch.dart';

void main() {
  test('classifies player errors by recovery ownership', () {
    expect(
      classifyPlaybackFailureGlitch(
        "Failed to initialize a decoder for codec 'hevc'",
      ),
      PlaybackFailureKindGlitch.videoDecoder,
    );
    expect(
      classifyPlaybackFailureGlitch(
        "Failed to initialize a decoder for codec 'truehd'",
      ),
      PlaybackFailureKindGlitch.audioDecoder,
    );
    expect(
      classifyPlaybackFailureGlitch('Error decoding audio.'),
      PlaybackFailureKindGlitch.audioDecoder,
    );
    expect(
      classifyPlaybackFailureGlitch('Failed to load subtitle file'),
      PlaybackFailureKindGlitch.subtitle,
    );
    expect(
      classifyPlaybackFailureGlitch('Failed to open https://cdn.example/a.m3u8'),
      PlaybackFailureKindGlitch.network,
    );
    expect(
      classifyPlaybackFailureGlitch('Server returned 403 Forbidden'),
      PlaybackFailureKindGlitch.access,
    );
    expect(
      classifyPlaybackFailureGlitch(
        'Failed to recognize file format of https://cdn/a',
      ),
      PlaybackFailureKindGlitch.format,
    );
    expect(
      classifyPlaybackFailureGlitch('Failed to create video output'),
      PlaybackFailureKindGlitch.videoOutput,
    );
    expect(
      classifyPlaybackFailureGlitch('some unrelated mpv message'),
      PlaybackFailureKindGlitch.other,
    );
  });

  test('video decoder failure falls back to software decoding once', () {
    final action = playbackCompatActionGlitch(
      kind: PlaybackFailureKindGlitch.videoDecoder,
      hardwareDecodingEnabled: true,
    );
    expect(action, isNotNull);
    expect(action!.reason, 'software-decoding');
    expect(action.properties['hwdec'], 'no');
    expect(action.properties['vd-lavc-hwdec'], 'no');

    expect(
      playbackCompatActionGlitch(
        kind: PlaybackFailureKindGlitch.videoDecoder,
        hardwareDecodingEnabled: false,
      ),
      isNull,
    );
  });

  test('format failure retries with a deeper demuxer probe', () {
    final action = playbackCompatActionGlitch(
      kind: PlaybackFailureKindGlitch.format,
      hardwareDecodingEnabled: false,
    );
    expect(action?.reason, 'deep-probe');
    expect(action?.properties['demuxer-lavf-probesize'], isNotEmpty);
  });

  test('audio, subtitle and network failures get no compat action', () {
    for (final kind in [
      PlaybackFailureKindGlitch.audioDecoder,
      PlaybackFailureKindGlitch.subtitle,
      PlaybackFailureKindGlitch.network,
      PlaybackFailureKindGlitch.access,
      PlaybackFailureKindGlitch.other,
    ]) {
      expect(
        playbackCompatActionGlitch(
          kind: kind,
          hardwareDecodingEnabled: true,
        ),
        isNull,
        reason: '$kind',
      );
    }
  });

  test('only real playback failures are eligible for source recovery', () {
    expect(
      isPlaybackRecoveryEligibleGlitch(PlaybackFailureKindGlitch.network),
      isTrue,
    );
    expect(
      isPlaybackRecoveryEligibleGlitch(PlaybackFailureKindGlitch.access),
      isTrue,
    );
    expect(
      isPlaybackRecoveryEligibleGlitch(PlaybackFailureKindGlitch.format),
      isTrue,
    );
    expect(
      isPlaybackRecoveryEligibleGlitch(PlaybackFailureKindGlitch.videoDecoder),
      isTrue,
    );
    expect(
      isPlaybackRecoveryEligibleGlitch(PlaybackFailureKindGlitch.audioDecoder),
      isFalse,
    );
    expect(
      isPlaybackRecoveryEligibleGlitch(PlaybackFailureKindGlitch.subtitle),
      isFalse,
    );
    expect(
      isPlaybackRecoveryEligibleGlitch(PlaybackFailureKindGlitch.other),
      isFalse,
    );
  });
}
