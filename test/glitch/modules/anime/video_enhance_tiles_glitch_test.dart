import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/anime/video_enhance_glitch.dart';
import 'package:mangayomi/glitch/modules/anime/video_enhance_tiles_glitch.dart';
import 'package:mangayomi/glitch/services/external_mpv_glitch.dart';
import 'package:mangayomi/glitch/utils/duo_glitch.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
}

void main() {
  test('the picture rectangle follows the fit inside the player box', () {
    const box = Size(400, 800);
    const video = Size(1920, 1080);
    expect(
      videoPictureRectGlitch(box, video, BoxFit.contain),
      const Rect.fromLTWH(0, 287.5, 400, 225),
    );
    expect(videoPictureRectGlitch(box, video, BoxFit.cover), Offset.zero & box);
    expect(
      videoPictureRectGlitch(box, Size.zero, BoxFit.contain),
      Offset.zero & box,
    );
    expect(
      videoPictureRectGlitch(
        const Size(1000, 400),
        const Size(400, 400),
        BoxFit.contain,
      ),
      const Rect.fromLTWH(300, 0, 400, 400),
    );
  });

  testWidgets('the stats sit at the top right of a letterboxed picture', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const shown = VideoStatsGlitch(
      sourceFps: 24,
      shownFps: 24,
      width: 1920,
      height: 1080,
      outputWidth: 1920,
      outputHeight: 1080,
      upscale: '',
      interpolation: '',
    );
    final stats = ValueNotifier<VideoStatsGlitch?>(shown);
    await tester.pumpWidget(
      MaterialApp(home: Stack(children: [VideoStatsOverlayGlitch(stats)])),
    );
    stats.value = const VideoStatsGlitch(
      sourceFps: 0,
      shownFps: 0,
      width: 0,
      height: 0,
      outputWidth: 0,
      outputHeight: 0,
      upscale: '',
      interpolation: '',
    );
    await tester.pump();
    expect(find.byType(DecoratedBox), findsNothing);
    stats.value = shown;
    await tester.pump();
    final label = tester.getRect(find.byType(DecoratedBox).last);
    expect(label.top, 287.5 + 8);
    expect(label.right, 400 - 8);
  });

  testWidgets('on the Duo the reserved right edge does not push the stats in', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    DuoGlitch.current = true;
    addTearDown(() => DuoGlitch.current = false);
    final stats = ValueNotifier<VideoStatsGlitch?>(
      const VideoStatsGlitch(
        sourceFps: 24,
        shownFps: 24,
        width: 1920,
        height: 1080,
        outputWidth: 1920,
        outputHeight: 1080,
        upscale: '',
        interpolation: '',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(400, 800),
            padding: EdgeInsets.only(right: 80),
          ),
          child: Stack(children: [VideoStatsOverlayGlitch(stats)]),
        ),
      ),
    );
    expect(tester.getRect(find.byType(DecoratedBox).last).right, 400 - 8);
  });

  testWidgets('Linux defaults to MAKO only despite legacy interpolation', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('video_interp_tile');
    File(
      '${dir.path}/glitch_frame_interpolation_mode',
    ).writeAsStringSync('framerate');
    final oldPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(dir.path);
    ExternalPlayerSettingsGlitch.mako.value = false;
    addTearDown(() {
      PathProviderPlatform.instance = oldPaths;
      ExternalPlayerSettingsGlitch.mako.value = false;
      dir.deleteSync(recursive: true);
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.runAsync(() async {
      await ExternalPlayerSettingsGlitch.load();
      await container.read(videoInterpolationAdaptiveProviderGlitch.future);
      await container.read(videoUpscaleModeProviderGlitch.future);
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: VideoUpscaleTilesGlitch()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Frame interpolation (adaptive)'), findsNothing);
    expect(find.text('MAKO frame interpolation (adaptive)'), findsOneWidget);
    expect(find.text('Low'), findsNothing);
    expect(find.text('High'), findsNothing);
    final rows = tester
        .widgetList<ShioriSwitchRow>(find.byType(ShioriSwitchRow))
        .toList();
    expect(rows.single.value, isTrue);
    await tester.runAsync(() async {
      await ExternalPlayerSettingsGlitch.set(false);
      await ExternalPlayerSettingsGlitch.load();
    });
    await tester.pumpAndSettle();
    expect(tester.widget<ShioriSwitchRow>(find.byType(ShioriSwitchRow)).value, isFalse);
    expect(ExternalPlayerSettingsGlitch.useEmbeddedMpv, isFalse);
  });
}
