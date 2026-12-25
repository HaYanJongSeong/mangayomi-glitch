import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/external_mpv_glitch.dart';

void main() {
  test('MAKO environment is adaptive and targets the display refresh', () {
    final env = ExternalMpvGlitch.environmentFor(targetFps: 60);
    expect(env['ENABLE_MAKO'], '1');
    expect(env['MAKO_ENV'], '1');
    expect(env['MAKO_FRAME_GENERATION_MODEL'], 'mako-fg');
    expect(env['MAKO_FRAME_GENERATION_ENABLED'], '1');
    expect(env['MAKO_FRAME_GENERATION_PROVISIONED'], '1');
    expect(env['MAKO_ADAPTIVE'], '1');
    expect(env['MAKO_TARGET_FPS'], '60');
    expect(env['MAKO_ADAPTIVE_TARGET_REFRESH_RATE'], '0');
    expect(env['MAKO_FLOW_SCALE'], '0.8');
    expect(env['MAKO_FG_MODE'], 'balanced');
    expect(env['DISABLE_LSFGVK'], '1');
    expect(env['DISABLE_LSFG'], '1');
    expect(env['DISABLE_MAKO_SPATIAL_SCALING'], '1');
    // No fixed multiplier or tier: the adaptive scheduler picks it.
    expect(env.containsKey('MAKO_MULTIPLIER'), isFalse);
    expect(env.containsKey('MAKO_ADAPTIVE_MAX_MULTIPLIER'), isFalse);
    expect(env.containsKey('DISABLE_MAKO'), isFalse);
  });

  test('MAKO target fps follows the display refresh with a safe fallback', () {
    expect(
      ExternalMpvGlitch.environmentFor(targetFps: 144)['MAKO_TARGET_FPS'],
      '144',
    );
    expect(
      ExternalMpvGlitch.environmentFor(targetFps: 59.94)['MAKO_TARGET_FPS'],
      '60',
    );
    expect(
      ExternalMpvGlitch.environmentFor(targetFps: 0)['MAKO_TARGET_FPS'],
      '60',
    );
    expect(
      ExternalMpvGlitch.environmentFor(targetFps: 500)['MAKO_TARGET_FPS'],
      '60',
    );
  });

  test('MAKO setting reads the legacy external player file', () {
    expect(ExternalPlayerSettingsGlitch.decodeMakoGlitch('mako'), isTrue);
    expect(ExternalPlayerSettingsGlitch.decodeMakoGlitch('true'), isTrue);
    expect(ExternalPlayerSettingsGlitch.decodeMakoGlitch('on'), isTrue);
    expect(ExternalPlayerSettingsGlitch.decodeMakoGlitch('lsfg'), isFalse);
    expect(ExternalPlayerSettingsGlitch.decodeMakoGlitch('off'), isFalse);
    expect(ExternalPlayerSettingsGlitch.decodeMakoGlitch(''), isFalse);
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

  test('embedded X11 child window passes --wid and forces x11vk', () {
    final args = ExternalMpvGlitch.argumentsFor(
      url: 'file:///tmp/a.mp4',
      wid: 123456789,
    );
    expect(args, contains('--wid=123456789'));
    expect(args, contains('--gpu-context=x11vk'));
    expect(args, contains('--vo=gpu'));
    expect(args, contains('--gpu-api=vulkan'));
    expect(args.last, 'file:///tmp/a.mp4');
  });

  test('the separate window keeps its own gpu context without --wid', () {
    final args = ExternalMpvGlitch.argumentsFor(url: 'file:///tmp/a.mp4');
    expect(args.any((a) => a.startsWith('--wid=')), isFalse);
  });
}
