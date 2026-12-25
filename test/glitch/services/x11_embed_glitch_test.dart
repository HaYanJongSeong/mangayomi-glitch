import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/x11_embed_glitch.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
    expect(await X11EmbedGlitch.isAvailable(), isTrue);
    expect(
      await X11EmbedGlitch.updateRect(x: 0, y: 0, width: 640, height: 360),
      isTrue,
    );
    expect(calls.map((c) => c.method), ['isAvailable', 'updateRect']);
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
}
