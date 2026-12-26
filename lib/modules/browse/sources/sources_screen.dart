import 'package:flutter/services.dart';
import 'package:mangayomi/glitch/modules/browse/sources/source_layout_glitch.dart'; // GLITCH
import 'package:mangayomi/glitch/providers/browse_layout_glitch.dart'; // GLITCH
import 'package:mangayomi/glitch/repositories/source_size_glitch.dart'; // GLITCH
import 'package:mangayomi/glitch/utils/locale_glitch.dart'; // GLITCH
import 'package:mangayomi/glitch/utils/source_category_glitch.dart'; // GLITCH
import 'package:mangayomi/glitch/utils/toast_glitch.dart'; // GLITCH
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/modules/browse/browse_screen.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/source_repository.dart';
import 'package:mangayomi/modules/browse/sources/widgets/source_list_tile.dart';
import 'package:mangayomi/modules/more/settings/browse/providers/browse_state_provider.dart';
import 'package:mangayomi/modules/widgets/error_state.dart';
// GLITCH
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/utils/platform_utils.dart';

final getSourcesStreamProvider = StreamProvider.family<List<Source>, ItemType>((
  ref,
  itemType,
) {
  return repairSourcesGlitch(
    () => sourceRepository.watchAddedAndActiveByItemType(itemType),
  ); // GLITCH
});

/// GLITCH: both lists the Sources screen needs, split from one Isar watch.
typedef SourceListsGlitch = ({List<Source> active, List<Source> added});

SourceListsGlitch splitSourceListsGlitch(List<Source> rows) => (
  active: [
    for (final source in rows)
      if (source.isActive == true) source,
  ],
  added: [
    for (final source in rows)
      if (source.isAdded == true &&
          (source.sourceCode ?? '').isNotEmpty)
        source,
  ],
);

final getSourceListsStreamProvider =
    StreamProvider.family<SourceListsGlitch, ItemType>((ref, itemType) {
      return repairSourcesGlitch(
        () => sourceRepository
            .watchAddedByItemTypeGlitch(itemType)
            .map(splitSourceListsGlitch),
      );
    });

/// Every added source of [itemType] with code, including the ones switched off:
/// used for the category counts and the header checkbox state.
final getAddedSourcesStreamProvider =
    StreamProvider.family<List<Source>, ItemType>((ref, itemType) {
      return repairSourcesGlitch(
        () => sourceRepository
            .watchWithCodeByItemType(itemType)
            .map((list) => list.where((s) => s.isAdded == true).toList()),
      ); // GLITCH
    });

class SourcesScreen extends ConsumerStatefulWidget {
  final Function(int) tabIndex;
  final List<BrowseTab> tabs;
  final ItemType itemType;
  const SourcesScreen({
    required this.tabIndex,
    required this.itemType,
    required this.tabs,
    super.key,
  });

  @override
  ConsumerState<SourcesScreen> createState() => _SourcesScreenState();
}

class _SourcesScreenState extends ConsumerState<SourcesScreen> {
  final _open = <SourceCategoryGlitch>{};
  final controller = ScrollController();

  // Stable focus nodes per source id (checkbox / source / Latest / Pin) so
  // d-pad focus follows a source when its category or order changes.
  final Map<int, FocusNode> _activeNodes = {};
  final Map<int, FocusNode> _srcNodes = {};
  final Map<int, FocusNode> _latestNodes = {};
  final Map<int, FocusNode> _pinNodes = {};

  FocusNode _node(Map<int, FocusNode> m, int? id) =>
      m.putIfAbsent(id ?? -1, () => FocusNode());

  Future<void> _setActive(List<Source> sources, bool active) async {
    try {
      await setSourcesActiveGlitch(sources, active);
    } catch (_) {
      if (mounted) toastSaveFailedGlitch(context);
    }
  }

  /// One source entry: the TV row on Android TV, else the classic tile. Both
  /// carry a checkbox that switches isActive off right in the DB.
  Widget _row(Source source) {
    void toggle(bool active) => _setActive([source], active);
    if (isTv) {
      return TvSourceRow(
        source: source,
        itemType: widget.itemType,
        activeNode: _node(_activeNodes, source.id),
        sourceNode: _node(_srcNodes, source.id),
        latestNode: _node(_latestNodes, source.id),
        pinNode: _node(_pinNodes, source.id),
        onActiveChanged: toggle,
      );
    }
    return SourceListTile(
      source: source,
      itemType: widget.itemType,
      onActiveChanged: toggle,
    );
  }

  List<Source> _ordered(
    List<Source> sources,
    List orderGlitch,
    bool hideRecent,
  ) {
    if (orderGlitch.isNotEmpty) {
      return orderedBrowseSourcesGlitch(sources, orderGlitch);
    }
    final ranked = sources.indexed.toList()
      ..sort((a, b) {
        final pinA = a.$2.isPinned == true ? 0 : 1;
        final pinB = b.$2.isPinned == true ? 0 : 1;
        if (pinA != pinB) return pinA.compareTo(pinB);
        if (!hideRecent) {
          final recentA = a.$2.lastUsed == true ? 0 : 1;
          final recentB = b.$2.lastUsed == true ? 0 : 1;
          if (recentA != recentB) return recentA.compareTo(recentB);
        }
        final nameA = (a.$2.name ?? '').toLowerCase();
        final nameB = (b.$2.name ?? '').toLowerCase();
        final byName = nameA.compareTo(nameB);
        return byName != 0 ? byName : a.$1.compareTo(b.$1);
      });
    return [for (final entry in ranked) entry.$2];
  }

  @override
  void dispose() {
    for (final n in [
      ..._activeNodes.values,
      ..._srcNodes.values,
      ..._latestNodes.values,
      ..._pinNodes.values,
    ]) {
      n.dispose();
    }
    controller.dispose();
    super.dispose();
  }

  Widget _categoryHeader(
    SourceCategoryGlitch category,
    List<Source> allInCategory,
  ) {
    final allActive =
        allInCategory.isNotEmpty &&
        allInCategory.every((s) => s.isActive == true);
    return Padding(
      padding: const EdgeInsets.only(top: ShioriSpace.s4),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(
            LogicalKeyboardKey.arrowRight,
            includeRepeats: false,
          ): () =>
              setState(() => _open.add(category)),
          const SingleActivator(
            LogicalKeyboardKey.arrowLeft,
            includeRepeats: false,
          ): () =>
              setState(() => _open.remove(category)),
        },
        child: ListTile(
          key: ValueKey('folder-${category.keyGlitch}'),
          leading: Checkbox(
            key: ValueKey('source-category-${category.keyGlitch}'),
            tristate: true,
            value: allActive
                ? true
                : allInCategory.any((e) => e.isActive == true)
                ? null
                : false,
            onChanged: (_) => _setActive(allInCategory, !allActive),
          ),
          title: Text(category.labelGlitch(context.koGlitch)),
          subtitle: Text(
            '${allInCategory.where((e) => e.isActive == true).length}/${allInCategory.length}',
          ),
          trailing: Icon(
            _open.contains(category) ? Icons.expand_less : Icons.expand_more,
          ),
          onTap: () => setState(() {
            if (!_open.add(category)) _open.remove(category);
          }),
        ),
      ),
    );
  }

  Widget _localSourceTile() => SourceListTile(
    source: Source(name: "local", lang: "", itemType: widget.itemType),
    itemType: widget.itemType,
  );

  Widget _emptyState({required bool hasAddedSources}) {
    final ko = context.koGlitch;
    final l10n = l10nLocalizations(context)!;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // GLITCH
        ShioriEmptyState(
          icon: Symbols.extension_rounded,
          title: hasAddedSources
              ? (ko ? '모든 소스가 꺼져 있습니다' : 'All sources are turned off')
              : context.l10n.no_sources_installed,
          compact: true,
          actionLabel: hasAddedSources
              ? (ko ? '소스 관리' : 'Manage sources')
              : context.l10n.show_extensions,
          onAction: () {
            if (hasAddedSources) {
              context.push('/sourceFilter', extra: widget.itemType);
              return;
            }
            final extensionIndex = widget.tabs.indexWhere(
              (t) =>
                  t.type == widget.itemType &&
                  t.kind == BrowseTabKind.extensions,
            );
            if (extensionIndex != -1) {
              widget.tabIndex(extensionIndex);
            }
          },
        ),
        ShioriSectionHeader(title: l10n.other, overline: true),
        _localSourceTile(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = l10nLocalizations(context)!;
    final sourcesStream = ref.watch(
      getSourceListsStreamProvider(widget.itemType),
    );
    final tvHorizontalInset = tvHorizontalSafeInset(context);

    return Padding(
      padding: EdgeInsets.only(
        top: ShioriSpace.s12,
        left: tvHorizontalInset,
        right: tvHorizontalInset,
      ),
      child: sourcesStream.when(
        data: (sourceLists) {
          final snapshotData = sourceLists.active;
          final showNSFW = ref.watch(showNSFWStateProvider);
          final catalog =
              ref.watch(sourceCategoryCatalogGlitchProvider).asData?.value ??
              SourceCategoryCatalogGlitch.cached;
          final sources = snapshotData
              .where((e) => showNSFW || !(e.isNsfw ?? false))
              .toList();
          final added = sourceLists.added
              .where(
                (e) =>
                    e.isAdded == true && (showNSFW || !(e.isNsfw ?? false)),
              )
              .toList();
          if (sources.isEmpty && added.isEmpty) {
            return _emptyState(hasAddedSources: added.isNotEmpty);
          }
          final layoutGlitch =
              ref.watch(browseLayoutProviderGlitch).value ??
              defaultBrowseLayoutGlitch; // GLITCH
          final orderGlitch =
              (layoutGlitch[widget.itemType.name] as List?) ??
              const []; // GLITCH
          final hideRecent = layoutGlitch['hideRecent'] == true; // GLITCH

          final visibleByCategory = <SourceCategoryGlitch, List<Source>>{};
          for (final source in sources) {
            final category = classifySourceGlitch(source, catalog);
            (visibleByCategory[category] ??= []).add(source);
          }
          final allByCategory = <SourceCategoryGlitch, List<Source>>{};
          for (final source in added) {
            final category = classifySourceGlitch(source, catalog);
            (allByCategory[category] ??= []).add(source);
          }
          final categories = SourceCategoryGlitch.values
              .where(
                (c) =>
                    allByCategory.containsKey(c) ||
                    visibleByCategory.containsKey(c),
              )
              .toList();
          final orderedByCategory = <SourceCategoryGlitch, List<Source>>{
            for (final category in categories)
              category: _ordered(
                visibleByCategory[category] ?? <Source>[],
                orderGlitch,
                hideRecent,
              ),
          };

          return Scrollbar(
            interactive: true,
            controller: controller,
            thickness: 12,
            radius: const Radius.circular(ShioriShape.card),
            child: CustomScrollView(
              controller: controller,
              slivers: [
                for (final category in categories) ...[
                  SliverToBoxAdapter(
                    child: _categoryHeader(
                      category,
                      allByCategory[category] ?? visibleByCategory[category]!,
                    ),
                  ),
                  if (_open.contains(category))
                    SliverList.builder(
                      itemCount: orderedByCategory[category]!.length,
                      itemBuilder: (context, index) =>
                          _row(orderedByCategory[category]![index]),
                    ),
                ],
                SliverToBoxAdapter(
                  child: Column(
                    children: [
                      ShioriSectionHeader(title: l10n.other, overline: true),
                      _localSourceTile(),
                    ],
                  ),
                ),
                // Trailing room rather than padding around the viewport, so rows
                // scroll under the translucent bar, which is what gives it
                // something to blur, and only the last one clears it.
                SliverToBoxAdapter(
                  child: SizedBox(height: pageBottomInsets(context).bottom),
                ),
              ],
            ),
          );
        },
        error: (error, _) => ErrorState(
          detail: error.toString(),
          onRetry: () => ref.invalidate(
            getSourceListsStreamProvider(widget.itemType),
          ),
        ),
        loading: () => const ShioriLoading(),
      ),
    );
  }
}
