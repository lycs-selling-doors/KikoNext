import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../models/search_type.dart';
import '../providers/auth_provider.dart';
import '../providers/search_history_provider.dart';
import '../providers/tag_catalog_provider.dart';
import '../utils/l10n_extensions.dart';
import '../utils/server_utils.dart';
import '../utils/snackbar_util.dart';
import '../utils/tag_search_matcher.dart';
import '../utils/ui_tokens.dart';
import '../widgets/scrollable_appbar.dart';
import '../widgets/download_fab.dart';
import '../widgets/floating_feed_toolbar.dart';
import '../widgets/liquid_glass_dropdown.dart';
import '../widgets/liquid_glass_layout.dart';
import '../widgets/search_condition_chip.dart';
import '../widgets/tag_picker_sheet.dart';
import '../widgets/confirmation_dialog.dart';
import 'search_result_screen.dart';

// 搜索条件项
class SearchCondition {
  final String id;
  final SearchType type;
  final String value;
  final bool isExclude; // 是否为排除模式

  SearchCondition({
    required this.id,
    required this.type,
    required this.value,
    this.isExclude = false,
  });

  String toSearchString() {
    switch (type) {
      case SearchType.keyword:
        return value;
      case SearchType.rjNumber:
        // RJ号直接添加RJ前缀（用户只输入数字）
        return 'RJ$value';
      case SearchType.tag:
        return isExclude ? '\$-tag:$value\$' : '\$tag:$value\$';
      case SearchType.circle:
        return isExclude ? '\$-circle:$value\$' : '\$circle:$value\$';
      case SearchType.va:
        return isExclude ? '\$-va:$value\$' : '\$va:$value\$';
    }
  }
}

final _searchEntitiesProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, SearchType>((ref, type) async {
      ref.watch(authProvider.select((s) => (s.host, s.isAuthenticated)));
      final api = ref.watch(kikoeruApiServiceProvider);
      final data = type == SearchType.va
          ? await api.getAllVas()
          : await api.getAllCircles();
      final items = List<Map<String, dynamic>>.from(data);
      items.sort((a, b) => _entityCount(b).compareTo(_entityCount(a)));
      return items;
    });

int _entityCount(Map<String, dynamic> item) =>
    int.tryParse('${item['count']}') ?? 0;

class _SearchSuggestion {
  const _SearchSuggestion(this.name, this.label, this.count);

  final String name;
  final String label;
  final int count;
}

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen>
    with AutomaticKeepAliveClientMixin {
  final _searchController = TextEditingController();
  final _conditionsScrollController = ScrollController(); // 用于搜索条件横向滚动
  final List<SearchCondition> _searchConditions = [];
  final FocusNode _searchFocusNode = FocusNode();
  var _nextConditionId = 0;

  SearchType _currentSearchType = SearchType.keyword;
  bool _isExcludeMode = false; // 是否处于反选（排除）模式
  double _minRate = 0;
  AgeRating _ageRating = AgeRating.all;
  SalesRange _salesRange = SalesRange.all;
  bool _showAdvancedFilters = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _conditionsScrollController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  String _tagLabel(String name, List<TagCatalogItem> tags) =>
      catalogTagLabel(name, tags, Localizations.localeOf(context));

  String? _resolveCanonicalTag(String input) {
    final catalog = ref.read(tagCatalogProvider);
    final tags = catalog.isLoading ? null : catalog.asData?.value;
    if (tags == null) return null;
    final normalized = input.trim().toLowerCase();
    for (final tag in tags) {
      if (tag.name.toLowerCase() == normalized) return tag.name;
    }
    for (final tag in tags) {
      if (TagSearchMatcher.tagMatchesTarget(
        tagName: tag.name,
        tagId: tag.id,
        targetName: input,
      )) {
        return tag.name;
      }
    }
    return null;
  }

  SearchCondition _condition(SearchType type, String value, bool exclude) =>
      SearchCondition(
        id: '${_nextConditionId++}',
        type: type,
        value: value,
        isExclude: exclude,
      );

  void _toggleTagCondition(String tagName, {bool? forceExclude}) {
    setState(() {
      final existingIdx = _searchConditions.indexWhere(
        (c) => c.type == SearchType.tag && c.value == tagName,
      );
      if (forceExclude != null) {
        if (existingIdx >= 0 &&
            _searchConditions[existingIdx].isExclude == forceExclude) {
          _searchConditions.removeAt(existingIdx);
        } else {
          if (existingIdx >= 0) _searchConditions.removeAt(existingIdx);
          _searchConditions.add(
            _condition(SearchType.tag, tagName, forceExclude),
          );
        }
        return;
      }
      if (existingIdx < 0) {
        _searchConditions.add(
          _condition(SearchType.tag, tagName, _isExcludeMode),
        );
      } else if (!_searchConditions[existingIdx].isExclude) {
        _searchConditions[existingIdx] = _condition(
          SearchType.tag,
          tagName,
          true,
        );
      } else {
        _searchConditions.removeAt(existingIdx);
      }
    });
    _scrollToLatestCondition();
  }

  void _toggleConditionExclude(SearchCondition condition) {
    final supportsExclude =
        condition.type == SearchType.tag ||
        condition.type == SearchType.va ||
        condition.type == SearchType.circle;
    if (!supportsExclude) return;
    setState(() {
      final idx = _searchConditions.indexWhere((c) => c.id == condition.id);
      if (idx < 0) return;
      _searchConditions[idx] = _condition(
        condition.type,
        condition.value,
        !condition.isExclude,
      );
    });
  }

  void _addSearchCondition({
    String? canonicalValue,
    bool? excludeOverride,
    bool allowKeywordFallback = false,
  }) {
    final input = (canonicalValue ?? _searchController.text).trim();
    if (input.isEmpty) {
      SnackBarUtil.showWarning(context, S.of(context).enterSearchContent);
      return;
    }
    final effectiveExclude = excludeOverride ?? _isExcludeMode;
    var effectiveType = _currentSearchType;
    String value = input;
    if (effectiveType == SearchType.tag) {
      final resolved = canonicalValue ?? _resolveCanonicalTag(input);
      if (resolved == null && allowKeywordFallback && !effectiveExclude) {
        effectiveType = SearchType.keyword;
      } else {
        value = resolved ?? input;
      }
    }
    setState(() {
      if (effectiveType == SearchType.tag) {
        _searchConditions.removeWhere(
          (condition) =>
              condition.type == SearchType.tag && condition.value == value,
        );
      }
      _searchConditions.add(
        _condition(effectiveType, value, effectiveExclude),
      );
      _searchController.clear();
      _isExcludeMode = false;
    });
    _searchFocusNode.unfocus();
    _scrollToLatestCondition();
  }

  void _scrollToLatestCondition() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_conditionsScrollController.hasClients) {
        _conditionsScrollController.animateTo(
          _conditionsScrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _browseTags() async {
    _searchFocusNode.unfocus();
    final currentTags = _searchConditions.where(
      (c) => c.type == SearchType.tag,
    );
    final selection = await TagPickerSheet.show(
      context,
      includedTags: {
        for (final c in currentTags)
          if (!c.isExclude) c.value,
      },
      excludedTags: {
        for (final c in currentTags)
          if (c.isExclude) c.value,
      },
    );
    if (!mounted || selection == null) return;
    setState(() {
      _searchConditions.removeWhere((c) => c.type == SearchType.tag);
      _searchConditions.addAll([
        for (final name in selection.includedTags)
          _condition(SearchType.tag, name, false),
        for (final name in selection.excludedTags)
          _condition(SearchType.tag, name, true),
      ]);
    });
    _scrollToLatestCondition();
  }

  List<Widget> _buildPopularTags(
    List<TagCatalogItem> tags,
    Locale locale,
    ThemeData theme,
  ) {
    return [
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('热门标签', style: theme.textTheme.titleSmall),
                Text(
                  '点按循环：包含 → 排除 → 取消（可与关键词同时生效）',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
          TextButton(onPressed: _browseTags, child: const Text('浏览全部 / 排除')),
        ],
      ),
      if (tags.isNotEmpty)
        Wrap(
          spacing: 6,
          children: [
            for (final tag in tags.take(10))
              TagSelectionChip(
                label: tag.labelFor(locale),
                included: _searchConditions.any(
                  (c) =>
                      c.type == SearchType.tag &&
                      c.value == tag.name &&
                      !c.isExclude,
                ),
                excluded: _searchConditions.any(
                  (c) =>
                      c.type == SearchType.tag &&
                      c.value == tag.name &&
                      c.isExclude,
                ),
                onTap: () => _toggleTagCondition(tag.name),
              ),
          ],
        ),
    ];
  }

  void _removeSearchCondition(String id) {
    setState(() {
      _searchConditions.removeWhere((condition) => condition.id == id);
    });
  }

  Future<void> _performSearch() async {
    if (_searchController.text.trim().isNotEmpty) {
      _addSearchCondition(allowKeywordFallback: true);
    }
    if (_searchConditions.isEmpty) {
      SnackBarUtil.showWarning(
        context,
        S.of(context).addAtLeastOneSearchCondition,
      );
      return;
    }

    // 构建搜索关键词
    List<String> searchParts = [];
    for (var condition in _searchConditions) {
      searchParts.add(condition.toSearchString());
    }

    // 添加高级筛选条件
    if (_minRate > 0) {
      searchParts.add('\$rate:${_minRate.toInt()}\$');
    }
    if (_ageRating != AgeRating.all && _ageRating.value.isNotEmpty) {
      searchParts.add('\$age:${_ageRating.value}\$');
    }
    if (_salesRange != SalesRange.all && _salesRange.value > 0) {
      searchParts.add('\$sell:${_salesRange.value}\$');
    }

    final searchKeyword = searchParts.join(' ');

    // 构建搜索条件列表用于显示
    final catalog = ref.read(tagCatalogProvider);
    final tags = catalog.isLoading
        ? const <TagCatalogItem>[]
        : catalog.asData?.value ?? const <TagCatalogItem>[];
    final searchParams = <String, dynamic>{
      'keyword': searchKeyword,
      'conditions': _searchConditions
          .map(
            (c) => {
              'type': c.type.localizedLabel(context),
              'value': c.value,
              if (c.type == SearchType.tag)
                'displayValue': _tagLabel(c.value, tags),
              'isExclude': c.isExclude,
            },
          )
          .toList(),
    };

    // 添加高级筛选显示
    if (_minRate > 0) {
      searchParams['minRate'] = _minRate;
    }
    if (_ageRating != AgeRating.all) {
      searchParams['ageRating'] = _ageRating.localizedLabel(context);
    }
    if (_salesRange != SalesRange.all) {
      searchParams['salesRange'] = _salesRange.localizedLabel(context);
    }

    // 构建可读的显示文本
    final displayParts = _searchConditions.map((c) {
      final prefix = c.isExclude ? '${S.of(context).excludeMode} ' : '';
      final value = c.type == SearchType.rjNumber
          ? 'RJ${c.value}'
          : c.type == SearchType.tag
          ? _tagLabel(c.value, tags)
          : c.value;
      return '$prefix${c.type.localizedLabel(context)}: $value';
    }).toList();
    final displayText = displayParts.join(', ');

    // 保存搜索历史
    ref
        .read(searchHistoryProvider.notifier)
        .addHistory(
          keyword: searchKeyword,
          displayText: displayText,
          searchParams: searchParams,
        );

    // 跳转到搜索结果页面
    if (mounted) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => SearchResultScreen(
            keyword: searchKeyword,
            searchTypeLabel: null, // 不使用单一标签
            searchParams: searchParams,
          ),
        ),
      );
    }
  }

  /// 从历史记录执行搜索
  void _searchFromHistory(SearchHistoryItem historyItem) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => SearchResultScreen(
          keyword: historyItem.keyword,
          searchTypeLabel: null,
          searchParams: historyItem.searchParams,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // 必须调用以保持状态
    final theme = Theme.of(context);
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final dockExtent = LiquidGlassDockScope.extentOf(context);
    final contentBottomPadding = 16 + dockExtent;
    return GestureDetector(
      // 点击任何地方（包括 AppBar）都取消焦点，关闭下拉框
      onTap: () {
        FocusScope.of(context).unfocus();
      },
      child: Scaffold(
        floatingActionButton: const DownloadFab(),
        appBar: ScrollableAppBar(
          title: Text(S.of(context).search, style: UiTextStyles.pageTitle),
          clipBehavior: Clip.none,
          actions: [
            // 筛选按钮移到右上角
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FloatingToolbarSurface(
                child: FloatingToolbarIconButton(
                  icon: _showAdvancedFilters
                      ? Icons.filter_alt
                      : Icons.filter_alt_outlined,
                  tooltip: S.of(context).filter,
                  isSelected: _showAdvancedFilters,
                  onPressed: () {
                    setState(() {
                      _showAdvancedFilters = !_showAdvancedFilters;
                      // 关闭高级筛选时重置参数为默认值
                      if (!_showAdvancedFilters) {
                        _minRate = 0;
                        _ageRating = AgeRating.all;
                        _salesRange = SalesRange.all;
                      }
                    });
                  },
                ),
              ),
            ),
          ],
        ),
        resizeToAvoidBottomInset: true, // 自动调整以避免键盘遮挡
        body: LiquidGlassDockMediaQuery(
          child: isLandscape
              ? Container(
                  color: theme.colorScheme.surface,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_showAdvancedFilters)
                        _buildAdvancedFiltersSidebar(theme),
                      Expanded(
                        flex: 8,
                        child: SingleChildScrollView(
                          child: Container(
                            padding: EdgeInsets.fromLTRB(
                              _showAdvancedFilters ? 8 : 16,
                              16,
                              16,
                              contentBottomPadding,
                            ),
                            color: theme.colorScheme.surface,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: _buildMainContentChildren(true),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : SingleChildScrollView(
                  child: Container(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      16,
                      16,
                      contentBottomPadding,
                    ),
                    color: theme.colorScheme.surface,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: _buildMainContentChildren(false),
                    ),
                  ),
                ),
        ),
      ), // Scaffold 的闭合
    ); // GestureDetector 的闭合
  }

  Widget _buildAdvancedFiltersSidebar(ThemeData theme) {
    return Flexible(
      flex: 4,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
        child: Card(
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        S.of(context).advancedFilter,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: S.of(context).close,
                        onPressed: () {
                          setState(() {
                            _showAdvancedFilters = false;
                            _minRate = 0;
                            _ageRating = AgeRating.all;
                            _salesRange = SalesRange.all;
                          });
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ..._buildAdvancedFilterSections(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildMainContentChildren(bool isLandscape) {
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context);
    final catalog = ref.watch(tagCatalogProvider);
    final tags = catalog.isLoading
        ? const <TagCatalogItem>[]
        : catalog.asData?.value ?? const <TagCatalogItem>[];
    final entityCatalog = switch (_currentSearchType) {
      SearchType.va || SearchType.circle => ref.watch(
        _searchEntitiesProvider(_currentSearchType),
      ),
      _ => null,
    };
    final entities =
        entityCatalog?.asData?.value ?? const <Map<String, dynamic>>[];
    final suggestionsLoading = _currentSearchType == SearchType.tag
        ? catalog.isLoading
        : entityCatalog?.isLoading ?? false;

    return [
      if (_searchConditions.isNotEmpty) ...[
        Text(S.of(context).filter, style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        SizedBox(
          height: 40,
          child: ListView.builder(
            controller: _conditionsScrollController,
            scrollDirection: Axis.horizontal,
            itemCount: _searchConditions.length,
            itemBuilder: (context, index) {
              final condition = _searchConditions[index];
              final displayValue = condition.type == SearchType.rjNumber
                  ? 'RJ${condition.value}'
                  : condition.type == SearchType.tag
                  ? catalogTagLabel(condition.value, tags, locale)
                  : condition.value;

              return Padding(
                padding: EdgeInsets.only(
                  right: index == _searchConditions.length - 1 ? 0 : 6,
                ),
                child: GestureDetector(
                  onTap: () => _toggleConditionExclude(condition),
                  child: SearchConditionChip(
                    avatar: Icon(
                      condition.isExclude
                          ? Icons.remove_circle_outline
                          : _getSearchTypeIcon(condition.type),
                      size: UiIconSize.small,
                    ),
                    label:
                        '${condition.isExclude ? "排除 " : ""}${condition.type.localizedLabel(context)}: $displayValue',
                    backgroundColor: condition.isExclude
                        ? theme.colorScheme.errorContainer
                        : theme.colorScheme.secondaryContainer,
                    onDeleted: () => _removeSearchCondition(condition.id),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
      ],
      FloatingToolbarSurface(
        padding: const EdgeInsets.all(4),
        child: SizedBox(
          height: 48,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: SearchType.values
                  .map((type) => _buildSearchTypeButton(type, theme))
                  .toList(),
            ),
          ),
        ),
      ),
      if (_currentSearchType == SearchType.tag ||
          _currentSearchType == SearchType.va ||
          _currentSearchType == SearchType.circle)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            children: [
              Icon(
                _isExcludeMode
                    ? Icons.remove_circle_outline
                    : Icons.info_outline,
                size: 14,
                color: _isExcludeMode
                    ? theme.colorScheme.error
                    : theme.colorScheme.primary,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  _isExcludeMode
                      ? '${S.of(context).excludeMode}: ${_currentSearchType.localizedLabel(context)}'
                      : S
                            .of(context)
                            .includeModeTapAgainHint(
                              _currentSearchType.localizedLabel(context),
                            ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: _isExcludeMode
                        ? theme.colorScheme.error
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      const SizedBox(height: 12),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: FloatingToolbarSurface(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child:
                  (_currentSearchType == SearchType.tag ||
                      _currentSearchType == SearchType.va ||
                      _currentSearchType == SearchType.circle)
                  ? RawAutocomplete<_SearchSuggestion>(
                      key: ValueKey(_currentSearchType),
                      focusNode: _searchFocusNode,
                      textEditingController: _searchController,
                      displayStringForOption: (option) => option.name,
                      optionsBuilder: (value) {
                        final query = value.text.trim().toLowerCase();
                        if (_currentSearchType == SearchType.tag) {
                          return tags
                              .where((tag) => tag.matches(query, locale))
                              .map(
                                (tag) => _SearchSuggestion(
                                  tag.name,
                                  tag.labelFor(locale),
                                  tag.count,
                                ),
                              );
                        }
                        return entities
                            .map((item) {
                              final name = (item['name'] ?? item['title'] ?? '')
                                  .toString();
                              return _SearchSuggestion(
                                name,
                                name,
                                _entityCount(item),
                              );
                            })
                            .where(
                              (item) =>
                                  item.name.isNotEmpty &&
                                  item.name.toLowerCase().contains(query),
                            );
                      },
                      optionsViewBuilder: (context, onSelected, options) {
                        final highlightedIndex =
                            AutocompleteHighlightedOption.of(context);
                        return Align(
                          alignment: Alignment.topLeft,
                          child: LiquidGlassPopupSurface(
                            maxHeight: 300,
                            child: ListView.builder(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              shrinkWrap: true,
                              itemCount: options.length,
                              itemBuilder: (context, index) {
                                final option = options.elementAt(index);
                                return Semantics(
                                  button: true,
                                  child: InkWell(
                                    key: ValueKey(option.name),
                                    onTap: () => onSelected(option),
                                    child: Container(
                                      color: highlightedIndex == index
                                          ? Theme.of(context).focusColor
                                          : null,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 8,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              '${option.label} (${option.count})',
                                            ),
                                          ),
                                          if (_currentSearchType ==
                                              SearchType.tag)
                                            IconButton(
                                              tooltip: '排除此标签',
                                              visualDensity:
                                                  VisualDensity.compact,
                                              icon: Icon(
                                                Icons.remove_circle_outline,
                                                size: 18,
                                                color: theme.colorScheme.error,
                                              ),
                                              onPressed: () =>
                                                  _addSearchCondition(
                                                    canonicalValue: option.name,
                                                    excludeOverride: true,
                                                  ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        );
                      },
                      onSelected: (option) =>
                          _addSearchCondition(canonicalValue: option.name),
                      fieldViewBuilder: (context, controller, focusNode, _) {
                        return TextField(
                          controller: controller,
                          focusNode: focusNode,
                          decoration: _searchInputDecoration(
                            theme,
                            suffixIcon: suggestionsLoading
                                ? const Padding(
                                    padding: EdgeInsets.all(12.0),
                                    child: SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                  )
                                : null,
                          ),
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _performSearch(),
                        );
                      },
                    )
                  : TextField(
                      controller: _searchController,
                      focusNode: _searchFocusNode,
                      decoration: _searchInputDecoration(theme),
                      keyboardType: _currentSearchType == SearchType.rjNumber
                          ? TextInputType.number
                          : TextInputType.text,
                      inputFormatters: _currentSearchType == SearchType.rjNumber
                          ? [FilteringTextInputFormatter.digitsOnly]
                          : null,
                      textInputAction: TextInputAction.done,
                      onChanged: (_) {
                        if (_currentSearchType == SearchType.keyword) {
                          setState(() {});
                        }
                      },
                      onSubmitted: (_) => _performSearch(),
                    ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 48,
            child: FilledButton.icon(
              onPressed: _addSearchCondition,
              icon: const Icon(Icons.add),
              label: Text(S.of(context).add),
              style: FilledButton.styleFrom(
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 18),
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      if (_currentSearchType == SearchType.keyword &&
          _searchController.text.trim().isNotEmpty &&
          tags.isNotEmpty) ...[
        () {
          final query = _searchController.text.trim();
          final matchedTags = tags
              .where((tag) => tag.matches(query, locale))
              .take(6)
              .toList(growable: false);
          if (matchedTags.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '关联标签（点按包含 / 再点排除，保留当前关键词同时生效）',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontSize: 11.5,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final tag in matchedTags)
                      TagSelectionChip(
                        label: '${tag.labelFor(locale)} (${tag.count})',
                        included: _searchConditions.any(
                          (c) =>
                              c.type == SearchType.tag &&
                              c.value == tag.name &&
                              !c.isExclude,
                        ),
                        excluded: _searchConditions.any(
                          (c) =>
                              c.type == SearchType.tag &&
                              c.value == tag.name &&
                              c.isExclude,
                        ),
                        onTap: () => _toggleTagCondition(tag.name),
                      ),
                  ],
                ),
              ],
            ),
          );
        }(),
      ],

      if (!isLandscape && _showAdvancedFilters) ...[
        const Divider(),
        const SizedBox(height: 8),
        ..._buildAdvancedFilterSections(),
      ],
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: _performSearch,
          icon: const Icon(Icons.search),
          label: Text(S.of(context).search),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
        ),
      ),
      const SizedBox(height: 20),
      ..._buildPopularTags(tags, locale, theme),
      // 搜索历史
      ..._buildSearchHistory(theme),
    ];
  }

  /// 构建搜索历史部分
  List<Widget> _buildSearchHistory(ThemeData theme) {
    final historyState = ref.watch(searchHistoryProvider);

    if (historyState.isLoading) {
      return [];
    }

    if (historyState.items.isEmpty) {
      return [];
    }

    return [
      const SizedBox(height: 24),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(S.of(context).searchHistory, style: theme.textTheme.titleSmall),
          TextButton.icon(
            onPressed: () {
              showCommonConfirmationDialog(
                context: context,
                title: S.of(context).clearSearchHistory,
                content: Text(S.of(context).clearSearchHistoryConfirm),
                confirmLabel: S.of(context).confirm,
                variant: ConfirmationDialogVariant.danger,
              ).then((confirmed) {
                if (confirmed) {
                  ref.read(searchHistoryProvider.notifier).clearHistory();
                }
              });
            },
            icon: const Icon(Icons.delete_outline, size: 18),
            label: Text(S.of(context).clear),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      ...historyState.items.take(10).map((item) {
        return Dismissible(
          key: Key(item.id),
          direction: DismissDirection.endToStart,
          background: Container(
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 16),
            color: theme.colorScheme.errorContainer,
            child: Icon(Icons.delete, color: theme.colorScheme.error),
          ),
          onDismissed: (_) {
            ref.read(searchHistoryProvider.notifier).removeHistory(item.id);
          },
          child: ListTile(
            leading: Icon(Icons.history, color: theme.colorScheme.outline),
            title: Text(
              item.displayText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              _formatTimestamp(item.timestamp),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
            trailing: IconButton(
              icon: const Icon(Icons.close, size: 18),
              onPressed: () {
                ref.read(searchHistoryProvider.notifier).removeHistory(item.id);
              },
              tooltip: S.of(context).delete,
            ),
            contentPadding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            onTap: () => _searchFromHistory(item),
          ),
        );
      }),
    ];
  }

  /// 格式化时间戳
  String _formatTimestamp(DateTime timestamp) {
    final now = DateTime.now();
    final diff = now.difference(timestamp);

    if (diff.inMinutes < 1) {
      return 'just now';
    } else if (diff.inHours < 1) {
      return '${diff.inMinutes}m ago';
    } else if (diff.inDays < 1) {
      return '${diff.inHours}h ago';
    } else if (diff.inDays < 7) {
      return '${diff.inDays}d ago';
    } else {
      return '${timestamp.month}/${timestamp.day}';
    }
  }

  Widget _buildSearchTypeButton(SearchType type, ThemeData theme) {
    final supportsExclude =
        type == SearchType.tag ||
        type == SearchType.va ||
        type == SearchType.circle;
    final isCurrentType = _currentSearchType == type;
    final isExcluded = isCurrentType && _isExcludeMode && supportsExclude;
    final colors = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Semantics(
        selected: isCurrentType,
        button: true,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(UiRadii.capsule),
            onTap: () {
              setState(() {
                if (isCurrentType && supportsExclude) {
                  _isExcludeMode = !_isExcludeMode;
                } else {
                  _currentSearchType = type;
                  _isExcludeMode = false;
                  _searchController.clear();
                }
              });
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              height: UiControlSize.compact,
              padding: const EdgeInsets.symmetric(horizontal: UiSpacing.medium),
              decoration: BoxDecoration(
                color: isCurrentType
                    ? (isExcluded
                          ? colors.errorContainer
                          : colors.primaryContainer)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(UiRadii.capsule),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isCurrentType) ...[
                    Icon(
                      isExcluded ? Icons.remove_circle_outline : Icons.check,
                      size: UiIconSize.standard,
                      color: isExcluded
                          ? colors.onErrorContainer
                          : colors.primary,
                    ),
                    const SizedBox(width: UiSpacing.small),
                  ],
                  Text(
                    type.localizedLabel(context),
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: isCurrentType
                          ? (isExcluded
                                ? colors.onErrorContainer
                                : colors.primary)
                          : colors.onSurfaceVariant,
                      fontWeight: isCurrentType
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _searchInputDecoration(
    ThemeData theme, {
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      hintText: _currentSearchType.localizedHint(context),
      prefixIcon: const Icon(Icons.search),
      prefixText: _currentSearchType == SearchType.rjNumber ? 'RJ' : null,
      prefixStyle: TextStyle(
        color: theme.colorScheme.onSurface,
        fontSize: 16,
        fontWeight: FontWeight.normal,
      ),
      suffixIcon: suffixIcon,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      filled: false,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
    );
  }

  InputDecoration _filterInputDecoration(
    ThemeData theme, {
    required String labelText,
    required Widget prefixIcon,
  }) {
    return InputDecoration(
      labelText: labelText,
      prefixIcon: prefixIcon,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      filled: false,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
      labelStyle: theme.textTheme.labelMedium,
    );
  }

  List<Widget> _buildAdvancedFilterSections() {
    final theme = Theme.of(context);
    final filterValueStyle = theme.textTheme.labelLarge?.copyWith(
      color: theme.colorScheme.onSurface,
      fontWeight: FontWeight.w500,
    );
    final authState = ref.watch(authProvider);
    final isOfficialServer = ServerUtils.isOfficialServer(authState.host);

    return [
      if (isOfficialServer) ...[
        Row(
          children: [
            const Icon(Icons.star, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${S.of(context).minRating}: ${S.of(context).minRatingStars(_minRate.toStringAsFixed(2))}',
                    style: theme.textTheme.bodyMedium,
                  ),
                  Slider(
                    value: _minRate,
                    min: 0,
                    max: 5,
                    divisions: 20,
                    label: _minRate.toStringAsFixed(2),
                    onChanged: (value) => setState(() => _minRate = value),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
      ],
      Row(
        children: [
          Expanded(
            child: FloatingToolbarSurface(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: LiquidGlassDropdownButtonFormField<AgeRating>(
                initialValue: _ageRating,
                decoration: _filterInputDecoration(
                  theme,
                  labelText: S.of(context).ageRatingLabel,
                  prefixIcon: const Icon(Icons.shield),
                ),
                items: AgeRating.values
                    .where(
                      (rating) => isOfficialServer || rating != AgeRating.r15,
                    )
                    .map((rating) {
                      return DropdownMenuItem(
                        value: rating,
                        child: Text(
                          rating.localizedLabel(context),
                          style: filterValueStyle,
                        ),
                      );
                    })
                    .toList(),
                style: filterValueStyle,
                onChanged: (value) =>
                    setState(() => _ageRating = value ?? AgeRating.all),
              ),
            ),
          ),
          if (isOfficialServer) ...[
            const SizedBox(width: 12),
            Expanded(
              child: FloatingToolbarSurface(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: LiquidGlassDropdownButtonFormField<SalesRange>(
                  initialValue: _salesRange,
                  decoration: _filterInputDecoration(
                    theme,
                    labelText: S.of(context).salesLabel,
                    prefixIcon: const Icon(Icons.trending_up),
                  ),
                  items: SalesRange.values.map((range) {
                    return DropdownMenuItem(
                      value: range,
                      child: Text(
                        range == SalesRange.all
                            ? S.of(context).salesRangeAll
                            : range.label,
                        style: filterValueStyle,
                      ),
                    );
                  }).toList(),
                  style: filterValueStyle,
                  onChanged: (value) =>
                      setState(() => _salesRange = value ?? SalesRange.all),
                ),
              ),
            ),
          ],
        ],
      ),
      const SizedBox(height: 12),
    ];
  }

  IconData _getSearchTypeIcon(SearchType type) {
    switch (type) {
      case SearchType.keyword:
        return Icons.search;
      case SearchType.rjNumber:
        return Icons.tag;
      case SearchType.tag:
        return Icons.label;
      case SearchType.circle:
        return Icons.group;
      case SearchType.va:
        return Icons.person;
    }
  }
}
