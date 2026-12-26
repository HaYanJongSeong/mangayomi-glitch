import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/external_mpv_glitch.dart';

void main() {
  test('engine mode requires the complete AppRun contract', () {
    const env = {
      'FLUTTER_LINUX_RENDERER': 'vulkan',
      'ENABLE_MAKO': '1',
      'MANGAYOMI_MAKO_ENGINE': '1',
    };
    expect(ExternalPlayerSettingsGlitch.engineEnabled(env), isTrue);
    for (final key in env.keys) {
      expect(
        ExternalPlayerSettingsGlitch.engineEnabled({...env}..remove(key)),
        isFalse,
      );
      expect(
        ExternalPlayerSettingsGlitch.engineEnabled({...env, key: '0'}),
        isFalse,
      );
    }
  });

  test('changing saved MAKO never overrides engine ownership', () {
    final setting = ExternalPlayerSettingsGlitch.mako;
    final before = setting.value;
    addTearDown(() => setting.value = before);
    setting.value = true;
    expect(
      ExternalPlayerSettingsGlitch.useEmbeddedMpv,
      isFalse,
    );
    setting.value = false;
    expect(ExternalPlayerSettingsGlitch.useEmbeddedMpv, isFalse);
  });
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
    expect(env['MAKO_ADAPTIVE_AUTO_BASE_FPS_CAP'], '0');
    expect(env['MAKO_ADAPTIVE_FRACTIONAL_REAL_FRAME_PRIORITY'], 'auto');
    expect(env['MAKO_ADAPTIVE_MAX_MULTIPLIER'], '3');
    expect(env['MAKO_ADAPTIVE_STABLE_CADENCE'], '1');
    expect(env['MAKO_DYNAMIC_CADENCE_RECOVERY'], '1');
    expect(env['MAKO_DYNAMIC_CADENCE_PROBE_INTERVAL_SECONDS'], '3');
    expect(env['MAKO_BASE_FPS_CAP'], '0');
    expect(env.containsKey('DISABLE_MAKO'), isFalse);
  });

  test('MAKO target fps stays at 60 regardless of display refresh', () {
    expect(
      ExternalMpvGlitch.environmentFor(targetFps: 144)['MAKO_TARGET_FPS'],
      '60',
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
      wid: 42,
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
    expect(args, contains('--vo=gpu-next'));
    expect(args, contains('--gpu-api=vulkan'));
    expect(args.any((a) => a.startsWith('--gpu-context=')), isTrue);
    expect(args, contains('--start=12.500'));
    expect(args, contains('--user-agent=TestAgent/1.0'));
    expect(args, contains('--referrer=https://example.test/'));
    expect(args, contains('--http-header-fields=X-Custom: abc'));
    expect(args, contains('--input-ipc-server=/tmp/test.sock'));
    expect(args.last, 'https://example.test/video.m3u8');
  });

  test('no start option at position zero', () {
    final args = ExternalMpvGlitch.argumentsFor(
      wid: 42,
      url: 'file:///tmp/a.mp4',
    );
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
    expect(args, contains('--vo=gpu-next'));
    expect(args, contains('--gpu-api=vulkan'));
    expect(args.last, 'file:///tmp/a.mp4');
  });

  test('reject root, invalid and oversized XIDs', () {
    for (final id in [0, -1, 0x100000000]) {
      expect(
        () => ExternalMpvGlitch.argumentsFor(wid: id, url: 'video'),
        throwsArgumentError,
      );
    }
  });
}