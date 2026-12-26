import 'package:bot_toast/bot_toast.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/video.dart' as vid;
import 'package:mangayomi/modules/anime/mixins/anime_track_selection_mixin.dart';
import 'package:mangayomi/modules/anime/utils/video_prefs.dart';
import 'package:media_kit/media_kit.dart';

class _Player extends Fake implements Player {
  final selected = <SubtitleTrack>[];
  @override
  PlayerState state = const PlayerState();
  @override
  PlatformPlayer? get platform => null;
  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    selected.add(track);
  }
}

class _Host extends ConsumerStatefulWidget {
  const _Host(this.player, {required this.sources});
  final Player player;
  final List<vid.Track> sources;
  @override
  ConsumerState<_Host> createState() => _State();
}

class _State extends ConsumerState<_Host> with AnimeTrackSelectionMixin<_Host> {
  @override
  Player get trackPlayer => widget.player;
  @override
  List<vid.Video> get trackVideos => [];
  @override
  vid.Video get firstVideoForTracks =>
      vid.Video('video', 'auto', 'video', subtitles: widget.sources);
  @override
  bool get isLocalForTracks => false;
  @override
  String get defaultSubtitleLanguage => 'Korean';
  @override
  bool get subtitlesOnByDefault => true;
  @override
  String get preferredAudioLanguagesCsv => '';
  @override
  final selectedVideoPrefs = ValueNotifier<VideoPrefs?>(null);
  @override
  Future<void> openMediaFromTrackSelection(VideoPrefs prefs) async {}
  @override
  void dispose() {
    selectedVideoPrefs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Scaffold();
}

Future<_State> _mount(WidgetTester tester, _Host host) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        builder: BotToastInit(),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: host,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tester.state<_State>(find.byType(_Host));
}

const _videoTrack = Tracks(video: [VideoTrack('1', null, null)]);

void main() {
  testWidgets('Korean source subtitle wins over an earlier English track', (
    tester,
  ) async {
    final player = _Player()..state = const PlayerState(tracks: _videoTrack);
    final state = await _mount(
      tester,
      _Host(
        player,
        sources: [
          vid.Track(file: 'https://example.org/en.vtt', label: 'English'),
          vid.Track(file: 'https://example.org/ko.vtt', label: '한국어'),
        ],
      ),
    );
    state.initializeDefaultSubtitleAndAudioTracks();
    await tester.pump();
    expect(player.selected.single.uri, isTrue);
    expect(player.selected.single.id, 'https://example.org/ko.vtt');
  });

  testWidgets('Korean embedded subtitle beats a non-Korean source track', (
    tester,
  ) async {
    final player = _Player()
      ..state = const PlayerState(
        tracks: Tracks(
          video: [VideoTrack('1', null, null)],
          subtitle: [SubtitleTrack('3', '한국어', '한국어')],
        ),
      );
    final state = await _mount(
      tester,
      _Host(
        player,
        sources: [
          vid.Track(file: 'https://example.org/en.vtt', label: 'English'),
        ],
      ),
    );
    state.initializeDefaultSubtitleAndAudioTracks();
    await tester.pump();
    expect(player.selected.single.id, '3');
  });

  testWidgets('transient mpv off does not erase an external subtitle pick', (
    tester,
  ) async {
    final player = _Player()..state = const PlayerState(tracks: _videoTrack);
    final state = await _mount(
      tester,
      _Host(
        player,
        sources: [
          vid.Track(file: 'https://example.org/ko.vtt', label: '한국어'),
        ],
      ),
    );
    state.initializeDefaultSubtitleAndAudioTracks();
    await tester.pump();
    expect(state.activeSubtitleTrack?.id, 'https://example.org/ko.vtt');

    player.state = const PlayerState(
      tracks: _videoTrack,
      track: Track(subtitle: SubtitleTrack('no', null, null)),
    );
    await state.syncActiveSubtitleTrackFromMpv();
    expect(state.activeSubtitleTrack?.id, 'https://example.org/ko.vtt');

    // An explicit Off still wins.
    await state.setSubtitleTrack(SubtitleTrack.no());
    expect(state.activeSubtitleTrack?.id, 'no');
    await state.syncActiveSubtitleTrackFromMpv();
    expect(state.activeSubtitleTrack?.id, 'no');
    await tester.pumpWidget(const SizedBox());
  });
}
