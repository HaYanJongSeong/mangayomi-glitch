import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/http/hls_proxy.dart';

void main() {
  test('six second segments survive a transient gateway failure', () async {
    final dir = Platform.environment['GLITCH_HLS_FIXTURE']!;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = HttpClient();
    int hits = 0;
    addTearDown(() async {
      client.close(force: true);
      await server.close(force: true);
    });
    server.listen((r) async {
      final name = r.uri.pathSegments.single;
      if (name == 'check1.ts' && ++hits == 1) {
        r.response.statusCode = 503;
      } else if (RegExp(r'^check(\.m3u8|[0-3]\.ts)$').hasMatch(name)) {
        r.response.add(await File('$dir/$name').readAsBytes());
      } else {
        r.response.statusCode = 404;
      }
      await r.response.close();
    });
    final proxy = await HlsProxyService.instance.createUrl(
      'http://127.0.0.1:${server.port}/check.m3u8',
      {},
    );
    Future<HttpClientResponse> get(String url) async =>
        (await client.getUrl(Uri.parse(url))).close();
    final text = await utf8.decoder.bind(await get(proxy)).join();
    final segments = LineSplitter.split(text)
        .where((s) => s.startsWith('http'))
        .toList();
    expect(segments.length, 4);
    for (var i = 0; i < segments.length; i++) {
      final response = await get(segments[i]);
      expect(response.statusCode, 200);
      final f = File('$dir/recovered$i.ts');
      await response.pipe(f.openWrite());
      expect(await f.length(), await File('$dir/check$i.ts').length());
    }
    expect(hits, 2);
  }, skip: Platform.environment['GLITCH_HLS_FIXTURE'] == null);
}
