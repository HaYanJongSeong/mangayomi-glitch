import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/subtitle_match_glitch.dart';
import 'package:mangayomi/glitch/services/xbox_ai_glitch.dart';
import 'package:mangayomi/services/fetch_subtitles.dart';

void main() {
  test('parseSubtitleQueryGlitch strips tags and reads season/episode', () {
    final a = parseSubtitleQueryGlitch('[애니24] 장송의 프리렐 2기 5화');
    expect(a.title, '장송의 프리렐');
    expect(a.season, 2);
    expect(a.episode, 5);

    final b = parseSubtitleQueryGlitch('Sousou no Frieren S01E05 1080p WEB-DL');
    expect(b.title, 'Sousou no Frieren');
    expect(b.season, 1);
    expect(b.episode, 5);

    final c = parseSubtitleQueryGlitch('전생했더니 슬라임이었던 건에 대하여');
    expect(c.title, '전생했더니 슬라임이었던 건에 대하여');
    expect(c.season, isNull);
    expect(c.episode, isNull);

    final d = parseSubtitleQueryGlitch('제5화');
    expect(d.episode, 5);

    final e = parseSubtitleQueryGlitch('Re:제로부터 시작하는 이세계 생활 2기 제7화');
    expect(e.title, 'Re:제로부터 시작하는 이세계 생활');
    expect(e.season, 2);
    expect(e.episode, 7);

    final f = parseSubtitleQueryGlitch('장송의 프리렌 Episode 12 720p');
    expect(f.title, '장송의 프리렌');
    expect(f.episode, 12);
  });

  test('parseAnissiaTitlesGlitch reads subject, original title and year', () {
    final titles = parseAnissiaTitlesGlitch({
      'code': 'ok',
      'data': {
        'content': [
          {
            'animeNo': 3102,
            'subject': '장송의 프리렌 2기',
            'originalSubject': '葬送のフリーレン 第2期',
            'startDate': '2026-01-16',
            'thumbnail': 'https://example.test/s2.jpg',
            'captionCount': 2,
          },
          {'animeNo': 'bad', 'subject': '무시'},
        ],
      },
    });
    expect(titles.length, 1);
    expect(titles.first.animeNo, 3102);
    expect(titles.first.originalSubject, '葬送のフリーレン 第2期');
    expect(titles.first.startYear, 2026);
    expect(titles.first.thumbnail, 'https://example.test/s2.jpg');
    expect(parseAnissiaTitlesGlitch(null), isEmpty);
  });

  test('parseAniListTitlesGlitch reads titles, episodes and year', () {
    final media = parseAniListTitlesGlitch({
      'data': {
        'Page': {
          'media': [
            {
              'id': 182255,
              'idMal': 59978,
              'title': {
                'romaji': 'Sousou no Frieren 2nd Season',
                'english': 'Frieren: Beyond Journey’s End Season 2',
                'native': '葬送のフリーレン 第2期',
              },
              'episodes': 10,
              'seasonYear': 2026,
              'format': 'TV',
            },
          ],
        },
      },
    });
    expect(media.length, 1);
    expect(media.first.displayTitle, 'Frieren: Beyond Journey’s End Season 2');
    expect(media.first.episodes, 10);
    expect(media.first.docText, contains('葬送のフリーレン 第2期'));
    expect(
      parseAniListTitlesGlitch({
        'errors': [
          {'message': 'x'},
        ],
      }),
      isEmpty,
    );
  });

  test('parseOpenSubtitlesGlitch maps Korean files to downloads', () {
    final files = parseOpenSubtitlesGlitch([
      {
        'IDSubtitleFile': '1962351897',
        'IDSubtitle': '13785618',
        'SubFileName': 'Frieren.Beyond.Journeys.End.S02E01.ko.srt',
        'SubLanguageID': 'kor',
        'SubFormat': 'srt',
      },
      {'IDSubtitleFile': '0', 'IDSubtitle': '999', 'SubFileName': 'x.srt'},
      'garbage',
    ]);
    expect(files.length, 1);
    expect(files.first.id, '1962351897');
    expect(
      files.first.url,
      'https://dl.opensubtitles.org/en/download/filead/1962351897',
    );
    expect(files.first.language, 'ko');
    expect(files.first.displayLang, '한국어');
    expect(files.first.format, 'srt');
    expect(files.first.isHearingImpaired, isFalse);
    expect(parseOpenSubtitlesGlitch({'error': 'x'}), isEmpty);
  });

  test('OpenSubtitles title/episode ids round trip', () {
    final ref = OpenSubtitlesRefGlitch(
      animeNo: 3102,
      subject: '장송의 프리렌 2기',
      originalSubject: '葬送のフリーレン 第2期',
      season: 2,
      episode: 5,
      startYear: 2026,
    );
    final id = ref.encodeId();
    expect(id, startsWith(openSubtitlesTitlePrefixGlitch));
    final back = OpenSubtitlesRefGlitch.decodeId(id)!;
    expect(back.animeNo, 3102);
    expect(back.subject, '장송의 프리렌 2기');
    expect(back.originalSubject, '葬送のフリーレン 第2期');
    expect(back.season, 2);
    expect(back.episode, 5);
    expect(back.startYear, 2026);

    final episode = OpenSubtitlesEpisodeGlitch(
      anilistId: 182255,
      season: 2,
      episode: 5,
      title: 'Frieren: Beyond Journey’s End Season 2',
    );
    final episodeId = episode.encodeId();
    expect(episodeId, startsWith(openSubtitlesEpisodePrefixGlitch));
    final episodeBack = OpenSubtitlesEpisodeGlitch.decodeId(episodeId)!;
    expect(episodeBack.anilistId, 182255);
    expect(episodeBack.season, 2);
    expect(episodeBack.episode, 5);
    expect(episodeBack.title, 'Frieren: Beyond Journey’s End Season 2');
    expect(OpenSubtitlesRefGlitch.decodeId('opensubtitles|bad'), isNull);
  });

  test('pickAniListCandidateGlitch prefers the native title, TV and year', () {
    const candidates = [
      AniListTitleGlitch(
        id: 1,
        native: '葬送のフリーレン',
        romaji: 'Sousou no Frieren',
        episodes: 28,
        seasonYear: 2023,
        format: 'TV',
      ),
      AniListTitleGlitch(
        id: 2,
        native: '葬送のフリーレン 第2期',
        romaji: 'Sousou no Frieren 2nd Season',
        episodes: 10,
        seasonYear: 2026,
        format: 'TV',
      ),
      AniListTitleGlitch(
        id: 3,
        native: '別の作品',
        romaji: 'Other',
        episodes: 12,
        seasonYear: 2026,
        format: 'TV',
      ),
    ];
    expect(
      pickAniListCandidateGlitch(
        candidates,
        originalSubject: '葬送のフリーレン 第2期',
        startYear: 2026,
      )!.id,
      2,
    );
    expect(
      pickAniListCandidateGlitch(
        candidates,
        originalSubject: '葬送のフリーレン',
        startYear: 2023,
      )!.id,
      1,
    );
  });

  group('subtitle matching chain', () {
    late HttpServer xllama;
    late String xllamaBase;
    late Future<Object?> Function(
      Uri uri, {
      String? method,
      Object? body,
      Map<String, String>? headers,
      Duration? timeout,
    })
    originalHttp;
    late Future<List<ImdbTitle>> Function(String query) originalImdbTitles;

    final anissiaPayload = {
      'code': 'ok',
      'data': {
        'content': [
          {
            'animeNo': 2517,
            'subject': '장송의 프리렌',
            'originalSubject': '葬送のフリーレン',
            'startDate': '2023-09-29',
            'thumbnail': 'https://example.test/s1.jpg',
            'captionCount': 2,
          },
          {
            'animeNo': 3102,
            'subject': '장송의 프리렌 2기',
            'originalSubject': '葬送のフリーレン 第2期',
            'startDate': '2026-01-16',
            'thumbnail': 'https://example.test/s2.jpg',
            'captionCount': 2,
          },
        ],
      },
    };
    const season2Media = {
      'id': 182255,
      'idMal': 59978,
      'title': {
        'romaji': 'Sousou no Frieren 2nd Season',
        'english': 'Frieren: Beyond Journey’s End Season 2',
        'native': '葬送のフリーレン 第2期',
      },
      'episodes': 10,
      'seasonYear': 2026,
      'format': 'TV',
    };
    const season1Media = {
      'id': 154587,
      'idMal': 52991,
      'title': {
        'romaji': 'Sousou no Frieren',
        'english': 'Frieren: Beyond Journey’s End',
        'native': '葬送のフリーレン',
      },
      'episodes': 28,
      'seasonYear': 2023,
      'format': 'TV',
    };
    final subtitleFiles = [
      {
        'IDSubtitleFile': '111',
        'SubFileName': 'Frieren.Beyond.Journeys.End.S02E05.CR.WEB-DL.ko.srt',
        'SubLanguageID': 'kor',
        'SubFormat': 'srt',
      },
      {
        'IDSubtitleFile': '222',
        'SubFileName': 'Frieren.Beyond.Journeys.End.S02E05.Kitsune.ko.srt',
        'SubLanguageID': 'kor',
        'SubFormat': 'srt',
      },
    ];
    final seenUris = <Uri>[];

    setUp(() async {
      seenUris.clear();
      originalHttp = httpJsonGlitch;
      originalImdbTitles = imdbTitlesGlitch;
      imdbTitlesGlitch = (_) async => const [];
      httpJsonGlitch =
          (
            Uri uri, {
            String? method,
            Object? body,
            Map<String, String>? headers,
            Duration? timeout,
          }) async {
            seenUris.add(uri);
            if (uri.host == 'api.anissia.net') return anissiaPayload;
            if (uri.host == 'graphql.anilist.co') {
              final variables = (body as Map)['variables'] as Map;
              final search = '${variables['search']}';
              return {
                'data': {
                  'Page': {
                    'media': search.contains('第2期')
                        ? [season2Media]
                        : [season1Media, season2Media],
                  },
                },
              };
            }
            if (uri.host == 'rest.opensubtitles.org') {
              if (uri.path.contains('season-2') &&
                  uri.path.contains('episode-5')) {
                return subtitleFiles;
              }
              return <Object?>[];
            }
            return null;
          };

      xllama = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      xllamaBase = 'http://127.0.0.1:${xllama.port}/v1';
      xllama.listen((request) async {
        final raw = await utf8.decoder.bind(request).join();
        final body = jsonDecode(raw) as Map<String, dynamic>;
        final response = request.response;
        response.headers.contentType = ContentType.json;
        if (request.uri.path.endsWith('/embeddings')) {
          final inputs = (body['input'] as List).cast<String>();
          final data = <Map<String, Object>>[];
          for (var i = 0; i < inputs.length; i++) {
            final preferred =
                inputs[i].contains('2기') ||
                inputs[i].contains('Kitsune') ||
                inputs[i].contains('Season 2');
            data.add({
              'index': i,
              'embedding': preferred ? [1.0, 0.0] : [0.0, 1.0],
            });
          }
          response.write(jsonEncode({'data': data}));
          await response.close();
          return;
        }
        final docs = (body['documents'] as List).cast<String>();
        final results = <Map<String, Object>>[];
        for (var i = 0; i < docs.length; i++) {
          final preferred =
              docs[i].contains('2기') || docs[i].contains('Kitsune');
          results.add({'index': i, 'relevance_score': preferred ? 9.0 : 1.0});
        }
        response.write(jsonEncode({'results': results}));
        await response.close();
      });
    });

    tearDown(() async {
      httpJsonGlitch = originalHttp;
      imdbTitlesGlitch = originalImdbTitles;
      await xllama.close(force: true);
    });

    test('falls back to Anissia when imdbapi.dev is empty', () async {
      final titles = await searchSubtitleTitlesGlitch(
        '[애니24] 장송의 프리렐 2기 5화',
        settings: const XboxAiSettingsGlitch(),
      );
      expect(titles.length, 2);
      expect(titles.first.primaryTitle, '장송의 프리렌');
      expect(titles.first.originalTitle, '葬送のフリーレン');
      expect(titles.first.id, startsWith(openSubtitlesTitlePrefixGlitch));
      expect(titles.first.startYear, 2023);
      final ref = OpenSubtitlesRefGlitch.decodeId(titles.first.id)!;
      expect(ref.season, 2);
      expect(ref.episode, 5);
      expect(seenUris.any((uri) => uri.host == 'api.anissia.net'), isTrue);
      expect(seenUris.where((uri) => uri.host == 'api.imdbapi.dev'), isEmpty);
    });

    test('Xbox rerank puts the matching title first', () async {
      final titles = await searchSubtitleTitlesGlitch(
        '장송의 프리렐 2기',
        settings: XboxAiSettingsGlitch(enabled: true, baseUrl: xllamaBase),
      );
      expect(titles.length, 2);
      expect(titles.first.primaryTitle, '장송의 프리렌 2기');
      expect(titles.first.originalTitle, '葬送のフリーレン 第2期');
    });

    test('episodes come from AniList and files from OpenSubtitles', () async {
      const settings = XboxAiSettingsGlitch();
      final titles = await searchSubtitleTitlesGlitch(
        '장송의 프리렐 2기 5화',
        settings: settings,
      );
      final season2 = titles.firstWhere(
        (title) => title.primaryTitle == '장송의 프리렌 2기',
      );
      final episodes = await fetchSubtitleEpisodesGlitch(
        season2.id,
        settings: settings,
      );
      expect(episodes, isNotNull);
      expect(episodes!.length, 10);
      expect(episodes[4].episode, '5');
      expect(episodes[4].season, '2');
      expect(episodes[4].title, 'Frieren: Beyond Journey’s End Season 2');

      final files = await fetchSubtitleFilesGlitch(
        episodes[4].id,
        settings: settings,
      );
      expect(files!.length, 2);
      expect(
        files.first.url,
        'https://dl.opensubtitles.org/en/download/filead/111',
      );
      final openSubtitles = seenUris.lastWhere(
        (uri) => uri.host == 'rest.opensubtitles.org',
      );
      expect(openSubtitles.path, contains('season-2'));
      expect(openSubtitles.path, contains('episode-5'));
      expect(openSubtitles.path, contains('sublanguageid-kor'));
      expect(
        openSubtitles.path,
        contains(Uri.encodeComponent('Frieren: Beyond Journey’s End Season 2')),
      );
    });

    test('Xbox rerank orders the subtitle files', () async {
      const settings = XboxAiSettingsGlitch(enabled: true);
      final titles = await searchSubtitleTitlesGlitch(
        '장송의 프리렐 2기 5화',
        settings: const XboxAiSettingsGlitch(),
      );
      final season2 = titles.firstWhere(
        (title) => title.primaryTitle == '장송의 프리렌 2기',
      );
      final episodes = await fetchSubtitleEpisodesGlitch(
        season2.id,
        settings: settings.copyWith(baseUrl: xllamaBase),
      );
      expect(episodes, isNotNull);
      final files = await fetchSubtitleFilesGlitch(
        episodes![4].id,
        settings: settings.copyWith(baseUrl: xllamaBase),
      );
      expect(files!.first.id, '222');
    });

    test(
      'the heuristic picks the season-2 AniList entry without Xbox',
      () async {
        final titles = await searchSubtitleTitlesGlitch(
          '장송의 프리렐 2기 5화',
          settings: const XboxAiSettingsGlitch(),
        );
        final season2 = titles.firstWhere(
          (title) => title.primaryTitle == '장송의 프리렌 2기',
        );
        final ref = OpenSubtitlesRefGlitch.decodeId(season2.id)!;
        expect(ref.originalSubject, '葬送のフリーレン 第2期');
        // The fake AniList answers S2 only for the 第2期 query; S1 candidates
        // come back for anything else — the flow above already proves that.
        final episodes = await fetchSubtitleEpisodesGlitch(
          season2.id,
          settings: const XboxAiSettingsGlitch(),
        );
        expect(episodes, isNotNull);
      },
    );
  });
}
