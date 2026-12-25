import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/external_mpv_glitch.dart';

void main() {
  test('MAKO environment enables the layer and disables lsfg', () {
    final env = ExternalMpvGlitch.environmentFor(ExternalPlayerModeGlitch.mako);
    expect(env['ENABLE_MAKO'], '1');
    expect(env['MAKO_ENV'], '1');
    expect(env['MAKO_FRAME_GENERATION_MODEL'], 'mako-fg');
    expect(env['MAKO_FRAME_GENERATION_ENABLED'], '1');
    expect(env['MAKO_FRAME_GENERATION_PROVISIONED'], '1');
    expect(env['MAKO_MULTIPLIER'], '2');
    expect(env['DISABLE_LSFGVK'], '1');
    expect(env['DISABLE_LSFG'], '1');
    expect(env.containsKey('DISABLE_MAKO'), isFalse);
  });

  test('lsfg environment enables lsfg-vk and disables MAKO', () {
    final env = ExternalMpvGlitch.environmentFor(ExternalPlayerModeGlitch.lsfg);
    expect(env['LSFGVK_ENV'], '1');
    expect(env['LSFGVK_MULTIPLIER'], '2');
    expect(env['LSFGVK_DLL_PATH'], endsWith('lsfg-vk.dll'));
    expect(env['DISABLE_MAKO'], '1');
    expect(env.containsKey('ENABLE_MAKO'), isFalse);
  });

  test('off has no environment overrides', () {
    expect(ExternalMpvGlitch.environmentFor(ExternalPlayerModeGlitch.off), isEmpty);
  });

  test('arguments use Vulkan output, start time and stream headers', () {
    final args = ExternalMpvGlitch.argumentsFor(
      url: 'https://example.test/video.m3u8',
      headers: {
        'User-Agent': 'TestAgent/1.0',
        'Referer': 'https://example.test/',
        'X-Custom': 'abc',
      },
      start: const Duration(milliseconds: 12500),
      title: 'Mangayomi Glitch',
      ipcPath: '/tmp/test.sock',
    );
    expect(args, contains('--vo=gpu'));
    expect(args, contains('--gpu-api=vulkan'));
    expect(
      args.any((a) => a.startsWith('--gpu-context=')),
      isTrue,
    );
    expect(args, contains('--start=12.500'));
    expect(args, contains('--user-agent=TestAgent/1.0'));
    expect(args, contains('--referrer=https://example.test/'));
    expect(args, contains('--http-header-fields=X-Custom: abc'));
    expect(args, contains('--input-ipc-server=/tmp/test.sock'));
    expect(args.last, 'https://example.test/video.m3u8');
  });

  test('no start option at position zero', () {
    final args = ExternalMpvGlitch.argumentsFor(url: 'file:///tmp/a.mp4');
    expect(args.any((a) => a.startsWith('--start=')), isFalse);
    expect(args.last, 'file:///tmp/a.mp4');
  });
}
