import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/browse/sources/sources_screen.dart';
import 'package:mangayomi/repositories/source_repository.dart';

Source _source(
  int id, {
  ItemType itemType = ItemType.manga,
  bool added = true,
  bool active = true,
  String code = 'code',
}) => Source(id: id, name: 's$id', lang: 'ko')
  ..itemType = itemType
  ..isAdded = added
  ..isActive = active
  ..sourceCode = code;

void main() {
  late Directory directory;
  late Isar db;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await Isar.initializeIsarCore(download: false);
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('sources_startup');
    db = await Isar.open(
      [SourceSchema],
      directory: directory.path,
      name: 'sources_startup_${directory.path.hashCode}',
    );
    app.isar = db;
    db.writeTxnSync(
      () => db.sources.putAllSync([
        _source(1, active: true, added: true, code: 'a'),
        _source(2, active: false, added: true, code: 'b'),
        _source(3, active: true, added: true, code: ''),
        _source(4, active: false, added: false, code: ''),
        _source(5, itemType: ItemType.anime, active: true, added: true),
      ]),
    );
  });

  tearDown(() async {
    await db.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  test('one index watch yields the exact lists the old two queries did', () async {
    final rows = await sourceRepository
        .watchAddedByItemTypeGlitch(ItemType.manga)
        .first;
    expect(rows.map((s) => s.id).toSet(), {1, 2, 3});

    final lists = splitSourceListsGlitch(rows);
    final oldActive = await sourceRepository
        .watchAddedAndActiveByItemType(ItemType.manga)
        .first;
    final oldAdded = await sourceRepository
        .watchWithCodeByItemType(ItemType.manga)
        .first;
    expect(
      lists.active.map((s) => s.id).toSet(),
      oldActive.map((s) => s.id).toSet(),
    );
    expect(lists.active.map((s) => s.id).toSet(), {1, 3});
    expect(
      lists.added.map((s) => s.id).toSet(),
      oldAdded.where((s) => s.isAdded == true).map((s) => s.id).toSet(),
    );
    expect(lists.added.map((s) => s.id).toSet(), {1, 2});
  });

  test('the combined source provider emits both lists from one watch', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final sub = container.listen(getSourceListsStreamProvider(ItemType.manga), (_, _) {});
    addTearDown(sub.close);
    final lists = await container
        .read(getSourceListsStreamProvider(ItemType.manga).future)
        .timeout(const Duration(seconds: 5));
    expect(lists.active.map((s) => s.id).toSet(), {1, 3});
    expect(lists.added.map((s) => s.id).toSet(), {1, 2});

    // A later DB write updates the same subscription.
    db.writeTxnSync(() => db.sources.putSync(_source(2, active: true)));
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (container
                .read(getSourceListsStreamProvider(ItemType.manga))
                .asData
                ?.value
                .active
                .map((s) => s.id)
                .toSet()
                .length !=
            3 &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final updated = container
        .read(getSourceListsStreamProvider(ItemType.manga))
        .asData!
        .value;
    expect(updated.active.map((s) => s.id).toSet(), {1, 2, 3});
  });
}
