import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/subtitle_preference_glitch.dart';
import 'package:mangayomi/glitch/services/subtitle_match_glitch.dart';
import 'package:mangayomi/glitch/services/xbox_ai_glitch.dart';
import 'package:mangayomi/models/video.dart' as vid;
import 'package:media_kit/media_kit.dart';

void main() {
  test('recognizes Korean in tags, titles and filenames', () {
    expect(subtitleLanguageFamilyGlitch('ko'), 'korean');
    expect(subtitleLanguageFamilyGlitch('ko-KR'), 'korean');
    expect(subtitleLanguageFamilyGlitch('kor'), 'korean');
    expect(subtitleLanguageFamilyGlitch('Korean'), 'korean');
    expect(subtitleLanguageFamilyGlitch('한국어'), 'korean');
    expect(subtitleLanguageFamilyGlitch('한글 자막'), 'korean');
    expect(
      subtitleLanguageFamilyGlitch('Frieren.S02E05.ko.srt'),
      'korean',
    );
    expect(subtitleLanguageFamilyGlitch('Japanese'), 'japanese');
    expect(subtitleLanguageFamilyGlitch('tokyo'), '');
    expect(subtitleLanguageMatchesGlitch('한국어', 'Korean'), isTrue);
    expect(subtitleLanguageMatchesGlitch('English', '한국어'), isFalse);
  });

  test('Korean wins when no preference matches, preference wins otherwise', () {
    final tracks = [
      const SubtitleTrack('1', 'English', 'en'),
      const SubtitleTrack('2', '한국어', '한국어'),
      const SubtitleTrack('3', 'Japanese', 'ja'),
    ];
    expect(
      selectPreferredSubtitleTrackGlitch(
        tracks,
        preferredLanguage: 'English',
      )!.id,
      '1',
    );
    expect(
      selectPreferredSubtitleTrackGlitch(tracks, preferredLanguage: 'auto')!.id,
      '2',
    );
    expect(
      selectPreferredSubtitleTrackGlitch(
        tracks,
        preferredLanguage: 'Korean',
      )!.id,
      '2',
    );
    // Korean fallback beats an unrelated language even when the preferred one
    // is missing.
    expect(
      selectPreferredSubtitleTrackGlitch(
        tracks.where((t) => t.id != '1').toList(),
        preferredLanguage: 'English',
      )!.id,
      '2',
    );
  });

  test('forced/signs and SDH tracks lose to a full Korean track', () {
    final tracks = [
      const SubtitleTrack('1', '한국어 강제 자막', 'ko'),
      const SubtitleTrack('2', 'Korean SDH', 'ko'),
      const SubtitleTrack('3', '한국어', 'ko'),
    ];
    expect(
      selectPreferredSubtitleTrackGlitch(
        tracks,
        preferredLanguage: 'Korean',
      )!.id,
      '3',
    );
  });

  test('source subtitle selection ranks labels and filenames', () {
    final source = [
      vid.Track(file: 'https://x/ep.en.vtt', label: 'English'),
      vid.Track(file: 'https://x/ep.ko.srt', label: '사이트 자막'),
      vid.Track(file: 'https://x/ep.ja.srt', label: 'Japanese'),
    ];
    expect(
      selectPreferredSourceSubtitleGlitch(
        source,
        preferredLanguage: 'Korean',
      )!.file,
      'https://x/ep.ko.srt',
    );
    expect(
      selectPreferredSourceSubtitleGlitch(
        source,
        preferredLanguage: 'Japanese',
      )!.file,
      'https://x/ep.ja.srt',
    );
  });

  test('query parsing strips Korean subtitle tags but keeps the title', () {
    final parsed = parseSubtitleQueryGlitch(
      '[한글자막] 장송의 프리렌 2기 5화 한글 자막',
    );
    expect(parsed.title, '장송의 프리렌');
    expect(parsed.season, 2);
    expect(parsed.episode, 5);
    expect(parseSubtitleQueryGlitch('한국어 자막').title, '한국어 자막');
  });

  test('OpenSubtitles language variants map to Korean and rank first', () {
    expect(normalizeOpenSubtitlesLanguageGlitch('KOR'), 'ko');
    expect(normalizeOpenSubtitlesLanguageGlitch('ko-kr'), 'ko');
    expect(normalizeOpenSubtitlesLanguageGlitch('Korean'), 'ko');

    final files = parseOpenSubtitlesGlitch([
      {
        'IDSubtitleFile': '1',
        'SubFileName': 'ep.en.srt',
        'SubLanguageID': 'eng',
        'SubFormat': 'srt',
      },
      {
        'IDSubtitleFile': '2',
        'SubFileName': 'ep.sdh.ko.srt',
        'SubLanguageID': 'ko',
        'SubFormat': 'srt',
        'SubHearingImpaired': '1',
      },
      {
        'IDSubtitleFile': '3',
        'SubFileName': 'ep.ko.srt',
        'SubLanguageID': 'ko',
        'SubFormat': 'srt',
      },
    ]);
    expect(files.length, 3);
    expect(files[1].language, 'ko');
    expect(files[1].displayLang, '한국어');
    final ranked = rankKoreanSubtitleFilesGlitch(files);
    expect(ranked.first.id, '3');
    expect(ranked.last.id, '1');
    expect(isKoreanSubtitleFileGlitch(ranked.first), isTrue);
  });

  test('Anissia ranking puts the closest title first', () {
    const titles = [
      AnissiaTitleGlitch(
        animeNo: 1,
        subject: '다른 작품',
        originalSubject: '別の作品',
      ),
      AnissiaTitleGlitch(
        animeNo: 2,
        subject: '장송의 프리렌 2기',
        originalSubject: '葬送のフリーレン 第2期',
        captionCount: 2,
      ),
      AnissiaTitleGlitch(
        animeNo: 3,
        subject: '장송의 프리렌',
        originalSubject: '葬送のフリーレン',
        captionCount: 1,
      ),
    ];
    expect(
      rankAnissiaTitlesGlitch(titles, '장송의 프리렌').first.animeNo,
      3,
    );
    expect(
      rankAnissiaTitlesGlitch(titles, '장송의 프리렌 2기').first.animeNo,
      2,
    );
  });

  group('OpenSubtitles discovery fallback', () {
    late Future<Object?> Function(
      Uri uri, {
      String? method,
      Object? body,
      Map<String, String>? headers,
      Duration? timeout,
    })
    originalHttp;

    setUp(() {
      originalHttp = httpJsonGlitch;
    });

    tearDown(() {
      httpJsonGlitch = originalHttp;
    });

    test('retries with the original Korean title when English finds none', () async {
      final ref = OpenSubtitlesRefGlitch(
        animeNo: 3102,
        subject: '장송의 프리렌 2기',
        originalSubject: '葬送のフリーレン 第2期',
        season: 2,
        episode: 5,
      );
      final seen = <String>[];
      httpJsonGlitch =
          (
            Uri uri, {
            String? method,
            Object? body,
            Map<String, String>? headers,
            Duration? timeout,
          }) async {
            if (uri.host == 'graphql.anilist.co') {
              return {
                'data': {
                  'Page': {
                    'media': [
                      {
                        'id': 182255,
                        'idMal': 59978,
                        'title': {
                          'romaji': 'Sousou no Frieren 2nd Season',
                          'english': 'Frieren Season 2',
                          'native': '葬送のフリーレン 第2期',
                        },
                        'episodes': 10,
                        'seasonYear': 2026,
                        'format': 'TV',
                      },
                    ],
                  },
                },
              };
            }
            if (uri.host == 'rest.opensubtitles.org') {
              final decoded = Uri.decodeFull(uri.path);
              seen.add(decoded);
              if (decoded.contains('Frieren') && !decoded.contains('葬送')) {
                return <Object?>[];
              }
              if (decoded.contains('葬送のフリーレン 第2期')) {
                return [
                  {
                    'IDSubtitleFile': '777',
                    'SubFileName': 'Frieren.S02E05.ko.srt',
                    'SubLanguageID': 'ko',
                    'SubFormat': 'srt',
                  },
                ];
              }
            }
            return <Object?>[];
          };

      final files = await fetchSubtitleFilesGlitch(
        ref.encodeId(),
        settings: const XboxAiSettingsGlitch(),
      );
      expect(files, isNotNull);
      expect(files!.single.id, '777');
      expect(seen.length, 2);
    });
  });
}
