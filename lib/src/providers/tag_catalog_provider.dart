import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../utils/tag_localizer.dart';
import '../utils/tag_search_matcher.dart';
import 'auth_provider.dart';
import 'locale_provider.dart';

class TagCatalogItem {
  const TagCatalogItem({
    required this.id,
    required this.name,
    required this.count,
    required this.localizedLabel,
  });

  final int? id;
  final String name;
  final int count;
  final String localizedLabel;

  String labelFor(Locale locale) => id == null
      ? TagLocalizer.localizeByName(name, locale)
      : TagLocalizer.localize(id!, name, locale);

  bool matches(String query, Locale locale) =>
      TagSearchMatcher.matchesQuery(name, query, id: id) ||
      labelFor(locale).toLowerCase().contains(query.trim().toLowerCase());
}

final tagCatalogProvider = FutureProvider.autoDispose<List<TagCatalogItem>>((
  ref,
) async {
  ref.watch(authProvider.select((s) => '${s.host}|${s.isAuthenticated}'));
  final locale =
      ref.watch(localeProvider) ?? PlatformDispatcher.instance.locale;
  final tags = await ref.watch(kikoeruApiServiceProvider).getAllTags();
  final items = <TagCatalogItem>[];
  for (final tag in tags.whereType<Map>()) {
    final name = tag['name'];
    if (name is! String || name.trim().isEmpty) continue;
    final id = int.tryParse('${tag['id']}');
    final count = int.tryParse('${tag['count']}') ?? 0;
    items.add(
      TagCatalogItem(
        id: id,
        name: name,
        count: count,
        localizedLabel: id == null
            ? TagLocalizer.localizeByName(name, locale)
            : TagLocalizer.localize(id, name, locale),
      ),
    );
  }
  items.sort((a, b) => b.count.compareTo(a.count));
  final names = <String>{};
  return List.unmodifiable(items.where((item) => names.add(item.name)));
});

String catalogTagLabel(
  String name,
  List<TagCatalogItem> catalog,
  Locale locale,
) {
  for (final tag in catalog) {
    if (tag.name == name) return tag.labelFor(locale);
  }
  return TagLocalizer.localizeByName(name, locale);
}
