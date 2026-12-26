import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/anime/video_enhance_glitch.dart';
void main() {
  VideoStatsGlitch stats(double? s, int? d) => VideoStatsGlitch(sourceFps: 24, shownFps: 24, width: 1280, height: 720, outputWidth: 0, outputHeight: 0, upscale: '', interpolation: '', makoStatus: 'MAKO', bufferSeconds:s, frameDrops:d);
  test('Missing playback metrics are not reported as zero', () {
    expect(stats(null,null).lines(true),stats(double.nan,-1).lines(true));
    expect(stats(null,null).lines(true).length,4);
  });
  test('Player metrics remain separate from generation', () {
    expect(stats(4.25,0).lines(true),containsAll(['MAKO','버퍼 4.3초','플레이어 프레임 누락 0']));
  });
}
