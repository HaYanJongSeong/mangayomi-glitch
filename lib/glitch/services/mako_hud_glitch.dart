import 'dart:io';

// Only accept observed presentation samples, never requested multipliers.
class MakoHudGlitch {
  static String? _mpvLine;
  static DateTime? _mpvAt;
  static void observe(String line) {
    if (!line.contains('generated_presented=')) return;
    _mpvLine = line;
    _mpvAt = DateTime.now();
  }

  static String label(String line, bool ko) {
    final values = {
      for (final m in RegExp(r'(\w+)=([^\s]+)').allMatches(line)) m[1]!: m[2]!,
    };
    final generated = int.tryParse(values['generated_presented'] ?? '');
    final base = double.tryParse(values['base_fps'] ?? '');
    final output = double.tryParse(values['observed_output_fps'] ?? '');
    if (generated == null ||
        generated < 0 ||
        base == null ||
        !base.isFinite ||
        base <= 0 ||
        output == null ||
        !output.isFinite ||
        output <= 0) {
      return ko ? 'MAKO · 실측 대기' : 'MAKO · awaiting data';
    }
    if (values['counter_estimate'] == '1') {
      final state = generated > 0
          ? (ko ? '보간 제출 추정' : 'estimated FG submits')
          : (ko ? '생성 없음' : 'no generation');
      return 'MAKO · $state · ${base.toStringAsFixed(1)} → ≈${output.toStringAsFixed(1)} fps · ${ko ? '목표' : 'target'} 60';
    }
    final status = generated > 0
        ? (ko ? '보간 중' : 'generating')
        : (ko ? '생성 없음' : 'no generation');
    return 'MAKO · $status · ${base.toStringAsFixed(1)} → ${output.toStringAsFixed(1)} fps · +$generated';
  }

  static Future<String> read({
    required bool ko,
    required bool engine,
    required bool enabled,
    required bool paused,
  }) async {
    if (!Platform.isLinux) return '';
    if (!enabled && !engine) return ko ? 'MAKO · 꺼짐' : 'MAKO · off';
    if (paused) return ko ? 'MAKO · 일시정지' : 'MAKO · paused';
    final now = DateTime.now();
    if (engine) {
      final path = Platform.environment['MANGAYOMI_MAKO_SAMPLE'];
      if (path != null) {
        try {
          final file = File(path);
          final stat = await file.stat();
          if (stat.size > 0 &&
              stat.size < 8192 &&
              now.difference(stat.modified).inMilliseconds < 3200) {
            return label(await file.readAsString(), ko);
          }
        } on IOException {
          /* Never infer activation from a missing sample. */
        }
      }
      return ko ? 'MAKO · 실측 미확인' : 'MAKO · unverified';
    }
    if (_mpvAt != null && now.difference(_mpvAt!).inMilliseconds < 3200) {
      return label(_mpvLine!, ko);
    }
    return ko ? 'MAKO · 켜짐 / 적용 미확인' : 'MAKO · requested / unverified';
  }
}