import 'package:mangayomi/models/video.dart' as vid;
import 'package:mangayomi/modules/anime/utils/audio_track_label.dart';
import 'package:media_kit/media_kit.dart';

/// Korean-first subtitle matching shared by the player mixins and the
/// subtitle lookup service.
///
/// Stream sources and embedded tracks label Korean in many ways: `ko`,
/// `kor`, `Korean`, `한국어`, `한글`, `국문`, sometimes only in the file
/// name (`episode.ko.srt`). The generic language matcher only knows ISO
/// codes/English names, so a track labelled `한국어` never matched the
/// `Korean` preference and the first (often Japanese) track won.

const _koreanTextMarkers = <String>['한국어', '한글', '한국', '국문', '조선말'];

const _languageAliases = <String, String>{
  'ko': 'korean',
  'kor': 'korean',
  'korean': 'korean',
  'korea': 'korean',
  'en': 'english',
  'eng': 'english',
  'english': 'english',
  'ja': 'japanese',
  'jp': 'japanese',
  'jpn': 'japanese',
  'japanese': 'japanese',
  'zh': 'chinese',
  'zho': 'chinese',
  'chi': 'chinese',
  'chs': 'chinese',
  'cht': 'chinese',
  'chinese': 'chinese',
  'mandarin': 'chinese',
  'cantonese': 'chinese',
  '영어': 'english',
  '영문': 'english',
  '일본어': 'japanese',
  '일어': 'japanese',
  '중국어': 'chinese',
  '중문': 'chinese',
  '中文': 'chinese',
  '日本語': 'japanese',
};

/// Canonical family for a language tag, track title, or filename fragment.
/// Returns an empty string when nothing recognizable is in [raw].
String subtitleLanguageFamilyGlitch(String? raw) {
  final text = (raw ?? '').trim().toLowerCase();
  if (text.isEmpty) return '';
  for (final marker in _koreanTextMarkers) {
    if (text.contains(marker)) return 'korean';
  }
  for (final entry in _languageAliases.entries) {
    final alias = entry.key;
    if (RegExp(r'[a-z]').hasMatch(alias)) {
      final pattern = RegExp(
        '(^|[^a-z])${RegExp.escape(alias)}([^a-z]|\$)',
      );
      if (pattern.hasMatch(text)) return entry.value;
    } else if (text.contains(alias)) {
      return entry.value;
    }
  }
  // Fall back to the shared ISO/English name matcher for other languages.
  if (audioTrackLanguagesMatch(text, 'English')) return 'english';
  return '';
}

bool subtitleLanguageMatchesGlitch(String? first, String? second) {
  final a = subtitleLanguageFamilyGlitch(first);
  final b = subtitleLanguageFamilyGlitch(second);
  if (a.isNotEmpty && b.isNotEmpty) return a == b;
  return audioTrackLanguagesMatch(first, second);
}

bool isKoreanSubtitleGlitch({String? language, String? title, String? file}) =>
    subtitleLanguageFamilyGlitch(
      [language, title, file].whereType<String>().join(' '),
    ) ==
    'korean';

/// Higher is better. A match for the user's preference wins, Korean is the
/// fallback (even when the preference is unavailable), and forced/sign/song
/// tracks lose so a full dialogue track is picked first.
int subtitleCandidateScoreGlitch({
  String? language,
  String? title,
  String? file,
  String? id,
  required String preferredLanguage,
}) {
  if (id == 'auto' || id == 'no') return -10000;
  final pref = preferredLanguage.trim();
  final prefActive =
      pref.isNotEmpty &&
      pref.toLowerCase() != 'auto' &&
      pref.toLowerCase() != 'all';
  var score = 0;
  if (prefActive) {
    if (subtitleLanguageMatchesGlitch(language, pref) ||
        subtitleLanguageMatchesGlitch(title, pref) ||
        subtitleLanguageMatchesGlitch(file, pref)) {
      score += 1000;
    }
  }
  if (isKoreanSubtitleGlitch(language: language, title: title, file: file)) {
    score += 500;
  }
  final text = [title, language, file]
      .whereType<String>()
      .join(' ')
      .toLowerCase();
  if (RegExp(r'\b(forced|signs?|songs?|s&s|karaoke|commentary)\b')
          .hasMatch(text) ||
      text.contains('강제')) {
    score -= 250;
  }
  if (RegExp(r'\b(sdh|cc|hearing impaired)\b').hasMatch(text) ||
      text.contains('청각')) {
    score -= 30;
  }
  return score;
}

int subtitleTrackScoreGlitch(
  SubtitleTrack track, {
  required String preferredLanguage,
}) => subtitleCandidateScoreGlitch(
  language: track.language,
  title: track.title,
  file: track.uri ? track.id : null,
  id: track.id,
  preferredLanguage: preferredLanguage,
);

int subtitleSourceTrackScoreGlitch(
  vid.Track track, {
  required String preferredLanguage,
}) => subtitleCandidateScoreGlitch(
  language: track.label,
  title: track.label,
  file: track.file,
  preferredLanguage: preferredLanguage,
);

SubtitleTrack? selectPreferredSubtitleTrackGlitch(
  List<SubtitleTrack> tracks, {
  required String preferredLanguage,
}) {
  SubtitleTrack? best;
  var bestScore = -1 << 30;
  for (final track in tracks) {
    if (track.id == 'auto' || track.id == 'no') continue;
    final score = subtitleTrackScoreGlitch(
      track,
      preferredLanguage: preferredLanguage,
    );
    if (score > bestScore) {
      bestScore = score;
      best = track;
    }
  }
  return best;
}

vid.Track? selectPreferredSourceSubtitleGlitch(
  List<vid.Track> tracks, {
  required String preferredLanguage,
}) {
  vid.Track? best;
  var bestScore = -1 << 30;
  for (final track in tracks) {
    final score = subtitleSourceTrackScoreGlitch(
      track,
      preferredLanguage: preferredLanguage,
    );
    if (score > bestScore) {
      bestScore = score;
      best = track;
    }
  }
  return best;
}
