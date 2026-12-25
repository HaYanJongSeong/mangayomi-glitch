import 'package:mangayomi/glitch/utils/locale_glitch.dart';
import 'package:mangayomi/glitch/utils/source_category_glitch.dart';
import 'package:mangayomi/glitch/utils/toast_glitch.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/glitch/providers/browse_layout_glitch.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/browse/sources/widgets/source_list_tile.dart';
import 'package:mangayomi/repositories/source_repository.dart';
import 'package:mangayomi/utils/language.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/utils/platform_utils.dart';

/// Writes [active] to every [sources] row in one Isar transaction. The
/// Sources screen and the source-management screen share this so a toggle
/// lands in the DB immediately and every watcher sees it.
Future<void> setSourcesActiveGlitch(List<Source> sources, bool active) {
  final now = DateTime.now().millisecondsSinceEpoch;
  final changed = <Source>[];
  for (final source in sources) {
    if (source.isActive == active) continue;
    changed.add(
      source
        ..isActive = active
        ..updatedAt = now,
    );
  }
  if (changed.isEmpty) return Future.value();
  return sourceRepository.putAll(changed);
}

/// Category header with a tri-state checkbox: all on, all off, or a dash when
/// only some of the category's sources are on.
class SourceCategoryHeaderGlitch extends StatelessWidget {
  const SourceCategoryHeaderGlitch({
    super.key,
    required this.category,
    required this.sources,
    required this.onToggle,
  });

  final SourceCategoryGlitch category;

  /// Every source in the category (active and inactive) used for the state.
  final List<Source> sources;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final ko = context.koGlitch;
    final active = sources.where((s) => s.isActive == true).length;
    final total = sources.length;
    final value = active == 0 ? false : (active == total ? true : null);
    return CheckboxListTile(
      key: ValueKey('source-category-${category.keyGlitch}'),
      tristate: true,
      value: value,
      onChanged: (_) => onToggle(),
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(category.labelGlitch(ko)),
      subtitle: Text(ko ? '$active/$total 켜짐' : '$active of $total on'),
    );
  }
}

/// One source row in the source-management screen: its checkbox toggles
/// isActive (not isAdded).
class SourceManagementRowGlitch extends StatelessWidget {
  const SourceManagementRowGlitch({
    super.key,
    required this.source,
    required this.onToggleActive,
    this.showItemType = false,
  });

  final Source source;
  final VoidCallback onToggleActive;
  final bool showItemType;

  @override
  Widget build(BuildContext context) {
    final parts = <String>[
      languageName(context, (source.lang ?? '').toLowerCase()),
      if (showItemType) itemTypeLabelGlitch(source.itemType),
    ];
    return CheckboxListTile(
      key: ValueKey('source-active-${source.id}'),
      value: source.isActive == true,
      onChanged: (_) => onToggleActive(),
      secondary: SourceIcon(iconUrl: source.iconUrl),
      title: Text(source.name ?? ''),
      subtitle: Text(parts.join(' · ')),
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: const EdgeInsets.symmetric(horizontal: ShioriSpace.s16),
    );
  }
}

String itemTypeLabelGlitch(ItemType type) => switch (type) {
  ItemType.manga => '만화',
  ItemType.anime => '영상',
  ItemType.novel => '소설',
};

class BrowseRecentTileGlitch extends ConsumerWidget {
  const BrowseRecentTileGlitch({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(browseLayoutProviderGlitch);
    final ko = context.koGlitch;
    return ShioriSwitchRow(
      title: ko ? '탐색 최근 사용 숨기기' : 'Hide recently used sources',
      value: value.value?['hideRecent'] == true,
      onChanged: !value.hasValue
          ? null
          : (hidden) async {
              try {
                await ref
                    .read(browseLayoutProviderGlitch.notifier)
                    .setHidden(hidden);
              } catch (_) {
                if (context.mounted) toastSaveFailedGlitch(context);
              }
            },
    );
  }
}

class BrowseSwapPopularLatestTileGlitch extends ConsumerWidget {
  const BrowseSwapPopularLatestTileGlitch({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(browseLayoutProviderGlitch);
    final ko = context.koGlitch;
    return ShioriSwitchRow(
      title: ko ? '인기 - 최신 전환' : 'Swap popular and latest',
      value: value.value?[swapPopularLatestKeyGlitch] == true,
      onChanged: !value.hasValue
          ? null
          : (swap) async {
              try {
                await ref
                    .read(browseLayoutProviderGlitch.notifier)
                    .setSwapPopularLatest(swap);
              } catch (_) {
                if (context.mounted) toastSaveFailedGlitch(context);
              }
            },
    );
  }
}

/// One category tab of the source-management screen. Non-adult tabs are tied
/// to one itemType, so they keep the drag/up-down reorder saving to that
/// type's browse layout; the adult tab mixes item types and sorts by name.
class SourceCategoryListGlitch extends ConsumerWidget {
  const SourceCategoryListGlitch({
    super.key,
    required this.category,
    required this.sources,
    this.orderItemType,
  });

  final SourceCategoryGlitch category;

  /// Every added source classified into this category.
  final List<Source> sources;
  final ItemType? orderItemType;

  Future<void> _save(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (_) {
      if (context.mounted) toastSaveFailedGlitch(context);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ko = context.koGlitch;
    final settings = ref.watch(browseLayoutProviderGlitch);
    final order = orderItemType == null
        ? const <dynamic>[]
        : ((settings.asData?.value ??
                      defaultBrowseLayoutGlitch)[orderItemType!.name]
                  as List?) ??
              const [];
    final sorted = <Source>[...sources];
    if (orderItemType != null) {
      final ordered = orderedBrowseSourcesGlitch(sorted, order);
      sorted
        ..clear()
        ..addAll(ordered);
    } else {
      sorted.sort((a, b) {
        final type = a.itemType.index.compareTo(b.itemType.index);
        if (type != 0) return type;
        return (a.name ?? '').toLowerCase().compareTo(
          (b.name ?? '').toLowerCase(),
        );
      });
    }

    Future<void> toggle(List<Source> rows, bool active) =>
        _save(context, () => setSourcesActiveGlitch(rows, active));

    Future<void> toggleCategory() {
      final allActive = sorted.every((s) => s.isActive == true);
      return toggle(sorted, !allActive);
    }

    final header = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SourceCategoryHeaderGlitch(
          category: category,
          sources: sorted,
          onToggle: toggleCategory,
        ),
        if (orderItemType != null && order.isNotEmpty)
          ShioriSettingRow(
            title: ko ? '소스 순서' : 'Source order',
            trailing: ShioriButton.quiet(
              onPressed: !settings.hasValue
                  ? null
                  : () => _save(
                      context,
                      () => ref
                          .read(browseLayoutProviderGlitch.notifier)
                          .setOrder(orderItemType!, []),
                    ),
              label: ko ? '기본 순서' : 'Reset order',
            ),
          ),
      ],
    );

    void reorder(int oldIndex, int newIndex) {
      final changed = [...sorted];
      changed.insert(newIndex, changed.removeAt(oldIndex));
      _save(
        context,
        () => ref
            .read(browseLayoutProviderGlitch.notifier)
            .setOrder(
              orderItemType!,
              changed.map(browseSourceKeyGlitch).toList(),
            ),
      );
    }

    Widget row(int index) {
      final source = sorted[index];
      return SourceManagementRowGlitch(
        source: source,
        showItemType: category.isAdultGlitch,
        onToggleActive: () => toggle([source], !(source.isActive == true)),
      );
    }

    if (orderItemType == null) {
      return ListView.builder(
        padding: pageInsets(context),
        itemCount: sorted.length + 1,
        itemBuilder: (context, index) => index == 0 ? header : row(index - 1),
      );
    }

    return ReorderableListView.builder(
      buildDefaultDragHandles: false,
      padding: pageInsets(context),
      header: header,
      itemCount: sorted.length,
      onReorderItem: reorder,
      itemBuilder: (context, index) {
        final source = sorted[index];
        return Row(
          key: ValueKey(browseSourceKeyGlitch(source)),
          children: [
            Expanded(child: row(index)),
            if (settings.hasValue && isTv) ...[
              IconButton(
                tooltip: ko ? '위로' : 'Move up',
                onPressed: index == 0 ? null : () => reorder(index, index - 1),
                icon: const Icon(Symbols.arrow_upward_rounded),
              ),
              IconButton(
                tooltip: ko ? '아래로' : 'Move down',
                onPressed: index == sorted.length - 1
                    ? null
                    : () => reorder(index, index + 1),
                icon: const Icon(Symbols.arrow_downward_rounded),
              ),
            ],
            if (settings.hasValue && !isTv)
              ReorderableDragStartListener(
                index: index,
                child: const ColoredBox(
                  color: Colors.transparent,
                  child: Padding(
                    padding: EdgeInsets.all(ShioriSpace.s16),
                    child: Icon(Symbols.drag_handle_rounded),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
