import 'package:mangayomi/glitch/services/mako_hud_glitch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('adaptive counters are estimates, not target values', () {
    expect(
      MakoHudGlitch.label(
        'base_fps=24 observed_output_fps=36 generated_presented=12 counter_estimate=1',
        true,
      ),
      contains('≈36.0 fps · 목표 60'),
    );
  });
  test('requested or estimated output is not proof', () {
    expect(
      MakoHudGlitch.label('multiplier=2 projected_output_fps=60', true),
      contains('대기'),
    );
    expect(
      MakoHudGlitch.label(
        'base_fps=24 observed_output_fps=60 generated_presented=0',
        true,
      ),
      contains('생성 없음'),
    );
    expect(
      MakoHudGlitch.label(
        'base_fps=29.97 observed_output_fps=59.94 generated_presented=30',
        true,
      ),
      contains('보간 중'),
    );
  });
  test('disabled and paused cannot claim generation', () async {
    expect(
      await MakoHudGlitch.read(
        ko: true,
        engine: false,
        enabled: false,
        paused: false,
      ),
      contains('꺼짐'),
    );
    expect(
      await MakoHudGlitch.read(
        ko: true,
        engine: true,
        enabled: true,
        paused: true,
      ),
      contains('일시정지'),
    );
  });
}