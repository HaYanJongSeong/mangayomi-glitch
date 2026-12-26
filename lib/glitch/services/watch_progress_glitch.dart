import 'dart:async';

/// Playback progress recovery helpers for continue-watching after an
/// abnormal termination (process kill, power loss, OOM) where `dispose()`
/// never ran.
///
/// Anime stores the playback position in milliseconds in
/// `chapter.lastPageRead` and the total length in `chapter.duration`. A
/// damaged record used to make `int.parse()` throw when the player opened,
/// or resume to a point past the end. These helpers keep the persisted
/// values clean and decide when a periodic checkpoint is worth writing.

const maxPlaybackProgressMsGlitch = 24 * 60 * 60 * 1000;

/// Parses a millisecond timestamp; returns null for empty, negative,
/// non-numeric, NaN or absurdly large values.
int? parsePlaybackMsGlitch(String? raw) {
  final text = (raw ?? '').trim();
  if (text.isEmpty) return null;
  final value = double.tryParse(text);
  if (value == null || !value.isFinite || value < 0) return null;
  final ms = value.round();
  if (ms > maxPlaybackProgressMsGlitch) return null;
  return ms;
}

/// Cleans a persisted playback position before the player seeks to it.
/// Returns [savedMs] unchanged when it is already sane, `'0'` when it is
/// missing/damaged, and clamps a position that sits at or past the known
/// duration back a few seconds so playback can still complete normally.
String? sanitizePlaybackPositionGlitch(
  String? savedMs, {
  String? durationMs,
  bool isRead = false,
}) {
  if (savedMs == null) return null;
  if (savedMs.trim().isEmpty) return '';
  final saved = parsePlaybackMsGlitch(savedMs);
  if (saved == null) return '0';
  if (isRead || saved == 0) return saved.toString();

  final duration = parsePlaybackMsGlitch(durationMs);
  if (duration == null || duration <= 0) return saved.toString();

  if (saved > duration) return '0';
  const nearEndGuard = 5000;
  if (duration > nearEndGuard && saved > duration - nearEndGuard) {
    return (duration - nearEndGuard).toString();
  }
  return saved.toString();
}

/// Drops a damaged stored duration so it does not poison later clamping or
/// the episode list's duration label.
String? sanitizePlaybackDurationGlitch(String? durationMs) {
  if (durationMs == null) return null;
  if (durationMs.trim().isEmpty) return '';
  final parsed = parsePlaybackMsGlitch(durationMs);
  if (parsed == null || parsed <= 0) return null;
  return parsed.toString();
}

/// The position the player should start from for an episode. A completed
/// episode always opens at the beginning, regardless of its saved position.
Duration playbackResumePositionGlitch({
  required String? savedMs,
  String? durationMs,
  bool isRead = false,
}) {
  if (isRead) return Duration.zero;
  final sanitized = sanitizePlaybackPositionGlitch(
    savedMs,
    durationMs: durationMs,
    isRead: isRead,
  );
  return Duration(milliseconds: parsePlaybackMsGlitch(sanitized) ?? 0);
}

/// Whether a periodic checkpoint should write the current position. Saves
/// at most every [minDelta] of movement, skips the idle/unloaded player and
/// leaves the completion path alone once the video is at its end.
bool shouldCheckpointPlaybackGlitch({
  required Duration position,
  required Duration duration,
  Duration? lastSaved,
  Duration minDelta = const Duration(seconds: 3),
}) {
  if (position <= Duration.zero || duration <= Duration.zero) return false;
  if (position >= duration - const Duration(milliseconds: 500)) return false;
  if (lastSaved == null) return true;
  return (position - lastSaved).abs() >= minDelta;
}

/// Formats a duration as the millisecond string `chapter.lastPageRead`
/// stores, clamped to the known playback bounds.
String playbackProgressMsGlitch(Duration position, Duration duration) {
  var ms = position.inMilliseconds;
  if (ms < 0) ms = 0;
  if (duration > Duration.zero && ms > duration.inMilliseconds) {
    ms = duration.inMilliseconds;
  }
  return ms.toString();
}

/// Periodic checkpoint scheduler used by the player controls mixin. Kept
/// free of Flutter/widgets so the crash-recovery cadence can be unit tested.
class WatchProgressCheckpointGlitch {
  WatchProgressCheckpointGlitch({
    required this.read,
    required this.savePosition,
    required this.saveHistory,
    this.interval = const Duration(seconds: 5),
    this.historyEvery = 6,
    this.minDelta = const Duration(seconds: 3),
  });

  final ({Duration position, Duration duration, bool playing}) Function() read;
  final void Function(Duration position, Duration duration) savePosition;
  final void Function() saveHistory;
  final Duration interval;
  final int historyEvery;
  final Duration minDelta;

  Timer? _timer;
  Duration? _lastSaved;
  int _historyTicks = 0;

  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) => tick());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void tick() {
    final state = read();
    if (!state.playing) return;
    if (!shouldCheckpointPlaybackGlitch(
      position: state.position,
      duration: state.duration,
      lastSaved: _lastSaved,
      minDelta: minDelta,
    )) {
      return;
    }
    _lastSaved = state.position;
    savePosition(state.position, state.duration);
    _historyTicks++;
    if (historyEvery > 0 && _historyTicks >= historyEvery) {
      _historyTicks = 0;
      saveHistory();
    }
  }
}
