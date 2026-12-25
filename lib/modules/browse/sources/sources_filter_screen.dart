import 'package:mangayomi/glitch/modules/browse/sources/source_layout_glitch.dart'; // GLITCH
import 'package:mangayomi/glitch/utils/locale_glitch.dart'; // GLITCH
import 'package:mangayomi/glitch/utils/source_category_glitch.dart'; // GLITCH
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/repositories/source_repository.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/providers/l10n_providers.dart';

/// GLITCH: source management — one tab per category (만화/영상/소설/성인).
///
/// Every added source stays listed here even when isActive is false, so a
/// hidden source can be switched back on. The category header checkbox is
/// tri-state and the per-source checkbox toggles isActive straight in Isar.
class SourcesFilterScreen extends ConsumerStatefulWidget {
  final ItemType itemType;
  const SourcesFilterScreen({required this.itemType, super.key});

  @override
  ConsumerState<SourcesFilterScreen> createState() =>
      _SourcesFilterScreenState();
}

class _SourcesFilterScreenState extends ConsumerState<SourcesFilterScreen>
    with SingleTickerProviderStateMixin {
  static const _categories = SourceCategoryGlitch.values;

  late final TabController _tabController;
  late final Stream<List<Source>> _sourcesStream;

  int _initialTab(ItemType type) => switch (type) {
    ItemType.manga => 0,
    ItemType.anime => 1,
    ItemType.novel => 2,
  };

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: _categories.length,
      vsync: this,
      initialIndex: _initialTab(widget.itemType),
    );
    _sourcesStream = sourceRepository.watchAllWithCodeGlitch();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  ItemType? _orderItemType(SourceCategoryGlitch category) => switch (category) {
    SourceCategoryGlitch.manga => ItemType.manga,
    SourceCategoryGlitch.video => ItemType.anime,
    SourceCategoryGlitch.novel => ItemType.novel,
    SourceCategoryGlitch.adult => null,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = l10nLocalizations(context)!;
    final ko = context.koGlitch;
    final catalog =
        ref.watch(sourceCategoryCatalogGlitchProvider).asData?.value ??
        SourceCategoryCatalogGlitch.cached;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.sources)),
      body: Column(
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: ShioriSpace.s16),
            child: BrowseRecentTileGlitch(),
          ),
          TabBar(
            controller: _tabController,
            tabs: [
              for (final category in _categories)
                Tab(text: category.labelGlitch(ko)),
            ],
          ),
          Expanded(
            child: StreamBuilder<List<Source>>(
              stream: _sourcesStream,
              builder: (context, snapshot) {
                if (!snapshot.hasData) return const ShioriLoading();
                final entries = snapshot.data!;
                if (entries.isEmpty) {
                  return ShioriEmptyState(
                    icon: Symbols.extension_rounded,
                    title: l10n.no_sources_installed,
                    compact: true,
                  );
                }
                final grouped = <SourceCategoryGlitch, List<Source>>{
                  for (final category in _categories) category: <Source>[],
                };
                for (final source in entries) {
                  grouped[classifySourceGlitch(source, catalog)]!.add(source);
                }
                return TabBarView(
                  controller: _tabController,
                  children: [
                    for (final category in _categories)
                      SourceCategoryListGlitch(
                        key: PageStorageKey(
                          'source-category-${category.keyGlitch}',
                        ),
                        category: category,
                        sources: grouped[category]!,
                        orderItemType: _orderItemType(category),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
