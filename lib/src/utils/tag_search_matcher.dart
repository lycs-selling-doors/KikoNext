import '../models/work.dart';
import 'tag_translations.dart';

/// Cross-language tag alias matching and structured search query parsing.
class TagSearchMatcher {
  TagSearchMatcher._();

  static final Map<String, Set<String>> _aliasCache = {};
  static Map<String, int>? _reverseAliasToId;

  static Map<String, int> get _allLocalizedNameToId {
    final existing = _reverseAliasToId;
    if (existing != null) return existing;
    final map = <String, int>{...tagNameToId};
    for (final entry in tagTranslations.entries) {
      for (final label in entry.value.values) {
        final key = label.trim().toLowerCase();
        if (key.isNotEmpty) {
          map.putIfAbsent(key, () => entry.key);
        }
      }
    }
    _reverseAliasToId = map;
    return map;
  }

  /// Resolves a canonical tag ID from any localized tag name (zh/zh_Hant/ja/en/ru).
  static int? resolveKnownTagId(String name) {
    final normalized = name.trim().toLowerCase();
    if (normalized.isEmpty) return null;
    return _allLocalizedNameToId[normalized];
  }

  /// Returns all normalized lowercase aliases for a tag across supported locales.
  /// Prefer name-based resolution so custom servers with different numeric tag IDs
  /// still resolve accurate cross-language aliases.
  static Set<String> aliasesFor(String name, {int? id}) {
    final normalized = name.trim().toLowerCase();
    final idByName = resolveKnownTagId(normalized);
    final cacheKey = '${id ?? ''}|${idByName ?? ''}|$normalized';
    final cached = _aliasCache[cacheKey];
    if (cached != null) return cached;

    final aliases = <String>{};
    if (normalized.isNotEmpty) aliases.add(normalized);

    void addTranslations(int? translationId) {
      if (translationId == null) return;
      final translations = tagTranslations[translationId];
      if (translations == null) return;
      for (final value in translations.values) {
        final lower = value.trim().toLowerCase();
        if (lower.isNotEmpty) aliases.add(lower);
      }
    }

    if (idByName != null) {
      addTranslations(idByName);
    } else if (id != null) {
      final translations = tagTranslations[id];
      if (translations != null &&
          (normalized.isEmpty ||
              translations.values.any(
                (v) => v.trim().toLowerCase() == normalized,
              ))) {
        addTranslations(id);
      }
    }
    final unmodifiable = Set<String>.unmodifiable(aliases);
    _aliasCache[cacheKey] = unmodifiable;
    return unmodifiable;
  }

  /// Multi-token cross-language tag search (e.g. "耳かき", "掏耳", "ear cleaning").
  static bool matchesQuery(String tagName, String query, {int? id}) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return true;
    final tokens = trimmed
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .toList(growable: false);
    if (tokens.isEmpty) return true;
    final aliases = aliasesFor(tagName, id: id);
    return tokens.every(
      (token) => aliases.any((alias) => alias.contains(token)),
    );
  }

  /// Checks whether a work tag (name + optional id) matches a target tag (name + optional id)
  /// either by ID or by cross-language localized alias.
  static bool tagMatchesTarget({
    required String tagName,
    Object? tagId,
    required String targetName,
    Object? targetId,
  }) {
    final normalizedTarget = targetName.trim().toLowerCase();
    final normalizedTag = tagName.trim().toLowerCase();
    if (normalizedTarget.isEmpty) return false;
    if (normalizedTag == normalizedTarget) return true;

    final tagIdStr = tagId?.toString();
    final targetIdStr = targetId?.toString();
    if (tagIdStr != null &&
        targetIdStr != null &&
        tagIdStr.isNotEmpty &&
        tagIdStr == targetIdStr) {
      return true;
    }
    if (tagIdStr != null && tagIdStr.toLowerCase() == normalizedTarget) {
      return true;
    }

    final parsedTagId = tagId is int ? tagId : int.tryParse(tagIdStr ?? '');
    final parsedTargetId = targetId is int
        ? targetId
        : int.tryParse(targetIdStr ?? '');
    final knownTagId = parsedTagId ?? resolveKnownTagId(normalizedTag);
    final knownTargetId = parsedTargetId ?? resolveKnownTagId(normalizedTarget);
    if (knownTagId != null &&
        knownTargetId != null &&
        knownTagId == knownTargetId) {
      return true;
    }

    final tagAliases = aliasesFor(normalizedTag, id: knownTagId);
    if (tagAliases.contains(normalizedTarget)) return true;
    final targetAliases = aliasesFor(normalizedTarget, id: knownTargetId);
    return tagAliases.any(targetAliases.contains);
  }

  static bool workHasTag(Work work, String targetName, {Object? targetId}) {
    final tags = work.tags;
    if (tags == null || tags.isEmpty) return false;
    for (final tag in tags) {
      if (tagMatchesTarget(
        tagName: tag.name,
        tagId: tag.id,
        targetName: targetName,
        targetId: targetId,
      )) {
        return true;
      }
    }
    return false;
  }

  static bool workHasVa(Work work, String targetName) {
    final normalized = targetName.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    final vas = work.vas;
    if (vas == null || vas.isEmpty) return false;
    return vas.any((va) => va.name.trim().toLowerCase() == normalized);
  }

  static bool workHasCircle(Work work, String targetName) {
    final normalized = targetName.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    final circleName = work.name?.trim().toLowerCase();
    return circleName == normalized;
  }

  /// Checks whether a work matches a single keyword token across title, RJ ID,
  /// circle name, VA names, and cross-language tag aliases.
  static bool workMatchesKeywordToken(Work work, String token) {
    final query = token.trim().toLowerCase();
    if (query.isEmpty) return true;
    if (work.title.toLowerCase().contains(query)) return true;
    if (work.name?.toLowerCase().contains(query) == true) return true;
    final rj = 'rj${work.id}';
    if (rj == query || work.id.toString() == query) return true;
    if (work.vas?.any((va) => va.name.toLowerCase().contains(query)) == true) {
      return true;
    }
    if (work.tags?.any(
          (tag) => aliasesFor(
            tag.name,
            id: tag.id,
          ).any((alias) => alias.contains(query)),
        ) ==
        true) {
      return true;
    }
    return false;
  }

  static bool workMatchesKeywords(Work work, Iterable<String> keywords) {
    for (final raw in keywords) {
      for (final token in raw.trim().split(RegExp(r'\s+'))) {
        if (token.isEmpty) continue;
        if (!workMatchesKeywordToken(work, token)) return false;
      }
    }
    return true;
  }
}

class ParsedSearchQuery {
  const ParsedSearchQuery({
    this.keywords = const [],
    this.includedTags = const [],
    this.excludedTags = const [],
    this.includedVas = const [],
    this.excludedVas = const [],
    this.includedCircles = const [],
    this.excludedCircles = const [],
    this.age,
    this.minRate,
    this.minSell,
  });

  final List<String> keywords;
  final List<String> includedTags;
  final List<String> excludedTags;
  final List<String> includedVas;
  final List<String> excludedVas;
  final List<String> includedCircles;
  final List<String> excludedCircles;
  final String? age;
  final double? minRate;
  final int? minSell;

  static final RegExp tokenPattern = RegExp(
    r'\$(-?)(tag|va|circle|age|rate|sell):([^$]+)\$',
  );

  bool get hasExclusions =>
      excludedTags.isNotEmpty ||
      excludedVas.isNotEmpty ||
      excludedCircles.isNotEmpty;

  bool get hasKeywords => keywords.isNotEmpty;

  bool get hasPositiveCriteria =>
      keywords.isNotEmpty ||
      includedTags.isNotEmpty ||
      includedVas.isNotEmpty ||
      includedCircles.isNotEmpty;

  factory ParsedSearchQuery.parse(String rawKeyword) {
    final includedTags = <String>[];
    final excludedTags = <String>[];
    final includedVas = <String>[];
    final excludedVas = <String>[];
    final includedCircles = <String>[];
    final excludedCircles = <String>[];
    String? age;
    double? minRate;
    int? minSell;

    for (final match in tokenPattern.allMatches(rawKeyword)) {
      final isExclude = match.group(1) == '-';
      final type = match.group(2)!;
      final value = match.group(3)!.trim();
      if (value.isEmpty) continue;
      switch (type) {
        case 'tag':
          (isExclude ? excludedTags : includedTags).add(value);
        case 'va':
          (isExclude ? excludedVas : includedVas).add(value);
        case 'circle':
          (isExclude ? excludedCircles : includedCircles).add(value);
        case 'age':
          age = value;
        case 'rate':
          minRate = double.tryParse(value);
        case 'sell':
          minSell = int.tryParse(value);
      }
    }

    final plain = rawKeyword.replaceAll(tokenPattern, ' ').trim();
    final keywords = plain.isEmpty
        ? const <String>[]
        : plain
              .split(RegExp(r'\s+'))
              .where((token) => token.isNotEmpty)
              .toList(growable: false);

    return ParsedSearchQuery(
      keywords: keywords,
      includedTags: includedTags,
      excludedTags: excludedTags,
      includedVas: includedVas,
      excludedVas: excludedVas,
      includedCircles: includedCircles,
      excludedCircles: excludedCircles,
      age: age,
      minRate: minRate,
      minSell: minSell,
    );
  }

  /// Client-side exclusion check (always safe to apply on top of server results).
  bool passesExclusions(Work work) {
    for (final tag in excludedTags) {
      if (TagSearchMatcher.workHasTag(work, tag)) return false;
    }
    for (final va in excludedVas) {
      if (TagSearchMatcher.workHasVa(work, va)) return false;
    }
    for (final circle in excludedCircles) {
      if (TagSearchMatcher.workHasCircle(work, circle)) return false;
    }
    return true;
  }

  /// Full simultaneous check: keywords AND included tags/entities AND exclusions.
  bool matchesWork(Work work) {
    if (!passesExclusions(work)) return false;
    for (final tag in includedTags) {
      if (!TagSearchMatcher.workHasTag(work, tag)) return false;
    }
    for (final va in includedVas) {
      if (!TagSearchMatcher.workHasVa(work, va)) return false;
    }
    for (final circle in includedCircles) {
      if (!TagSearchMatcher.workHasCircle(work, circle)) return false;
    }
    if (!TagSearchMatcher.workMatchesKeywords(work, keywords)) return false;
    return true;
  }
}
