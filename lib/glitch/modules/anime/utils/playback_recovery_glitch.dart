// GLITCH: automatic playback failure recovery across the alternative
// servers/qualities already listed for the same episode.
//
// Pure policy: no player or UI dependency, so the ordering and limits can be
// exercised directly in tests.

class PlaybackRecoveryCandidateGlitch {
  const PlaybackRecoveryCandidateGlitch({
    required this.url,
    required this.quality,
    this.headers,
  });

  final String url;
  final String quality;
  final Map<String, String>? headers;
}

/// Groups duplicate-quality labels (`1080p`, `1080p (2)`) that the video list
/// builder gives to alternative servers of the same rendition.
String playbackQualityFamilyGlitch(String quality) =>
    quality.trim().replaceFirst(RegExp(r'\s*\(\d+\)\s*$'), '');

/// Rough vertical resolution for ordering fallbacks when the preferred
/// quality is unavailable. Unknown labels return null and keep list order.
int? playbackQualityRankGlitch(String quality) {
  final normalized = quality.trim().toLowerCase();
  if (normalized.isEmpty) return null;
  if (normalized.contains('8k')) return 4320;
  if (normalized.contains('4k')) return 2160;
  if (normalized.contains('2k')) return 1440;
  if (normalized.contains('fhd')) return 1080;
  if (normalized.contains('hd') && !normalized.contains('uhd')) return 720;
  if (normalized.contains('sd')) return 480;
  final match = RegExp(r'(\d{3,4})\s*[pk]').firstMatch(normalized);
  if (match != null) return int.tryParse(match.group(1)!);
  final bare = int.tryParse(normalized);
  if (bare != null && bare >= 144 && bare <= 4320) return bare;
  return null;
}

class PlaybackRecoveryGlitch {
  PlaybackRecoveryGlitch({
    this.maxAttempts = 3,
    this.cooldown = const Duration(seconds: 2),
  }) : assert(maxAttempts >= 0);

  /// Maximum automatic source switches before giving up on the episode.
  final int maxAttempts;

  /// Minimum spacing between automatic switches so a burst of errors from one
  /// failed open cannot consume every candidate.
  final Duration cooldown;

  List<PlaybackRecoveryCandidateGlitch> _candidates = const [];
  final Set<String> _failedUrls = <String>{};
  String? _preferredUrl;
  String? _preferredQuality;
  String? _currentUrl;
  int _attempts = 0;
  DateTime? _lastAttemptAt;

  int get attempts => _attempts;
  int get remainingAttempts =>
      (maxAttempts - _attempts) < 0 ? 0 : maxAttempts - _attempts;
  int get candidateCount => _candidates.length;
  String? get preferredUrl => _preferredUrl;
  String? get preferredQuality => _preferredQuality;
  String? get currentUrl => _currentUrl;
  bool get hasCandidates => _candidates.isNotEmpty;
  Set<String> get failedUrls => Set.unmodifiable(_failedUrls);

  bool isCandidate(String url) =>
      _candidates.any((candidate) => candidate.url == url);

  /// Loads the episode's existing source list. The first/current source sets
  /// the preference until the user explicitly picks another one.
  void configure(
    List<PlaybackRecoveryCandidateGlitch> candidates, {
    String? currentUrl,
  }) {
    _candidates = [
      for (final candidate in candidates)
        if (candidate.url.trim().isNotEmpty) candidate,
    ];
    _failedUrls.clear();
    _attempts = 0;
    _lastAttemptAt = null;
    final initial =
        _find(currentUrl) ?? (_candidates.isEmpty ? null : _candidates.first);
    _currentUrl = initial?.url;
    _preferredUrl = initial?.url;
    _preferredQuality = initial?.quality;
  }

  /// Remembers a manual quality/server pick, resets the recovery budget and
  /// makes that quality the ordering preference for any later automatic
  /// fallback. The preference itself is never rewritten by automatic recovery.
  void noteUserSelection(String url, {String? quality}) {
    final candidate = _find(url);
    _preferredUrl = url;
    _preferredQuality = quality ?? candidate?.quality ?? _preferredQuality;
    _currentUrl = url;
    _failedUrls.clear();
    _attempts = 0;
    _lastAttemptAt = null;
  }

  PlaybackRecoveryCandidateGlitch? nextCandidate({
    String? failedUrl,
    DateTime? now,
  }) {
    if (_candidates.isEmpty || _attempts >= maxAttempts) return null;
    final failed = failedUrl ?? _currentUrl;
    if (failed == null || failed.trim().isEmpty) return null;
    if (_failedUrls.contains(failed)) return null;

    final at = now ?? DateTime.now();
    final last = _lastAttemptAt;
    if (last != null && at.difference(last) < cooldown) return null;

    _failedUrls.add(failed);
    final preferredQuality =
        _preferredQuality ?? _find(failed)?.quality ?? '';
    final options = [
      for (final (index, candidate) in _candidates.indexed)
        if (candidate.url != failed && !_failedUrls.contains(candidate.url))
          (index, candidate),
    ];
    if (options.isEmpty) return null;

    final preferredFamily = playbackQualityFamilyGlitch(preferredQuality)
        .toLowerCase();
    final preferredRank = playbackQualityRankGlitch(preferredQuality);

    (int, PlaybackRecoveryCandidateGlitch)? best;
    var bestScore = 1 << 60;

    for (final option in options) {
      final candidate = option.$2;
      final familyMatch =
          preferredFamily.isNotEmpty &&
              playbackQualityFamilyGlitch(candidate.quality).toLowerCase() ==
                  preferredFamily
          ? 0
          : 1;
      final rank = playbackQualityRankGlitch(candidate.quality);
      final distance = preferredRank != null && rank != null
          ? (rank - preferredRank).abs()
          : 1000;
      final score = familyMatch * 1000000 + distance * 1000 + option.$1;
      if (score < bestScore) {
        bestScore = score;
        best = option;
      }
    }
    if (best == null) return null;

    _attempts++;
    _lastAttemptAt = at;
    _currentUrl = best.$2.url;
    return best.$2;
  }

  PlaybackRecoveryCandidateGlitch? _find(String? url) {
    if (url == null) return null;
    for (final candidate in _candidates) {
      if (candidate.url == url) return candidate;
    }
    return null;
  }
}
