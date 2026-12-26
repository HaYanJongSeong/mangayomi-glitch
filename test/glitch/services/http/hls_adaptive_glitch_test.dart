import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangayomi/glitch/services/http/hls_adaptive_glitch.dart';
import 'package:mangayomi/glitch/services/http/hls_prefetch_glitch.dart';

void main() {
  test('slow network shrinks ahead window and concurrency to floors', () {
    final adaptive = HlsAdaptiveGlitch();

    // 128 KiB over 2 seconds = 64 KiB/s, well below the slow threshold.
    for (var i = 0; i < 8; i++) {
      adaptive.recordSample(
        bytes: 128 * 1024,
        duration: const Duration(seconds: 2),
      );
    }
    expect(adaptive.aheadSeconds, adaptive.minAheadSeconds);
    expect(adaptive.concurrency, adaptive.minConcurrency);
    expect(adaptive.bytesPerSecond, closeTo(64 * 1024, 1));
    expect(adaptive.samples, 8);
  });

  test('fast network grows ahead window and concurrency to ceilings', () {
    final adaptive = HlsAdaptiveGlitch(
      initialAheadSeconds: 20,
      initialConcurrency: 2,
    );
    for (var i = 0; i < 12; i++) {
      adaptive.recordSample(
        bytes: 4 * 1024 * 1024,
        duration: const Duration(seconds: 1),
      );
    }
    expect(adaptive.aheadSeconds, adaptive.maxAheadSeconds);
    expect(adaptive.concurrency, adaptive.maxConcurrency);
  });

  test('tiny samples are ignored and failures lower the buffer', () {
    final adaptive = HlsAdaptiveGlitch();
    adaptive.recordSample(bytes: 1024, duration: const Duration(seconds: 1));
    expect(adaptive.samples, 0);
    expect(adaptive.aheadSeconds, 30);
    expect(adaptive.concurrency, 6);

    adaptive.recordFailure();
    expect(adaptive.failures, 1);
    expect(adaptive.aheadSeconds, 26);
    expect(adaptive.concurrency, 5);

    adaptive.noteStall();
    expect(adaptive.aheadSeconds, 34);
  });

  test('prefetch feeds samples and adapts its effective window', () async {
    final requested = <String>[];
    final source = MockClient((request) async {
      requested.add(request.url.pathSegments.last);
      await Future<void>.delayed(const Duration(milliseconds: 2));
      return http.Response.bytes(List<int>.filled(128 * 1024, 1), 200);
    });
    final adaptive = HlsAdaptiveGlitch(
      initialAheadSeconds: 10,
      maxAheadSeconds: 20,
      initialConcurrency: 2,
      maxConcurrency: 4,
    );
    final cache = HlsPrefetchGlitch(
      source,
      aheadSeconds: 2,
      concurrency: 1,
      adaptive: adaptive,
    );
    addTearDown(() {
      cache.forget('adaptive');
      source.close();
    });
    cache.remember(
      'adaptive',
      [for (var i = 0; i < 6; i++) Uri.parse('https://cdn.example/$i')],
      const [6, 6, 6, 6, 6, 6],
      {},
    );
    for (var i = 0; i < 100 && adaptive.samples == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(adaptive.samples, greaterThan(0));
    expect(adaptive.aheadSeconds, greaterThan(10));
    expect(requested, isNotEmpty);
  });

  test('HLS retry also covers a transient send exception', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      if (calls == 1) throw http.ClientException('temporary reset');
      return http.Response.bytes([1, 2, 3], 200);
    });
    final request = http.AbortableRequest(
      'GET',
      Uri.https('cdn.example', '/seg.ts'),
    )..headers['range'] = 'bytes=0-';
    final response = await sendHlsGlitch(client, request);
    expect(calls, 2);
    expect(response.statusCode, 200);
    await response.stream.drain<void>();
    client.close();
  });
}
