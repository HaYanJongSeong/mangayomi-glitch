import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/services/atomic_json_glitch.dart';
import 'package:mangayomi/utils/log/logger.dart';
import 'package:path_provider/path_provider.dart';

/// Which parts of the pad-optimised UI are enabled.
///
/// The hint bar only appears while a gamepad is connected, whatever this
/// setting says; the toggle lets a user who keeps a pad plugged in hide it.
class GamepadUiSettingsGlitch {
  const GamepadUiSettingsGlitch({
    this.hintBar = true,
    this.focusHighlight = true,
    this.detailPanel = true,
  });

  final bool hintBar;
  final bool focusHighlight;
  final bool detailPanel;

  static const defaults = GamepadUiSettingsGlitch();
  static const fileName = 'glitch_gamepad_ui.json';

  factory GamepadUiSettingsGlitch.fromJson(Map<String, dynamic> json) =>
      GamepadUiSettingsGlitch(
        hintBar: json['hint_bar'] != false,
        focusHighlight: json['focus_highlight'] != false,
        detailPanel: json['detail_panel'] != false,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'hint_bar': hintBar,
    'focus_highlight': focusHighlight,
    'detail_panel': detailPanel,
  };

  GamepadUiSettingsGlitch copyWith({
    bool? hintBar,
    bool? focusHighlight,
    bool? detailPanel,
  }) => GamepadUiSettingsGlitch(
    hintBar: hintBar ?? this.hintBar,
    focusHighlight: focusHighlight ?? this.focusHighlight,
    detailPanel: detailPanel ?? this.detailPanel,
  );

  @override
  bool operator ==(Object other) =>
      other is GamepadUiSettingsGlitch &&
      other.hintBar == hintBar &&
      other.focusHighlight == focusHighlight &&
      other.detailPanel == detailPanel;

  @override
  int get hashCode => Object.hash(hintBar, focusHighlight, detailPanel);
}

class GamepadUiSettingsStoreGlitch {
  GamepadUiSettingsStoreGlitch(this.directory);

  final Future<Directory> Function() directory;

  Future<File> _file() async => File(
    '${(await directory()).path}${Platform.pathSeparator}'
    '${GamepadUiSettingsGlitch.fileName}',
  );

  Future<GamepadUiSettingsGlitch> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return GamepadUiSettingsGlitch.defaults;
      final json = jsonDecode(await file.readAsString());
      if (json is! Map) return GamepadUiSettingsGlitch.defaults;
      return GamepadUiSettingsGlitch.fromJson(
        Map<String, dynamic>.from(json),
      );
    } catch (error) {
      AppLogger.log(
        'Gamepad UI: could not read settings, using defaults: $error',
        logLevel: LogLevel.warning,
      );
      return GamepadUiSettingsGlitch.defaults;
    }
  }

  Future<void> save(GamepadUiSettingsGlitch settings) async {
    await writeJsonFileGlitch(await _file(), settings.toJson());
  }
}

class GamepadUiSettingsNotifierGlitch
    extends Notifier<GamepadUiSettingsGlitch> {
  GamepadUiSettingsNotifierGlitch([GamepadUiSettingsStoreGlitch? store])
    : _store =
          store ?? GamepadUiSettingsStoreGlitch(getApplicationSupportDirectory);

  final GamepadUiSettingsStoreGlitch _store;
  Future<void>? _loaded;
  Future<void> _writes = Future<void>.value();

  @override
  GamepadUiSettingsGlitch build() {
    _loaded = _store.load().then((settings) {
      if (ref.mounted) state = settings;
    });
    return GamepadUiSettingsGlitch.defaults;
  }

  Future<void> get ready => _loaded ?? Future<void>.value();

  Future<void> updateValues({
    bool? hintBar,
    bool? focusHighlight,
    bool? detailPanel,
  }) async {
    final result = _writes.catchError((_) {}).then((_) async {
      await ready;
      final next = state.copyWith(
        hintBar: hintBar,
        focusHighlight: focusHighlight,
        detailPanel: detailPanel,
      );
      await _store.save(next);
      if (ref.mounted) state = next;
    });
    _writes = result;
    await result;
  }
}

final gamepadUiSettingsProviderGlitch =
    NotifierProvider<
      GamepadUiSettingsNotifierGlitch,
      GamepadUiSettingsGlitch
    >(GamepadUiSettingsNotifierGlitch.new);
