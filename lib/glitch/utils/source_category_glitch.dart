import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';

/// GLITCH: the four source-screen categories the user asked for.
///
/// Sources are classified from the bundled asset written from the current
/// added-source snapshot (`assets/source_categories_glitch.json`). The isNsfw
/// flag on these extensions is always false and cannot be trusted, so unknown
/// sources fall back to the name/domain judgement and finally to their
/// itemType.
enum SourceCategoryGlitch { manga, video, novel, adult }

extension SourceCategoryGlitchX on SourceCategoryGlitch {
  String get keyGlitch => switch (this) {
    SourceCategoryGlitch.manga => 'manga',
    SourceCategoryGlitch.video => 'video',
    SourceCategoryGlitch.novel => 'novel',
    SourceCategoryGlitch.adult => 'adult',
  };

  String get koLabelGlitch => switch (this) {
    SourceCategoryGlitch.manga => '만화',
    SourceCategoryGlitch.video => '영상',
    SourceCategoryGlitch.novel => '소설',
    SourceCategoryGlitch.adult => '성인',
  };

  String labelGlitch(bool ko) => ko
      ? koLabelGlitch
      : switch (this) {
          SourceCategoryGlitch.manga => 'Manga',
          SourceCategoryGlitch.video => 'Video',
          SourceCategoryGlitch.novel => 'Novel',
          SourceCategoryGlitch.adult => 'Adult',
        };

  bool get isAdultGlitch => this == SourceCategoryGlitch.adult;
}

SourceCategoryGlitch? sourceCategoryFromItemTypeGlitch(ItemType? type) =>
    switch (type) {
      ItemType.manga => SourceCategoryGlitch.manga,
      ItemType.anime => SourceCategoryGlitch.video,
      ItemType.novel => SourceCategoryGlitch.novel,
      null => null,
    };

SourceCategoryGlitch? sourceCategoryFromLabelGlitch(String? label) =>
    switch (label?.trim()) {
      '만화' || 'Manga' => SourceCategoryGlitch.manga,
      '영상' || 'Video' => SourceCategoryGlitch.video,
      '소설' || 'Novel' => SourceCategoryGlitch.novel,
      '성인' || 'Adult' => SourceCategoryGlitch.adult,
      _ => null,
    };

/// Strong name/domain keywords, matching the judgement that produced the
/// bundled asset. Deliberately leaves weak slang alone: an unknown source
/// without one of these follows its itemType instead of being guessed adult.
final RegExp adultSourcePatternGlitch = RegExp(
  [
    r'hentai',
    r'henvid',
    r'hahomoe',
    r'porn',
    r'jav',
    r'jable',
    r'xvideo',
    r'xnxx',
    r'xxx',
    r'sex',
    r'erotic',
    r'xhamster',
    r'hanime',
    r'youjizz',
    r'perfectgirls',
    r'rule34',
    r'faphouse',
    r'tnaflix',
    r'txxx',
    r'vjav',
    r'avmoa',
    r'av조아',
    r'av핑유걸',
    r'av모아',
    r'pigav',
    r'다av',
    r'shortav',
    r'javmix',
    r'javym',
    r'야동',
    r'야설',
    r'헨타이',
    r'성인',
    r'에로',
    r'자브',
    r'밤오빠',
    r'강남19',
    r'19금',
    r'onlyfans',
    r'nsfw',
    r'adult',
  ].join('|'),
  caseSensitive: false,
);

String sourceCategoryLookupKeyGlitch(String? name, String? baseUrl) {
  var url = (baseUrl ?? '').trim().toLowerCase();
  while (url.endsWith('/')) {
    url = url.substring(0, url.length - 1);
  }
  return '${(name ?? '').trim().toLowerCase()}|$url';
}

class SourceCategoryCatalogGlitch {
  const SourceCategoryCatalogGlitch({
    required this.byId,
    required this.byNameUrl,
  });

  final Map<int, SourceCategoryGlitch> byId;
  final Map<String, SourceCategoryGlitch> byNameUrl;

  static const empty = SourceCategoryCatalogGlitch(byId: {}, byNameUrl: {});

  static SourceCategoryCatalogGlitch? _cached;

  static SourceCategoryCatalogGlitch get cached =>
      _cached ?? SourceCategoryCatalogGlitch.empty;

  static bool get isLoaded => _cached != null;

  static SourceCategoryCatalogGlitch parse(String jsonText) {
    final byId = <int, SourceCategoryGlitch>{};
    final byNameUrl = <String, SourceCategoryGlitch>{};
    final decoded = jsonDecode(jsonText);
    if (decoded is! List) return SourceCategoryCatalogGlitch.empty;
    for (final raw in decoded) {
      if (raw is! Map) continue;
      final id = raw['id'];
      final category = sourceCategoryFromLabelGlitch(
        raw['category']?.toString(),
      );
      if (category == null) continue;
      if (id is int) byId[id] = category;
      final name = raw['name']?.toString();
      final baseUrl = raw['baseUrl']?.toString();
      byNameUrl[sourceCategoryLookupKeyGlitch(name, baseUrl)] = category;
    }
    return SourceCategoryCatalogGlitch(byId: byId, byNameUrl: byNameUrl);
  }

  static Future<SourceCategoryCatalogGlitch> load({
    String? jsonText,
    bool remember = true,
  }) async {
    if (jsonText == null && _cached != null) return _cached!;
    final text =
        jsonText ??
        await rootBundle.loadString('assets/source_categories_glitch.json');
    final catalog = parse(text);
    if (remember) _cached = catalog;
    return catalog;
  }

  /// Test seam: forget a remembered catalog.
  static void resetGlitch() {
    _cached = null;
  }

  SourceCategoryGlitch? lookup(Source source) {
    final id = source.id;
    if (id != null) {
      final hit = byId[id];
      if (hit != null) return hit;
    }
    return byNameUrl[sourceCategoryLookupKeyGlitch(
      source.name,
      source.baseUrl,
    )];
  }
}

final sourceCategoryCatalogGlitchProvider =
    FutureProvider<SourceCategoryCatalogGlitch>(
      (ref) => SourceCategoryCatalogGlitch.load(),
    );

SourceCategoryGlitch classifySourceGlitch(
  Source source, [
  SourceCategoryCatalogGlitch? catalog,
]) {
  // AV in the display name overrides stale catalog entries.
  if (RegExp('[aAａＡ][vVｖＶ]').hasMatch(source.name ?? '')) {
    return SourceCategoryGlitch.adult;
  }
  final hit = catalog?.lookup(source);
  if (hit != null) return hit;
  if (adultSourcePatternGlitch.hasMatch(
    '${source.name ?? ''} ${source.baseUrl ?? ''}',
  )) {
    return SourceCategoryGlitch.adult;
  }
  return sourceCategoryFromItemTypeGlitch(source.itemType) ??
      SourceCategoryGlitch.video;
}
