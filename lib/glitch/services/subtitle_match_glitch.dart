import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mangayomi/glitch/services/subtitle_preference_glitch.dart';
import 'package:mangayomi/glitch/services/xbox_ai_glitch.dart';
import 'package:mangayomi/services/fetch_subtitles.dart';
import 'package:mangayomi/utils/log/logger.dart';

/// External subtitle matching with the Xbox local AI (xllama) reranker.
///
/// The subtitle search dialog (anime player › subtitles › search subtitles)
/// used to depend on `api.imdbapi.dev` for titles/episodes and on the Wyzie
/// worker for subtitle files. When those answer nothing, the query falls
/// back to the Anissia Korean anime catalogue (Korean title -> original
/// title) -> AniList (romaji/english title, episode count) -> OpenSubtitles
/// legacy REST (Korean subtitle files), and the candidate lists are
/// re-ranked by similarity to what the user actually typed (Korean title
/// variants and release-tag-polluted names included).

const openSubtitlesTitlePrefixGlitch = 'opensubtitles|';
const openSubtitlesEpisodePrefixGlitch = 'opensubtitles-ep|';

const _openSubtitlesSearchBase = 'https://rest.opensubtitles.org/search';
const _openSubtitlesDownloadBase =
    'https://dl.opensubtitles.org/en/download/filead/';
const _anissiaListBase = 'https://api.anissia.net/anime/list/0';
const _anilistGraphql = 'https://graphql.anilist.co';
const _openSubtitlesUserAgent = 'TemporaryUserAgent';

class SubtitleQueryGlitch {
  const SubtitleQueryGlitch({required this.title, this.season, this.episode});

  final String title;
  final int? season;
  final int? episode;
}

/// Splits a (often polluted) title/chapter string into a clean search title
/// and, when present, a season and an episode number:
/// `[애니24] 장송의 프리렐 2기 5화` -> title `장송의 프리렐`, season 2, episode 5;
/// `Sousou no Frieren S01E05 1080p` -> title, season 1, episode 5.
SubtitleQueryGlitch parseSubtitleQueryGlitch(String raw) {
  var text = raw.trim();
  text = text.replaceAll(RegExp(r'\[[^\]]*\]|【[^】]*】|〔[^〕]*〕'), ' ');

  int? season;
  int? episode;
  String take(RegExp pattern, int group) {
    final match = pattern.firstMatch(text);
    if (match == null) return '';
    text = text.replaceRange(match.start, match.end, ' ');
    return match.group(group) ?? '';
  }

  final sxe = RegExp(
    r'\bS(\d{1,2})\s*[.\-_ ]?\s*E(\d{1,3})\b',
    caseSensitive: false,
  ).firstMatch(text);
  if (sxe != null) {
    season = int.tryParse(sxe.group(1) ?? '');
    episode = int.tryParse(sxe.group(2) ?? '');
    text = text.replaceRange(sxe.start, sxe.end, ' ');
  }
  if (season == null) {
    final k = take(RegExp(r'(?:제\s*)?(\d{1,2})\s*기(?![\w가-힣])'), 1);
    if (k.isNotEmpty) season = int.tryParse(k);
  }
  if (episode == null) {
    final k = take(RegExp(r'(?:제\s*)?(\d{1,3}(?:\.\d+)?)\s*(?:화|회)'), 1);
    if (k.isNotEmpty) episode = double.tryParse(k)?.floor();
  }
  if (episode == null) {
    final k = take(
      RegExp(r'\b(?:episode|ep|e)\s*\.?\s*(\d{1,3})\b', caseSensitive: false),
      1,
    );
    if (k.isNotEmpty) episode = int.tryParse(k);
  }
  if (season == null) {
    final k = take(
      RegExp(r'\b(?:season|s)\s*\.?\s*(\d{1,2})\b', caseSensitive: false),
      1,
    );
    if (k.isNotEmpty) season = int.tryParse(k);
  }

  text = text
      .replaceAll(
        RegExp(
          r'\b(?:1080p|720p|2160p|480p|1080i|WEB[- ]?DL|WEBRip|WEB|BluRay|BDRip|BD|HDR|DV|H\.?264|H\.?265|x264|x265|HEVC|AVC|AAC|DDP?\d*(?:\.\d+)?|FLAC|10bit|8bit|완결|최신|자막|annex|batch)\b',
          caseSensitive: false,
        ),
        ' ',
      )
      .replaceAll('_', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'^[\-–—:·|/]+|[\-–—:·|/]+$'), '')
      .trim();
  if (text.isEmpty) text = raw.trim();
  text = text
      .replaceAll(RegExp(r'(?:^|\s)(?:한글|한국어)(?:자막)?(?=\s|$)'), ' ')
      .replaceAll(RegExp(r'(?:^|\s)자막(?=\s|$)'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (text.isEmpty) text = raw.trim();
  return SubtitleQueryGlitch(title: text, season: season, episode: episode);
}

String _normalizeTextGlitch(String input) =>
    input.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true), '');

class AnissiaTitleGlitch {
  const AnissiaTitleGlitch({
    required this.animeNo,
    required this.subject,
    required this.originalSubject,
    this.startDate,
    this.thumbnail,
    this.captionCount = 0,
  });

  final int animeNo;
  final String subject;
  final String originalSubject;
  final String? startDate;
  final String? thumbnail;
  final int captionCount;

  int? get startYear {
    final match = RegExp(r'^(\d{4})').firstMatch(startDate ?? '');
    return match == null ? null : int.tryParse(match.group(1)!);
  }
}

List<AnissiaTitleGlitch> parseAnissiaTitlesGlitch(Object? json) {
  if (json is! Map) return const [];
  final data = json['data'];
  if (data is! Map) return const [];
  final content = data['content'];
  if (content is! List) return const [];
  final out = <AnissiaTitleGlitch>[];
  for (final raw in content) {
    if (raw is! Map) continue;
    final animeNo = raw['animeNo'];
    final subject = '${raw['subject'] ?? ''}'.trim();
    final original = '${raw['originalSubject'] ?? subject}'.trim();
    if (animeNo is! num || subject.isEmpty) continue;
    out.add(
      AnissiaTitleGlitch(
        animeNo: animeNo.toInt(),
        subject: subject,
        originalSubject: original.isEmpty ? subject : original,
        startDate: raw['startDate']?.toString(),
        thumbnail: raw['thumbnail']?.toString(),
        captionCount: raw['captionCount'] is num
            ? (raw['captionCount'] as num).toInt()
            : 0,
      ),
    );
  }
  return out;
}

class AniListTitleGlitch {
  const AniListTitleGlitch({
    required this.id,
    this.idMal,
    this.romaji,
    this.english,
    this.native,
    this.episodes,
    this.seasonYear,
    this.format,
  });

  final int id;
  final int? idMal;
  final String? romaji;
  final String? english;
  final String? native;
  final int? episodes;
  final int? seasonYear;
  final String? format;

  String get displayTitle {
    for (final value in [english, romaji, native]) {
      if (value != null && value.trim().isNotEmpty) return value.trim();
    }
    return 'AniList #$id';
  }

  String get docText {
    final parts = [
      english,
      romaji,
      native,
      format,
      seasonYear?.toString(),
    ].whereType<String>().where((s) => s.trim().isNotEmpty);
    return parts.join(' ');
  }
}

List<AniListTitleGlitch> parseAniListTitlesGlitch(Object? json) {
  if (json is! Map) return const [];
  final errors = json['errors'];
  if (errors is List && errors.isNotEmpty) return const [];
  final data = json['data'];
  if (data is! Map) return const [];
  final page = data['Page'];
  if (page is! Map) return const [];
  final media = page['media'];
  if (media is! List) return const [];
  final out = <AniListTitleGlitch>[];
  for (final raw in media) {
    if (raw is! Map) continue;
    final id = raw['id'];
    if (id is! num) continue;
    final title = raw['title'];
    String? text(Object? value) {
      if (value is String && value.trim().isNotEmpty) return value.trim();
      return null;
    }

    out.add(
      AniListTitleGlitch(
        id: id.toInt(),
        idMal: raw['idMal'] is num ? (raw['idMal'] as num).toInt() : null,
        romaji: title is Map ? text(title['romaji']) : null,
        english: title is Map ? text(title['english']) : null,
        native: title is Map ? text(title['native']) : null,
        episodes: raw['episodes'] is num
            ? (raw['episodes'] as num).toInt()
            : null,
        seasonYear: raw['seasonYear'] is num
            ? (raw['seasonYear'] as num).toInt()
            : null,
        format: text(raw['format']),
      ),
    );
  }
  return out;
}

/// Without the rerank model: the candidate whose native title is the
/// Anissia original title (then a TV format, then the closest year) wins.
AniListTitleGlitch? pickAniListCandidateGlitch(
  List<AniListTitleGlitch> candidates, {
  required String originalSubject,
  int? startYear,
}) {
  if (candidates.isEmpty) return null;
  final target = _normalizeTextGlitch(originalSubject);
  var best = candidates.first;
  var bestScore = -1 << 30;
  for (final candidate in candidates) {
    var score = 0;
    if (_normalizeTextGlitch(candidate.native ?? '') == target) score += 8;
    if (_normalizeTextGlitch(candidate.romaji ?? '') == target) score += 4;
    final format = (candidate.format ?? '').toUpperCase();
    if (format == 'TV') score += 3;
    if (format == 'TV_SHORT' || format == 'OVA' || format == 'ONA') score += 1;
    if (candidate.episodes != null && candidate.episodes! > 0) score += 2;
    final year = candidate.seasonYear;
    if (startYear != null && year != null) {
      final diff = (year - startYear).abs();
      if (diff == 0) score += 3;
      if (diff == 1) score += 1;
      if (diff > 2) score -= 2;
    }
    if (score > bestScore) {
      bestScore = score;
      best = candidate;
    }
  }
  return best;
}

String normalizeOpenSubtitlesLanguageGlitch(String raw) {
  final value = raw.trim().toLowerCase();
  if (value.isEmpty) return '';
  if (value == 'kor' ||
      value == 'ko' ||
      value.startsWith('ko-') ||
      value.startsWith('ko_') ||
      value == 'korean' ||
      value == '한국어' ||
      value == '한글') {
    return 'ko';
  }
  if (value == 'eng' || value == 'en' || value.startsWith('en-')) return 'en';
  if (value == 'jpn' || value == 'ja' || value == 'japanese') return 'ja';
  if (value == 'chi' || value == 'zho' || value == 'zh' || value == 'chinese') {
    return 'zh';
  }
  return value;
}

bool isKoreanSubtitleFileGlitch(ImdbSubtitle file) =>
    normalizeOpenSubtitlesLanguageGlitch(file.language ?? '') == 'ko' ||
    normalizeOpenSubtitlesLanguageGlitch(file.displayLang ?? '') == 'ko' ||
    subtitleLanguageFamilyGlitch(
          [file.language, file.displayLang, file.name]
              .whereType<String>()
              .join(' '),
        ) ==
        'korean';

/// Keeps Korean files first, then prefers full tracks over hearing-impaired
/// or forced ones while preserving the original order inside a tier.
List<ImdbSubtitle> rankKoreanSubtitleFilesGlitch(List<ImdbSubtitle> files) {
  int score(ImdbSubtitle file) {
    var value = 0;
    if (isKoreanSubtitleFileGlitch(file)) value += 500;
    final name = (file.name ?? '').toLowerCase();
    if (file.isHearingImpaired || RegExp(r'\b(sdh|cc)\b').hasMatch(name)) {
      value -= 30;
    }
    if (RegExp(r'\b(forced|signs?|songs?)\b').hasMatch(name)) value -= 50;
    return value;
  }

  final indexed = files.indexed.toList();
  indexed.sort((a, b) {
    final byScore = score(b.$2).compareTo(score(a.$2));
    return byScore != 0 ? byScore : a.$1.compareTo(b.$1);
  });
  return [for (final entry in indexed) entry.$2];
}

List<AnissiaTitleGlitch> rankAnissiaTitlesGlitch(
  List<AnissiaTitleGlitch> titles,
  String query,
) {
  final target = _normalizeTextGlitch(query);
  if (target.isEmpty || titles.length < 2) return titles;
  int score(AnissiaTitleGlitch title) {
    final subject = _normalizeTextGlitch(title.subject);
    final original = _normalizeTextGlitch(title.originalSubject);
    var value = 0;
    if (subject == target || original == target) value += 100;
    if (subject.isNotEmpty && (subject.contains(target) || target.contains(subject))) value += 60;
    if (original.isNotEmpty && (original.contains(target) || target.contains(original))) value += 40;
    if (subject.isNotEmpty && (subject.startsWith(target) || target.startsWith(subject))) value += 20;
    if ((title.captionCount) > 0) value += 1;
    return value;
  }

  final indexed = titles.asMap().entries.toList();
  indexed.sort((a, b) {
    final byScore = score(b.value).compareTo(score(a.value));
    return byScore != 0 ? byScore : a.key.compareTo(b.key);
  });
  return [for (final entry in indexed) entry.value];
}

List<ImdbSubtitle> parseOpenSubtitlesGlitch(Object? json) {
  if (json is! List) return const [];
  final out = <ImdbSubtitle>[];
  for (final raw in json) {
    if (raw is! Map) continue;
    final fileId = '${raw['IDSubtitleFile'] ?? ''}'.trim();
    final subtitleId = '${raw['IDSubtitle'] ?? ''}'.trim();
    final id = fileId.isNotEmpty ? fileId : subtitleId;
    if (id.isEmpty || id == '0') continue;
    final lang = normalizeOpenSubtitlesLanguageGlitch(
      '${raw['SubLanguageID'] ?? ''}',
    );
    final format = '${raw['SubFormat'] ?? ''}'.toLowerCase();
    final name = '${raw['SubFileName'] ?? raw['MovieReleaseName'] ?? ''}'
        .trim();
    final korean =
        lang == 'ko' ||
        subtitleLanguageFamilyGlitch(name) == 'korean';
    out.add(
      ImdbSubtitle(
        id: id,
        url: '$_openSubtitlesDownloadBase$id',
        format: format.isEmpty ? null : format,
        displayLang: korean ? '한국어' : lang,
        language: korean ? 'ko' : lang,
        name: name.isEmpty ? raw['MovieReleaseName']?.toString() : name,
        isHearingImpaired:
            '${raw['SubHearingImpaired'] ?? ''}' == '1' ||
            '${raw['SubHearingImpaired'] ?? ''}' == 'true',
      ),
    );
  }
  return out;
}

class OpenSubtitlesRefGlitch {
  const OpenSubtitlesRefGlitch({
    required this.animeNo,
    required this.subject,
    required this.originalSubject,
    this.season,
    this.episode,
    this.startYear,
  });

  final int animeNo;
  final String subject;
  final String originalSubject;
  final int? season;
  final int? episode;
  final int? startYear;

  String encodeId() {
    final payload = base64Url.encode(
      utf8.encode(
        jsonEncode({
          's': subject,
          'o': originalSubject,
          if (startYear != null) 'y': startYear,
        }),
      ),
    );
    return '$openSubtitlesTitlePrefixGlitch$animeNo|'
        '${season ?? ''}|${episode ?? ''}|$payload';
  }

  static OpenSubtitlesRefGlitch? decodeId(String id) {
    if (!id.startsWith(openSubtitlesTitlePrefixGlitch)) return null;
    final parts = id
        .substring(openSubtitlesTitlePrefixGlitch.length)
        .split('|');
    if (parts.length < 4) return null;
    final animeNo = int.tryParse(parts[0]);
    if (animeNo == null) return null;
    try {
      var payload = parts[3];
      while (payload.length % 4 != 0) {
        payload += '=';
      }
      final json = jsonDecode(utf8.decode(base64Url.decode(payload)));
      if (json is! Map) return null;
      return OpenSubtitlesRefGlitch(
        animeNo: animeNo,
        subject: '${json['s'] ?? ''}',
        originalSubject: '${json['o'] ?? json['s'] ?? ''}',
        season: int.tryParse(parts[1]),
        episode: int.tryParse(parts[2]),
        startYear: json['y'] is num ? (json['y'] as num).toInt() : null,
      );
    } catch (_) {
      return null;
    }
  }
}

class OpenSubtitlesEpisodeGlitch {
  const OpenSubtitlesEpisodeGlitch({
    required this.anilistId,
    required this.season,
    required this.episode,
    required this.title,
  });

  final int anilistId;
  final int season;
  final int episode;
  final String title;

  String encodeId() {
    final payload = base64Url.encode(utf8.encode(title));
    return '$openSubtitlesEpisodePrefixGlitch$anilistId|$season|$episode|$payload';
  }

  static OpenSubtitlesEpisodeGlitch? decodeId(String id) {
    if (!id.startsWith(openSubtitlesEpisodePrefixGlitch)) return null;
    final parts = id
        .substring(openSubtitlesEpisodePrefixGlitch.length)
        .split('|');
    if (parts.length < 4) return null;
    final anilistId = int.tryParse(parts[0]);
    final season = int.tryParse(parts[1]);
    final episode = int.tryParse(parts[2]);
    if (anilistId == null || season == null || episode == null) return null;
    try {
      var payload = parts[3];
      while (payload.length % 4 != 0) {
        payload += '=';
      }
      return OpenSubtitlesEpisodeGlitch(
        anilistId: anilistId,
        season: season,
        episode: episode,
        title: utf8.decode(base64Url.decode(payload)),
      );
    } catch (_) {
      return null;
    }
  }
}

typedef HttpJsonGlitch = Future<Object?> Function(
  Uri uri, {
  String? method,
  Object? body,
  Map<String, String>? headers,
  Duration? timeout,
});

/// Test seam: the tests swap this for canned Anissia / AniList /
/// OpenSubtitles answers instead of hitting the network.
@visibleForTesting
HttpJsonGlitch httpJsonGlitch = _httpJsonGlitch;

/// Test seams for the original imdbapi.dev lookups.
@visibleForTesting
Future<List<ImdbTitle>> Function(String query) imdbTitlesGlitch =
    fetchImdbTitles;
@visibleForTesting
Future<List<ImdbEpisode>?> Function(String imdbId) imdbEpisodesGlitch =
    fetchImdbEpisodes;
@visibleForTesting
Future<List<ImdbSubtitle>?> Function(String imdbId) imdbSubtitlesGlitch =
    fetchImdbSubtitles;

Future<Object?> _httpJsonGlitch(
  Uri uri, {
  String? method,
  Object? body,
  Map<String, String>? headers,
  Duration? timeout,
}) async {
  final wait = timeout ?? const Duration(seconds: 20);
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final request = switch (method) {
      'POST' => await client.postUrl(uri).timeout(wait),
      _ => await client.getUrl(uri).timeout(wait),
    };
    request.headers.set(HttpHeaders.userAgentHeader, 'Mangayomi-Glitch');
    (headers ?? const {}).forEach(request.headers.set);
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close().timeout(wait);
    final text = await response.transform(utf8.decoder).join().timeout(wait);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('HTTP ${response.statusCode}', uri: uri);
    }
    if (text.trim().isEmpty) return null;
    return jsonDecode(text);
  } finally {
    client.close(force: true);
  }
}

Future<List<AnissiaTitleGlitch>> searchAnissiaTitlesGlitch(String query) async {
  final uri = Uri.parse(_anissiaListBase)
      .replace(queryParameters: {'q': query});
  final json = await httpJsonGlitch(uri);
  return parseAnissiaTitlesGlitch(json);
}

const _anilistSearchQueryGlitch = '''
query (\$search: String) {
  Page(perPage: 6) {
    media(search: \$search, type: ANIME) {
      id
      idMal
      title { romaji english native }
      episodes
      seasonYear
      format
    }
  }
}''';

Future<List<AniListTitleGlitch>> searchAniListTitlesGlitch(String query) async {
  final json = await httpJsonGlitch(
    Uri.parse(_anilistGraphql),
    method: 'POST',
    body: {
      'query': _anilistSearchQueryGlitch,
      'variables': {'search': query},
    },
  );
  return parseAniListTitlesGlitch(json);
}

Future<List<ImdbSubtitle>> searchOpenSubtitlesGlitch({
  required String query,
  int? season,
  int? episode,
}) async {
  final parts = <String>[
    'query-${Uri.encodeComponent(query)}',
    if (season != null && season > 0) 'season-$season',
    if (episode != null && episode > 0) 'episode-$episode',
    'sublanguageid-kor',
  ];
  final json = await httpJsonGlitch(
    Uri.parse('$_openSubtitlesSearchBase/${parts.join('/')}'),
    headers: {
      HttpHeaders.userAgentHeader: _openSubtitlesUserAgent,
      HttpHeaders.acceptHeader: 'application/json',
    },
  );
  return parseOpenSubtitlesGlitch(json);
}

String _imdbTitleDocGlitch(ImdbTitle title) => [
  title.primaryTitle,
  if (title.originalTitle != null) title.originalTitle!,
  if (title.startYear != null) '${title.startYear}',
].join(' ');

ImdbTitle _imdbTitleFromAnissiaGlitch(
  AnissiaTitleGlitch title,
  SubtitleQueryGlitch parts,
) {
  final ref = OpenSubtitlesRefGlitch(
    animeNo: title.animeNo,
    subject: title.subject,
    originalSubject: title.originalSubject,
    season: parts.season,
    episode: parts.episode,
    startYear: title.startYear,
  );
  return ImdbTitle(
    id: ref.encodeId(),
    type: 'series',
    primaryTitle: title.subject,
    originalTitle: title.originalSubject,
    primaryImage: title.thumbnail,
    startYear: title.startYear,
  );
}

Future<List<ImdbTitle>> searchSubtitleTitlesGlitch(
  String rawQuery, {
  XboxAiSettingsGlitch? settings,
}) async {
  final query = rawQuery.trim();
  if (query.isEmpty) return const [];
  settings ??= await readXboxAiSettingsGlitch();

  List<ImdbTitle> titles = const [];
  try {
    titles = await imdbTitlesGlitch(query);
  } catch (error) {
    AppLogger.log(
      'Subtitle titles (imdbapi) failed: $error',
      logLevel: LogLevel.warning,
    );
  }
  if (titles.isNotEmpty) {
    final order = await xboxRankTextsGlitch(settings, query, [
      for (final title in titles) _imdbTitleDocGlitch(title),
    ]);
    if (order != null) titles = [for (final i in order) titles[i]];
    return titles;
  }

  // imdbapi.dev is unreachable (its API host stopped resolving): fall back to
  // the Anissia Korean anime catalogue and OpenSubtitles.
  final parts = parseSubtitleQueryGlitch(query);
  List<AnissiaTitleGlitch> anissia;
  try {
    anissia = await searchAnissiaTitlesGlitch(parts.title);
    if (anissia.isEmpty && parts.title != query) {
      // The catalogue often matches the raw string better than a cleaned
      // title (or the other way round for bracketed release names).
      anissia = await searchAnissiaTitlesGlitch(query);
    }
  } catch (error) {
    AppLogger.log(
      'Subtitle titles (anissia) failed: $error',
      logLevel: LogLevel.warning,
    );
    return const [];
  }
  if (anissia.isEmpty) return const [];
  final order = await xboxRankTextsGlitch(settings, query, [
    for (final title in anissia) '${title.subject} ${title.originalSubject}',
  ]);
  final ranked = order == null
      ? rankAnissiaTitlesGlitch(anissia, parts.title)
      : [for (final i in order) anissia[i]];
  return [
    for (final title in ranked.take(8))
      _imdbTitleFromAnissiaGlitch(title, parts),
  ];
}

Future<AniListTitleGlitch?> _resolveAniListGlitch(
  OpenSubtitlesRefGlitch ref,
  XboxAiSettingsGlitch settings,
) async {
  List<AniListTitleGlitch> candidates;
  try {
    candidates = await searchAniListTitlesGlitch(ref.originalSubject);
  } catch (error) {
    AppLogger.log(
      'Subtitle matching (anilist) failed: $error',
      logLevel: LogLevel.warning,
    );
    return null;
  }
  if (candidates.isEmpty) return null;
  final order = await xboxRankTextsGlitch(
    settings,
    '${ref.subject} ${ref.originalSubject}',
    [for (final c in candidates) c.docText],
  );
  if (order != null) return candidates[order.first];
  return pickAniListCandidateGlitch(
    candidates,
    originalSubject: ref.originalSubject,
    startYear: ref.startYear,
  );
}

Future<List<ImdbEpisode>?> fetchSubtitleEpisodesGlitch(
  String titleId, {
  XboxAiSettingsGlitch? settings,
}) async {
  if (!titleId.startsWith(openSubtitlesTitlePrefixGlitch)) {
    return imdbEpisodesGlitch(titleId);
  }
  final ref = OpenSubtitlesRefGlitch.decodeId(titleId);
  if (ref == null) return null;
  settings ??= await readXboxAiSettingsGlitch();
  final pick = await _resolveAniListGlitch(ref, settings);
  final count = pick?.episodes ?? 0;
  if (pick == null || count <= 0) return null;
  final season = ref.season ?? 1;
  return [
    for (var episode = 1; episode <= count; episode++)
      ImdbEpisode(
        id: OpenSubtitlesEpisodeGlitch(
          anilistId: pick.id,
          season: season,
          episode: episode,
          title: pick.displayTitle,
        ).encodeId(),
        title: pick.displayTitle,
        season: '$season',
        episode: '$episode',
      ),
  ];
}

Future<List<ImdbSubtitle>?> _subtitlesForGlitch(
  XboxAiSettingsGlitch settings, {
  required String query,
  required String rerankQuery,
  int? season,
  int? episode,
  List<String> extraQueries = const [],
}) async {
  final queries = <String>[
    query,
    ...extraQueries.where((q) => q.trim().isNotEmpty && q.trim() != query.trim()),
  ];
  List<ImdbSubtitle> files = const [];
  Object? lastError;
  for (final attempt in queries) {
    try {
      files = await searchOpenSubtitlesGlitch(
        query: attempt,
        season: season,
        episode: episode,
      );
      lastError = null;
      if (files.isNotEmpty) break;
    } catch (error) {
      lastError = error;
      files = const [];
    }
  }
  if (lastError != null && files.isEmpty) {
    AppLogger.log(
      'Subtitle files (opensubtitles) failed: $lastError',
      logLevel: LogLevel.warning,
    );
    return null;
  }
  if (files.isEmpty) return files;
  files = rankKoreanSubtitleFilesGlitch(files);
  final order = await xboxRankTextsGlitch(settings, rerankQuery, [
    for (final file in files)
      [
        file.name ?? '',
        file.displayLang ?? '',
        if (file.isHearingImpaired) 'SDH',
      ].join(' '),
  ]);
  if (order != null) files = [for (final i in order) files[i]];
  return files;
}

Future<List<ImdbSubtitle>?> fetchSubtitleFilesGlitch(
  String id, {
  XboxAiSettingsGlitch? settings,
}) async {
  if (!id.startsWith('opensubtitles')) return imdbSubtitlesGlitch(id);
  settings ??= await readXboxAiSettingsGlitch();

  final episodeRef = OpenSubtitlesEpisodeGlitch.decodeId(id);
  if (episodeRef != null) {
    return _subtitlesForGlitch(
      settings,
      query: episodeRef.title,
      rerankQuery:
          '${episodeRef.title} S${episodeRef.season}E${episodeRef.episode}',
      season: episodeRef.season,
      episode: episodeRef.episode,
    );
  }

  final ref = OpenSubtitlesRefGlitch.decodeId(id);
  if (ref == null) return null;
  final pick = await _resolveAniListGlitch(ref, settings);
  final query = pick?.displayTitle ?? ref.originalSubject;
  final extraQueries = <String>[
    if (ref.originalSubject.trim() != query.trim()) ref.originalSubject,
    if (ref.subject.trim() != query.trim()) ref.subject,
  ];
  return _subtitlesForGlitch(
    settings,
    query: query,
    rerankQuery:
        '${ref.subject} ${ref.originalSubject} '
                '${ref.season != null ? '${ref.season}기 ' : ''}'
                '${ref.episode != null ? '${ref.episode}화' : ''}'
            .trim(),
    season: ref.season,
    episode: ref.episode,
    extraQueries: extraQueries,
  );
}
