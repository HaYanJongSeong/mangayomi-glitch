import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/utils/source_category_glitch.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';

void main() {
  test('parses category rows and matches by id, then name+url', () {
    final catalog = SourceCategoryCatalogGlitch.parse('''
[
  {"id": 10, "name": "MangaSite", "baseUrl": "https://manga.example/", "itemType": 0, "category": "만화"},
  {"id": 20, "name": "VideoSite", "baseUrl": "https://video.example", "itemType": 1, "category": "영상"},
  {"id": 30, "name": "NovelSite", "baseUrl": "https://novel.example", "itemType": 2, "category": "소설"},
  {"id": 40, "name": "AdultSite", "baseUrl": "https://adult.example", "itemType": 1, "category": "성인"},
  {"id": 50, "name": "Broken", "baseUrl": "https://broken.example", "category": "???"}
]
''');

    for (final name in ['AV모아', '다av', 'JAvMix', 'ＬＡＶ']) {
      expect(
        classifySourceGlitch(Source(id: 20, name: name), catalog),
        SourceCategoryGlitch.adult,
      );
    }
    expect(catalog.byId[10], SourceCategoryGlitch.manga);
    expect(catalog.byId.containsKey(50), isFalse);

    // Known id wins even if itemType would suggest another category.
    expect(
      classifySourceGlitch(
        Source(id: 40, name: 'AdultSite', itemType: ItemType.anime),
        catalog,
      ),
      SourceCategoryGlitch.adult,
    );
    // Same name+url matches when the id changed (reinstalled extension).
    expect(
      classifySourceGlitch(
        Source(
          id: 999,
          name: ' mangasite ',
          baseUrl: 'https://MANGA.example',
          itemType: ItemType.anime,
        ),
        catalog,
      ),
      SourceCategoryGlitch.manga,
    );
  });

  test('falls back to name/domain keywords and then itemType', () {
    final empty = SourceCategoryCatalogGlitch.empty;

    expect(
      classifySourceGlitch(
        Source(
          id: 1,
          name: 'Some Site',
          baseUrl: 'https://javmix.example',
          itemType: ItemType.anime,
        ),
        empty,
      ),
      SourceCategoryGlitch.adult,
    );
    expect(
      classifySourceGlitch(
        Source(id: 2, name: 'Plain Novel', itemType: ItemType.novel),
        empty,
      ),
      SourceCategoryGlitch.novel,
    );
    expect(
      classifySourceGlitch(
        Source(id: 3, name: 'Plain Anime', itemType: ItemType.anime),
        empty,
      ),
      SourceCategoryGlitch.video,
    );
    expect(
      classifySourceGlitch(
        Source(id: 4, name: 'Plain Manga', itemType: ItemType.manga),
        empty,
      ),
      SourceCategoryGlitch.manga,
    );
  });

  test('labels follow the requested four categories', () {
    expect(
      SourceCategoryGlitch.values.map((c) => c.labelGlitch(true)),
      ['만화', '영상', '소설', '성인'],
    );
    expect(
      SourceCategoryGlitch.values.map((c) => c.labelGlitch(false)),
      ['Manga', 'Video', 'Novel', 'Adult'],
    );
    expect(
      sourceCategoryFromLabelGlitch('성인'),
      SourceCategoryGlitch.adult,
    );
    expect(SourceCategoryGlitch.adult.isAdultGlitch, isTrue);
    expect(SourceCategoryGlitch.video.isAdultGlitch, isFalse);
  });
}
