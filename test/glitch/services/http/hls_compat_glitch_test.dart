import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/http/hls_proxy.dart';

void main() {
  test('parses quoted HLS attribute lists with commas', () {
    final attributes = parseHlsAttributeListGlitch(
      'METHOD=AES-128,URI="https://keys.example/a,b.key",IV=0x1234',
    );
    expect(attributes['METHOD'], 'AES-128');
    expect(attributes['URI'], 'https://keys.example/a,b.key');
    expect(attributes['IV'], '0x1234');
  });

  test('normalizes BOM/CRLF and resolves EXT-X-DEFINE variables', () {
    final body =
        '\uFEFF#EXTM3U\r\n'
        '#EXT-X-DEFINE:NAME="host",VALUE="cdn.example.com"\r\n'
        '#EXTINF:4,\r\n'
        'https://{\$host}/seg.ts\r\n'
        '#EXT-X-ENDLIST\r\n';
    final normalized = normalizeHlsPlaylistGlitch(body);
    expect(normalized.startsWith('\uFEFF'), isFalse);
    expect(normalized.contains('\r'), isFalse);
    expect(normalized, contains('https://cdn.example.com/seg.ts'));
    expect(normalized, contains('#EXT-X-DEFINE:NAME="host"'));
  });

  test('resolves QUERYPARAM variables and keeps unknown placeholders', () {
    final body =
        '#EXTM3U\n'
        '#EXT-X-DEFINE:NAME="tok",QUERYPARAM="token"\n'
        '#EXT-X-KEY:METHOD=AES-128,URI="https://keys.example/{\$tok}.key"\n'
        '#EXTINF:4,\n'
        'seg-{\$tok}-{\$missing}.ts\n'
        '#EXT-X-ENDLIST\n';
    final normalized = normalizeHlsPlaylistGlitch(
      body,
      playlistUri: Uri.parse('https://cdn.example/list.m3u8?token=abc123'),
    );
    expect(normalized, contains('https://keys.example/abc123.key'));
    expect(normalized, contains('seg-abc123-{\$missing}.ts'));
  });

  test('resolved playlist rewrites every segment through the proxy', () {
    final body =
        '#EXTM3U\n'
        '#EXT-X-DEFINE:NAME="base",VALUE="https://cdn.example"\n'
        '#EXTINF:4,\n'
        '{\$base}/seg.ts\n'
        '#EXT-X-ENDLIST\n';
    final normalized = normalizeHlsPlaylistGlitch(body);
    final rewritten = rewriteHlsPlaylist(
      normalized,
      Uri.parse('https://cdn.example/list.m3u8'),
      (uri, type) => 'proxy://${type.name}/${uri.pathSegments.last}',
    );
    expect(rewritten, contains('proxy://transportStream/seg.ts'));
  });
}
