// AppRun owns MAKO on Vulkan; legacy Linux builds can embed mpv on X11.
import 'package:mangayomi/glitch/services/mako_hud_glitch.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mangayomi/glitch/services/atomic_json_glitch.dart';
import 'package:mangayomi/utils/log/logger.dart';
import 'package:path_provider/path_provider.dart';

/// Persisted on/off switch for adaptive MAKO frame generation
/// (`glitch_external_player_mode`). Legacy `mako` counts as on; legacy
/// `lsfg`/`off` count as off.
class ExternalPlayerSettingsGlitch {
  // AppRun selects the renderer before Dart starts. Saving the switch must
  // never change the active session, even when switching episodes.
  static final engineActive =
      Platform.isLinux && engineEnabled(Platform.environment);

  static bool engineEnabled(Map<String, String> env) =>
      env['FLUTTER_LINUX_RENDERER'] == 'vulkan' &&
      env['ENABLE_MAKO'] == '1' &&
      env['MANGAYOMI_MAKO_ENGINE'] == '1';

  static bool get useEmbeddedMpv => !Platform.isLinux && !engineActive && mako.value;

  static const fileName = 'glitch_external_player_mode';
  static final ValueNotifier<bool> mako = ValueNotifier<bool>(Platform.isLinux);

  static Future<File> _file() async => File(
    '${(await getApplicationSupportDirectory()).path}'
    '${Platform.pathSeparator}$fileName',
  );

  static bool decodeMakoGlitch(String text) {
    final value = text.trim();
    return value == 'true' || value == 'on' || value == 'mako';
  }

  static Future<void> load() async {
    try {
      final file = await _file();
      mako.value = await file.exists()
          ? decodeMakoGlitch(await file.readAsString())
          : Platform.isLinux;
    } catch (_) {
      mako.value = false;
    }
  }

  static Future<void> set(bool value) async {
    await writeTextFileGlitch(await _file(), '$value');
    mako.value = value;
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
    if (override != null &&
        override.isNotEmpty &&
        File(override).existsSync()) {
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

  /// Environment overrides for adaptive MAKO frame generation targeting
  /// 60 fps (independent of [targetFps]). MAKO's adaptive scheduler picks
  /// the multiplier and sheds load by itself; no fixed multiplier is passed.
  /// The parent environment is kept (HOME, DISPLAY, WAYLAND_DISPLAY, XDG_*).
  static Map<String, String> environmentFor({double targetFps = 60}) {
    return <String, String>{
      'ENABLE_MAKO': '1',
      'MAKO_ENV': '1',
      'MAKO_FRAME_GENERATION_MODEL': 'mako-fg',
      'MAKO_FRAME_GENERATION_ENABLED': '1',
      'MAKO_FRAME_GENERATION_PROVISIONED': '1',
      'MAKO_ADAPTIVE': '1',
      'MAKO_TARGET_FPS': '60',
      'MAKO_ADAPTIVE_TARGET_REFRESH_RATE': '0',
      'MAKO_ADAPTIVE_AUTO_BASE_FPS_CAP': '0',
      'MAKO_ADAPTIVE_FRACTIONAL_REAL_FRAME_PRIORITY': 'auto',
      'MAKO_ADAPTIVE_MAX_MULTIPLIER': '3',
      'MAKO_ADAPTIVE_STABLE_CADENCE': '1',
      'MAKO_DYNAMIC_CADENCE_RECOVERY': '1',
      'MAKO_DYNAMIC_CADENCE_PROBE_INTERVAL_SECONDS': '3',
      'MAKO_BASE_FPS_CAP': '0',
      'MAKO_FLOW_SCALE': '0.8',
      'MAKO_FG_MODE': 'balanced',
      'DISABLE_LSFGVK': '1',
      'DISABLE_LSFG': '1',
      'DISABLE_MAKO_SPATIAL_SCALING': '1',
    };
  }

  static List<String> argumentsFor({
    required String url,
    Map<String, String>? headers,
    Duration start = Duration.zero,
    String? title,
    String? ipcPath,
    required int wid,
  }) {
    if (wid <= 0 || wid > 0xffffffff) throw ArgumentError.value(wid, 'wid');
    final args = <String>[
      '--no-config',
      '--force-window=no',
      '--keep-open=no',
      '--vo=gpu-next',
      '--target-colorspace-hint=no',
      '--target-prim=bt.709',
      '--target-trc=srgb',
      '--dither-depth=8',
      '--gpu-api=vulkan',
      '--gpu-context=x11vk',
      '--wid=$wid',
      '--hwdec=auto-safe',
      '--osc=yes',
      '--osd-level=1',
      '--title=${title ?? 'Mangayomi Glitch'}',
      '--save-position-on-quit=no',
      if (start > Duration.zero)
        '--start=${(start.inMilliseconds / 1000).toStringAsFixed(3)}',
      if (ipcPath != null) '--input-ipc-server=$ipcPath',
      ..._headerArgs(headers),
      '--',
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

  /// Starts external mpv for [url] with adaptive MAKO targeting [targetFps].
  /// Only accept an X11 child; wait for video output before taking over.
  static Future<ExternalMpvSessionGlitch?> launch({
    required String url,
    Map<String, String>? headers,
    Duration start = Duration.zero,
    String? title,
    double targetFps = 60,
    void Function(Duration position)? onPosition,
    required int wid,
  }) async {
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
      wid: wid,
    );
    final environment = Map<String, String>.of(Platform.environment)
      ..removeWhere((key, _) => key.startsWith('MAKO_'))
      ..addAll(environmentFor(targetFps: targetFps));
    // Optional log-based verification: write MAKO present diagnostics to a file.
    final diagnostics = Platform.environment['MANGAYOMI_MAKO_DIAGNOSTICS'];
    if (diagnostics != null && diagnostics.isNotEmpty) {
      environment['MAKO_PRESENT_DIAGNOSTICS'] = '1';
      environment['MAKO_PRESENT_DIAGNOSTICS_LOG'] = diagnostics;
    }
    AppLogger.log('MAKO: trying X11 child 0x${wid.toRadixString(16)}');
    environment['MAKO_PRESENT_DIAGNOSTICS'] = '1';
    final process = await Process.start(
      mpv,
      args,
      environment: environment,
      includeParentEnvironment: false,
    );
    // Drain the pipes so a chatty mpv can never block on a full buffer.
    process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(MakoHudGlitch.observe, onError: (Object _) {});
    unawaited(process.stderr.drain<void>().catchError((_) {}));
    final session = ExternalMpvSessionGlitch(process, ipcPath);
    final ready = Completer<bool>();
    unawaited(_watchIpc(session, onPosition, ready));
    final started = await Future.any([
      ready.future,
      process.exitCode.then((_) => false),
    ]).timeout(const Duration(seconds: 10), onTimeout: () => false);
    if (!started) {
      await session.close();
      return null;
    }
    return session;
  }

  static Future<void> _watchIpc(
    ExternalMpvSessionGlitch session,
    void Function(Duration position)? onPosition,
    Completer<bool> ready,
  ) async {
    for (var attempt = 0; attempt < 50; attempt++) {
      try {
        final socket = await Socket.connect(
          InternetAddress(session.ipcPath, type: InternetAddressType.unix),
          0,
        );
        session.attachSocket(socket);
        socket.writeln('{"command":["observe_property",2,"vo-configured"]}');
        socket.write('{"command":["observe_property",1,"time-pos"]}\n');
        socket
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen(
              (line) {
                try {
                  final json = jsonDecode(line);
                  if (!ready.isCompleted &&
                      json is Map &&
                      json['event'] == 'property-change' &&
                      json['name'] == 'vo-configured' &&
                      json['data'] == true) {
                    ready.complete(true);
                  }
                  if (ready.isCompleted &&
                      json is Map &&
                      json['event'] == 'property-change' &&
                      json['name'] == 'time-pos' &&
                      json['data'] is num) {
                    final position = Duration(
                      milliseconds: ((json['data'] as num) * 1000).round(),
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