import 'dart:math' as math;

/// GLITCH: network-adaptive HLS buffer tuning.
///
/// Observes completed segment downloads and moves the prefetch window and
/// concurrency between conservative and aggressive bounds:
/// - slow/failed transfers shrink the window (fewer open requests, less
///   bandwidth contention) down to the minimum;
/// - fast transfers grow it back up to the maximum;
/// - playback stalls raise the read-ahead without lowering concurrency.
///
/// Pure state machine; [HlsPrefetchGlitch] feeds it samples and reads
/// [aheadSeconds]/[concurrency] when scheduling work.
class HlsAdaptiveGlitch {
  HlsAdaptiveGlitch({
    this.minAheadSeconds = 12.0,
    this.maxAheadSeconds = 60.0,
    double initialAheadSeconds = 30.0,
    this.minConcurrency = 2,
    this.maxConcurrency = 6,
    int initialConcurrency = 6,
    this.slowBytesPerSecond = 384 * 1024,
    this.fastBytesPerSecond = 1536 * 1024,
    this.smoothing = 0.35,
    this.minimumSampleBytes = 64 * 1024,
  }) : assert(minAheadSeconds > 0),
       assert(maxAheadSeconds >= minAheadSeconds),
       assert(minConcurrency > 0),
       assert(maxConcurrency >= minConcurrency),
       assert(slowBytesPerSecond >= 0),
       assert(fastBytesPerSecond >= slowBytesPerSecond),
       assert(smoothing > 0 && smoothing <= 1),
       _aheadSeconds = initialAheadSeconds
           .clamp(minAheadSeconds, maxAheadSeconds)
           .toDouble(),
       _concurrency = initialConcurrency
           .clamp(minConcurrency, maxConcurrency)
           .toInt();

  final double minAheadSeconds;
  final double maxAheadSeconds;
  final int minConcurrency;
  final int maxConcurrency;
  final double slowBytesPerSecond;
  final double fastBytesPerSecond;
  final double smoothing;
  final int minimumSampleBytes;

  double _aheadSeconds;
  int _concurrency;
  double? _bytesPerSecond;
  int _samples = 0;
  int _failures = 0;

  double get aheadSeconds => _aheadSeconds;
  int get concurrency => _concurrency;
  double? get bytesPerSecond => _bytesPerSecond;
  int get samples => _samples;
  int get failures => _failures;

  void recordSample({
    required int bytes,
    required Duration duration,
    bool failed = false,
    DateTime? now,
  }) {
    if (failed) {
      recordFailure(now: now);
      return;
    }
    if (bytes < minimumSampleBytes || duration <= Duration.zero) return;
    final bytesPerSecond =
        bytes * Duration.microsecondsPerSecond / duration.inMicroseconds;
    _samples++;
    final previous = _bytesPerSecond;
    _bytesPerSecond = previous == null
        ? bytesPerSecond
        : previous + (bytesPerSecond - previous) * smoothing;
    final smoothed = _bytesPerSecond!;
    if (smoothed <= slowBytesPerSecond) {
      _aheadSeconds = math
          .max(minAheadSeconds, _aheadSeconds - 6)
          .toDouble();
      _concurrency = math.max(minConcurrency, _concurrency - 1);
    } else if (smoothed >= fastBytesPerSecond) {
      _aheadSeconds = math
          .min(maxAheadSeconds, _aheadSeconds + 4)
          .toDouble();
      _concurrency = math.min(maxConcurrency, _concurrency + 1);
    }
  }

  void recordFailure({DateTime? now}) {
    _failures++;
    _aheadSeconds = math.max(minAheadSeconds, _aheadSeconds - 4).toDouble();
    _concurrency = math.max(minConcurrency, _concurrency - 1);
  }

  /// Playback reported a buffering stall; keep a deeper read-ahead so the
  /// next playthrough absorbs network jitter.
  void noteStall({double? bufferedSeconds}) {
    _aheadSeconds = math.min(maxAheadSeconds, _aheadSeconds + 8).toDouble();
  }
}
