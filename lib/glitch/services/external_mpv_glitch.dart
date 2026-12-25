// GLITCH: external mpv (Vulkan output) with MAKO / lsfg-vk frame generation.
//
// The embedded player renders through media_kit's OpenGL texture, so Vulkan
// implicit layers (MAKO Renderer, lsfg-vk) cannot attach to it. This option
// hands the resolved stream URL to a separate mpv process that outputs with
// `--vo=gpu --gpu-api=vulkan` and runs under the chosen layer's environment
// profile. Verified on Miriam with mpv 0.41.0 + MAKO Renderer 5.9.0:
// 640x360 30 fps → observed_output_fps ≈ 63 (2x).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mangayomi/glitch/services/atomic_json_glitch.dart';
import 'package:mangayomi/utils/log/logger.dart';
import 'package:path_provider/path_provider.dart';

enum ExternalPlayerModeGlitch {
  off,
  mako,
  lsfg;

  String title(bool ko) => switch (this) {
    off => ko ? '끄기' : 'Off',
    mako => 'MAKO',
    lsfg => 'lsfg-vk',
  };

  String? subtitle(bool ko) => switch (this) {
    off => null,
    mako => ko
        ? '외부 mpv · Vulkan 출력 · MAKO Renderer 프레임 생성(2배)'
        : 'External mpv · Vulkan output · MAKO Renderer frame generation (2×)',
    lsfg => ko
        ? '외부 mpv · Vulkan 출력 · lsfg-vk 프레임 생성(2배)'
        : 'External mpv · Vulkan output · lsfg-vk frame generation (2×)',
  };
}

/// Persisted choice for the external player (`glitch_external_player_mode`).
class ExternalPlayerSettingsGlitch {
  static const fileName = 'glitch_external_player_mode';
  static final ValueNotifier<ExternalPlayerModeGlitch> mode =
      ValueNotifier<ExternalPlayerModeGlitch>(ExternalPlayerModeGlitch.off);

  static Future<File> _file() async => File(
    '${(await getApplicationSupportDirectory()).path}'
    '${Platform.pathSeparator}$fileName',
  );

  static Future<void> load() async {
    try {
      final text = await (await _file()).readAsString();
      mode.value = ExternalPlayerModeGlitch.values.firstWhere(
        (m) => m.name == text.trim(),
        orElse: () => ExternalPlayerModeGlitch.off,
      );
    } catch (_) {
      mode.value = ExternalPlayerModeGlitch.off;
    }
  }

  static Future<void> set(ExternalPlayerModeGlitch value) async {
    await writeTextFileGlitch(await _file(), value.name);
    mode.value = value;
  }
}

/// One running external mpv process and its IPC socket.
class ExternalMpvSessionGlitch {
  ExternalMpvSessionGlitch(this.process, this.ipcPath);

  final Process process;
  final String ipcPath;
  Socket? _socket;
  Duration? lastPosition;

  void attachSocket(Socket socket) {
    _socket = socket;
  }

  Future<void> close() async {
    try {
      await _socket?.close();
    } catch (_) {}
    _socket = null;
    try {
      process.kill();
    } catch (_) {}
  }
}

abstract final class ExternalMpvGlitch {
  /// Locates an mpv executable: `MANGAYOMI_MPV`, `~/.local/bin/mpv`, PATH,
  /// then the usual system locations.
  static String? findMpv() {
    final override = Platform.environment['MANGAYOMI_MPV'];
    if (override != null && override.isNotEmpty && File(override).existsSync()) {
      return override;
    }
    final home = Platform.environment['HOME'] ?? '';
    final candidates = <String>[
      if (home.isNotEmpty) '$home/.local/bin/mpv',
      '/usr/bin/mpv',
      '/usr/local/bin/mpv',
    ];
    for (final candidate in candidates) {
      if (File(candidate).existsSync()) return candidate;
    }
    final path = Platform.environment['PATH'] ?? '';
    for (final dir in path.split(':')) {
      if (dir.isEmpty) continue;
      final candidate = '$dir/mpv';
      if (File(candidate).existsSync()) return candidate;
    }
    return null;
  }

  /// Environment overrides for the chosen frame-generation layer. The parent
  /// environment is kept (HOME, DISPLAY, WAYLAND_DISPLAY, XDG_*).
  static Map<String, String> environmentFor(ExternalPlayerModeGlitch mode) {
    final env = <String, String>{};
    if (mode == ExternalPlayerModeGlitch.mako) {
      env.addAll(<String, String>{
        'ENABLE_MAKO': '1',
        'MAKO_ENV': '1',
        'MAKO_FRAME_GENERATION_MODEL': 'mako-fg',
        'MAKO_FRAME_GENERATION_ENABLED': '1',
        'MAKO_FRAME_GENERATION_PROVISIONED': '1',
        'MAKO_MULTIPLIER': '2',
        'MAKO_FLOW_SCALE': '0.8',
        'MAKO_FG_MODE': 'balanced',
        'MAKO_ADAPTIVE': '0',
        'DISABLE_LSFGVK': '1',
        'DISABLE_LSFG': '1',
        'DISABLE_MAKO_SPATIAL_SCALING': '1',
      });
    } else if (mode == ExternalPlayerModeGlitch.lsfg) {
      final home = Platform.environment['HOME'] ?? '';
      env.addAll(<String, String>{
        'LSFGVK_ENV': '1',
        'LSFGVK_DLL_PATH':
            '$home/.local/share/Steam/steamapps/common/Lossless Scaling/lsfg-vk.dll',
        'LSFGVK_MULTIPLIER': '2',
        'LSFGVK_FLOW_SCALE': '0.8',
        'DISABLE_MAKO': '1',
      });
    }
    return env;
  }

  static List<String> argumentsFor({
    required String url,
    Map<String, String>? headers,
    Duration start = Duration.zero,
    String? title,
    String? ipcPath,
  }) {
    final hasDisplay = (Platform.environment['DISPLAY'] ?? '').isNotEmpty;
    final args = <String>[
      '--no-config',
      '--force-window=yes',
      '--keep-open=no',
      '--vo=gpu',
      '--gpu-api=vulkan',
      '--gpu-context=${hasDisplay ? 'x11vk' : 'waylandvk'}',
      '--hwdec=auto-safe',
      '--osc=yes',
      '--osd-level=1',
      '--title=${title ?? 'Mangayomi Glitch'}',
      '--save-position-on-quit=no',
      if (start > Duration.zero)
        '--start=${(start.inMilliseconds / 1000).toStringAsFixed(3)}',
      if (ipcPath != null) '--input-ipc-server=$ipcPath',
      ..._headerArgs(headers),
      url,
    ];
    return args;
  }

  static List<String> _headerArgs(Map<String, String>? headers) {
    if (headers == null || headers.isEmpty) return const [];
    final args = <String>[];
    final rest = <String>[];
    headers.forEach((key, value) {
      final lower = key.toLowerCase();
      if (lower == 'user-agent') {
        args.add('--user-agent=$value');
      } else if (lower == 'referer' || lower == 'referrer') {
        args.add('--referrer=$value');
      } else {
        rest.add('$key: $value');
      }
    });
    if (rest.isNotEmpty) args.add('--http-header-fields=${rest.join(',')}');
    return args;
  }

  /// Starts external mpv for [url]. Returns null when no mpv is installed.
  static Future<ExternalMpvSessionGlitch?> launch({
    required ExternalPlayerModeGlitch mode,
    required String url,
    Map<String, String>? headers,
    Duration start = Duration.zero,
    String? title,
    void Function(Duration position)? onPosition,
  }) async {
    if (mode == ExternalPlayerModeGlitch.off) return null;
    final mpv = findMpv();
    if (mpv == null) {
      AppLogger.log(
        'External mpv: no mpv executable found',
        logLevel: LogLevel.warning,
      );
      return null;
    }
    final ipcPath =
        '${Directory.systemTemp.path}/mangayomi-mpv-'
        '${DateTime.now().microsecondsSinceEpoch}.sock';
    final args = argumentsFor(
      url: url,
      headers: headers,
      start: start,
      title: title,
      ipcPath: ipcPath,
    );
    final process = await Process.start(
      mpv,
      args,
      environment: environmentFor(mode),
    );
    // Drain the pipes so a chatty mpv can never block on a full buffer.
    unawaited(process.stdout.drain<void>().catchError((_) {}));
    unawaited(process.stderr.drain<void>().catchError((_) {}));
    final session = ExternalMpvSessionGlitch(process, ipcPath);
    unawaited(_watchIpc(session, onPosition));
    return session;
  }

  static Future<void> _watchIpc(
    ExternalMpvSessionGlitch session,
    void Function(Duration position)? onPosition,
  ) async {
    for (var attempt = 0; attempt < 50; attempt++) {
      try {
        final socket = await Socket.connect(
          InternetAddress(session.ipcPath, type: InternetAddressType.unix),
          0,
        );
        session.attachSocket(socket);
        socket.write(
          '{"command":["observe_property",1,"time-pos"]}\n',
        );
        socket
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen(
              (line) {
                try {
                  final json = jsonDecode(line);
                  if (json is Map &&
                      json['event'] == 'property-change' &&
                      json['name'] == 'time-pos' &&
                      json['data'] is num) {
                    final position = Duration(
                      milliseconds:
                          ((json['data'] as num) * 1000).round(),
                    );
                    session.lastPosition = position;
                    onPosition?.call(position);
                  }
                } catch (_) {}
              },
              onError: (_) {},
              cancelOnError: true,
            );
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  }
}
