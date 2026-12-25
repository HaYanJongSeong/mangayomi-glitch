import 'package:flutter/widgets.dart';
import 'package:mangayomi/models/manga.dart';

/// What the pad detail panel shows for the focused item.
class GamepadItemDetailGlitch {
  const GamepadItemDetailGlitch({
    required this.title,
    this.subtitle,
    this.lines = const [],
    this.image,
  });

  final String title;
  final String? subtitle;
  final List<String> lines;
  final ImageProvider? image;

  @override
  bool operator ==(Object other) =>
      other is GamepadItemDetailGlitch &&
      other.title == title &&
      other.subtitle == subtitle &&
      _sameLines(other.lines, lines) &&
      other.image == image;

  @override
  int get hashCode => Object.hash(title, subtitle, Object.hashAll(lines), image);

  static bool _sameLines(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Marks a widget subtree as one selectable item for the pad detail panel.
///
/// The overlay walks up from the focused widget's element to the nearest
/// scope, so any focusable widget (cover, list row, search card) can publish
/// its title, thumbnail and info without a per-widget callback.
class GamepadDetailScopeGlitch extends InheritedWidget {
  const GamepadDetailScopeGlitch({
    super.key,
    required this.detail,
    required super.child,
  });

  final GamepadItemDetailGlitch detail;

  static GamepadItemDetailGlitch? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<GamepadDetailScopeGlitch>()
      ?.detail;

  @override
  bool updateShouldNotify(GamepadDetailScopeGlitch oldWidget) =>
      oldWidget.detail != detail;
}

/// Detail for a library/search entry: title, cover, author, genres and a
/// one-line description.
GamepadItemDetailGlitch gamepadDetailForMangaGlitch(
  Manga entry, {
  ImageProvider? image,
}) {
  final lines = <String>[];
  final author = entry.author?.trim() ?? '';
  if (author.isNotEmpty) lines.add('작가 $author');
  final genres = entry.genre ?? const <String>[];
  if (genres.isNotEmpty) {
    lines.add('장르 ${genres.take(3).join(', ')}');
  }
  final description = (entry.description ?? '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (description.isNotEmpty) lines.add(description);
  return GamepadItemDetailGlitch(
    title: entry.name ?? '',
    subtitle: entry.source,
    lines: lines,
    image: image,
  );
}
