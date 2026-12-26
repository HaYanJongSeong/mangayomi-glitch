import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/anime/utils/playback_recovery_glitch.dart';

PlaybackRecoveryCandidateGlitch _candidate(String url, String quality) =>
    PlaybackRecoveryCandidateGlitch(url: url, quality: quality);

void main() {
  test('orders fallback by same quality family, then closest resolution', () {
    final recovery = PlaybackRecoveryGlitch(maxAttempts: 4)
      ..configure(
        [
          _candidate('https://a/1080', '1080p'),
          _candidate('https://b/1080', '1080p (2)'),
          _candidate('https://c/720', '720p'),
          _candidate('https://d/480', '480p'),
        ],
        currentUrl: 'https://a/1080',
      );
    final start = DateTime(2026, 1, 1, 12);

    final first = recovery.nextCandidate(
      failedUrl: 'https://a/1080',
      now: start,
    );
    expect(first?.url, 'https://b/1080');
    expect(recovery.preferredQuality, '1080p');

    final second = recovery.nextCandidate(
      failedUrl: 'https://b/1080',
      now: start.add(const Duration(seconds: 3)),
    );
    expect(second?.url, 'https://c/720');

    final third = recovery.nextCandidate(
      failedUrl: 'https://c/720',
      now: start.add(const Duration(seconds: 6)),
    );
    expect(third?.url, 'https://d/480');
    expect(recovery.attempts, 3);

    // All candidate sources have been tried.
    expect(
      recovery.nextCandidate(
        failedUrl: 'https://d/480',
        now: start.add(const Duration(seconds: 9)),
      ),
      isNull,
    );
  });

  test('stops after maxAttempts instead of looping forever', () {
    final recovery = PlaybackRecoveryGlitch(maxAttempts: 2)
      ..configure(
        [
          _candidate('https://a', '1080p'),
          _candidate('https://b', '1080p (2)'),
          _candidate('https://c', '720p'),
        ],
        currentUrl: 'https://a',
      );
    final start = DateTime(2026, 1, 1);
    expect(
      recovery.nextCandidate(
        failedUrl: 'https://a',
        now: start,
      )?.url,
      'https://b',
    );
    expect(
      recovery.nextCandidate(
        failedUrl: 'https://b',
        now: start.add(const Duration(seconds: 2)),
      )?.url,
      'https://c',
    );
    expect(recovery.remainingAttempts, 0);
    expect(
      recovery.nextCandidate(
        failedUrl: 'https://c',
        now: start.add(const Duration(seconds: 4)),
      ),
      isNull,
    );
    expect(recovery.attempts, 2);
  });

  test('cooldown and duplicate failure events cannot burn candidates', () {
    final recovery = PlaybackRecoveryGlitch(cooldown: const Duration(seconds: 2))
      ..configure(
        [
          _candidate('https://a', '1080p'),
          _candidate('https://b', '1080p'),
          _candidate('https://c', '720p'),
        ],
        currentUrl: 'https://a',
      );
    final start = DateTime(2026, 1, 1);

    // Burst of errors for the same failed open is ignored during cooldown.
    expect(recovery.nextCandidate(failedUrl: 'https://a', now: start), isNotNull);
    expect(
      recovery.nextCandidate(
        failedUrl: 'https://a',
        now: start.add(const Duration(milliseconds: 500)),
      ),
      isNull,
    );
    // Same failed URL is never retried again once it made progress.
    expect(
      recovery.nextCandidate(
        failedUrl: 'https://a',
        now: start.add(const Duration(seconds: 5)),
      ),
      isNull,
    );
    expect(recovery.attempts, 1);
    expect(recovery.failedUrls, contains('https://a'));
  });

  test('manual selection is preserved as the recovery preference', () {
    final recovery = PlaybackRecoveryGlitch()
      ..configure(
        [
          _candidate('https://a', '1080p'),
          _candidate('https://b', '1080p (2)'),
          _candidate('https://c', '720p'),
          _candidate('https://d', '480p'),
        ],
        currentUrl: 'https://a',
      );
    final start = DateTime(2026, 1, 1);
    recovery.nextCandidate(failedUrl: 'https://a', now: start);

    recovery.noteUserSelection('https://c', quality: '720p');
    expect(recovery.preferredQuality, '720p');
    expect(recovery.attempts, 0);
    expect(recovery.failedUrls, isEmpty);

    // Prefers a source of the user's chosen quality; otherwise the closest
    // resolution to 720p (480p here), never silently reverting to 1080p.
    final fallback = recovery.nextCandidate(
      failedUrl: 'https://c',
      now: start.add(const Duration(seconds: 5)),
    );
    expect(fallback?.url, 'https://d');
    expect(recovery.preferredQuality, '720p');
    expect(recovery.preferredUrl, 'https://c');
  });

  test('quality family and rank parsing', () {
    expect(playbackQualityFamilyGlitch('1080p (2)'), '1080p');
    expect(playbackQualityFamilyGlitch('720p'), '720p');
    expect(playbackQualityRankGlitch('1080p'), 1080);
    expect(playbackQualityRankGlitch('4K'), 2160);
    expect(playbackQualityRankGlitch('720p (3)'), 720);
    expect(playbackQualityRankGlitch('Default'), isNull);
  });

  test('empty URLs are not configured as candidates', () {
    final recovery = PlaybackRecoveryGlitch()
      ..configure(
        [
          _candidate('', '1080p'),
          _candidate('https://a', '720p'),
        ],
        currentUrl: 'https://a',
      );
    expect(recovery.candidateCount, 1);
    expect(recovery.nextCandidate(failedUrl: 'https://a'), isNull);
  });
}
