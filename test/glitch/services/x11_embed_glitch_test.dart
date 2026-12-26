import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/anime/utils/external_mpv_playback_glitch.dart';
import 'package:mangayomi/glitch/services/external_mpv_glitch.dart';
import 'package:mangayomi/glitch/services/x11_embed_glitch.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final vulkan = Platform.environment['FLUTTER_LINUX_RENDERER'] == 'vulkan';
  final calls = <MethodCall>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(X11EmbedGlitch.channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'isAvailable':
          return true;
        case 'show':
          return 123456789;
        case 'updateRect':
          return true;
        case 'hide':
          return true;
      }
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(X11EmbedGlitch.channel, null);
  });

  test('show forwards the rounded rect and returns the XID', () async {
    final xid = await X11EmbedGlitch.show(
      x: 10.4,
      y: 20.6,
      width: 300.2,
      height: 200.5,
    );
    if (vulkan) {
      expect(xid, isNull);
      expect(calls, isEmpty);
      return;
    }
    expect(xid, 123456789);
    expect(calls.last.method, 'show');
    expect(calls.last.arguments, {
      'x': 10,
      'y': 21,
      'width': 300,
      'height': 201,
    });
  });

  test('isAvailable and updateRect pass through the channel', () async {
    expect(await X11EmbedGlitch.isAvailable(), !vulkan);
    expect(
      await X11EmbedGlitch.updateRect(x: 0, y: 0, width: 640, height: 360),
      !vulkan,
    );
    expect(calls.map((c) => c.method), vulkan ? isEmpty : ['isAvailable', 'updateRect']);
  });

  test('platform errors fall back to null/false without throwing', () async {
    messenger.setMockMethodCallHandler(X11EmbedGlitch.channel, (call) async {
      throw PlatformException(code: 'no-xid', message: 'unavailable');
    });
    expect(await X11EmbedGlitch.isAvailable(), isFalse);
    expect(
      await X11EmbedGlitch.show(x: 0, y: 0, width: 10, height: 10),
      isNull,
    );
    expect(
      await X11EmbedGlitch.updateRect(x: 0, y: 0, width: 10, height: 10),
      isFalse,
    );
    await X11EmbedGlitch.hide();
  });
  test('Vulkan engine and explicit opt-out exclude embedded mpv', () {
    expect(
      X11EmbedGlitch.allowsEmbed({
        'FLUTTER_LINUX_RENDERER': 'vulkan',
        'MANGAYOMI_X11_EMBED': '1',
      }),
      isFalse,
    );
    expect(X11EmbedGlitch.allowsEmbed({'MANGAYOMI_X11_EMBED': '0'}), isFalse);
    expect(X11EmbedGlitch.allowsEmbed({'GDK_BACKEND': 'x11'}), isTrue);
  });
  test('Wayland and failed XID return control to built-in player', () async {
    final toggle = ExternalPlayerSettingsGlitch.mako;
    final old = toggle.value;
    addTearDown(() => toggle.value = old);
    toggle.value = true;
    final player = ExternalMpvPlaybackGlitch()
      ..embedRectProvider = () => const Rect.fromLTWH(0, 0, 640, 360);
    for (final available in [false, true]) {
      calls.clear();
      messenger.setMockMethodCallHandler(X11EmbedGlitch.channel, (call) async {
        calls.add(call);
        if (call.method == 'isAvailable') return available;
        return null;
      });
      expect(
        await player.openEpisode(
          resource: 'unused',
          headers: () async => null,
          start: Duration.zero,
          onPosition: (_) {},
          onExit: (_) {},
        ),
        isFalse,
      );
      expect(calls.map((c) => c.method), [
        if (!Platform.isLinux && !vulkan) ...[
          'isAvailable',
          if (available) ...['show', 'hide'],
        ],
      ]);
      expect(player.embedded, isFalse);
    }
  });
}
