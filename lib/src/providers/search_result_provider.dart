import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:equatable/equatable.dart';

import '../models/work.dart';
import '../services/kikoeru_api_service.dart' hide kikoeruApiServiceProvider;
import '../providers/works_provider.dart';
import '../models/sort_options.dart';
import 'auth_provider.dart';
import 'settings_provider.dart';
import 'subtitle_library_provider.dart';
import '../utils/subtitle_filter.dart';
import '../utils/tag_search_matcher.dart';
import '../utils/paged_collection.dart';
import '../utils/persistent_enum_preference.dart';

// Layout types for search results
enum SearchLayoutType { list, smallGrid, bigGrid }

// Extension to convert SearchLayoutType to LayoutType
extension SearchLayoutTypeExtension on SearchLayoutType {
  LayoutType toWorksLayoutType() {
    switch (this) {
      case SearchLayoutType.list:
        return LayoutType.list;
      case SearchLayoutType.smallGrid:
        return LayoutType.smallGrid;
      case SearchLayoutType.bigGrid:
        return LayoutType.bigGrid;
    }
  }
}

// Search result state
class SearchResultState extends Equatable {
  static const _unchanged = Object();

  final List<Work> works;
  final List<Work> rawWorks;
  final bool isLoading;
  final bool isRefreshing;
  final bool isLoadingMore;
  final String? error;
  final String? loadMoreError;
  final int currentPage;
  final int totalCount;
  final bool hasMore;
  final bool canScanMore;
  final SearchLayoutType layoutType;
  final SortOrder sortOption;
  final SortDirection sortDirection;
  final int subtitleFilter;
  final int basePageSize; // 用户设置的基础分页大小
  final String keyword;
  final Map<String, dynamic>? searchParams;

  // 实际使用的分页大小（字幕筛选时翻倍）
  int get pageSize => SubtitleFilterMode.fromValue(subtitleFilter).isActive
      ? basePageSize * 2
      : basePageSize;

  const SearchResultState({
    this.works = const [],
    this.rawWorks = const [],
    this.isLoading = false,
    this.isRefreshing = false,
    this.isLoadingMore = false,
    this.error,
    this.loadMoreError,
    this.currentPage = 1,
    this.totalCount = 0,
    this.hasMore = true,
    this.canScanMore = false,
    this.layoutType = SearchLayoutType.bigGrid,
    this.sortOption = SortOrder.release,
    this.sortDirection = SortDirection.desc,
    this.subtitleFilter = 0,
    this.basePageSize = 40,
    this.keyword = '',
    this.searchParams,
  });

  SearchResultState copyWith({
    List<Work>? works,
    List<Work>? rawWorks,
    bool? isLoading,
    bool? isRefreshing,
    bool? isLoadingMore,
    String? error,
    String? loadMoreError,
    int? currentPage,
    int? totalCount,
    bool? hasMore,
    bool? canScanMore,
    SearchLayoutType? layoutType,
    SortOrder? sortOption,
    SortDirection? sortDirection,
    int? subtitleFilter,
    int? basePageSize,
    String? keyword,
    Object? searchParams = _unchanged,
  }) {
    return SearchResultState(
      works: works ?? this.works,
      rawWorks: rawWorks ?? this.rawWorks,
      isLoading: isLoading ?? this.isLoading,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      error: error,
      loadMoreError: loadMoreError,
      currentPage: currentPage ?? this.currentPage,
      totalCount: totalCount ?? this.totalCount,
      hasMore: hasMore ?? this.hasMore,
      canScanMore: canScanMore ?? this.canScanMore,
      layoutType: layoutType ?? this.layoutType,
      sortOption: sortOption ?? this.sortOption,
      sortDirection: sortDirection ?? this.sortDirection,
      subtitleFilter: subtitleFilter ?? this.subtitleFilter,
      basePageSize: basePageSize ?? this.basePageSize,
      keyword: keyword ?? this.keyword,
      searchParams: identical(searchParams, _unchanged)
          ? this.searchParams
          : searchParams as Map<String, dynamic>?,
    );
  }

  @override
  List<Object?> get props => [
    works,
    rawWorks,
    isLoading,
    isRefreshing,
    isLoadingMore,
    error,
    loadMoreError,
    currentPage,
    totalCount,
    hasMore,
    canScanMore,
    layoutType,
    sortOption,
    sortDirection,
    subtitleFilter,
    basePageSize,
    keyword,
    searchParams,
  ];
}

// Search result notifier
class SearchResultNotifier extends StateNotifier<SearchResultState> {
  static const String layoutPreferenceKey = 'search_result_layout_type';

  final KikoeruApiService _apiService;
  final Ref _ref;
  final PagedRequestGate _requestGate = PagedRequestGate();
  final _layoutPreference = PersistentEnumPreference<SearchLayoutType>(
    key: layoutPreferenceKey,
    values: SearchLayoutType.values,
    fallback: SearchLayoutType.bigGrid,
  );

  SearchResultNotifier(this._apiService, this._ref, {int initialPageSize = 20})
    : super(SearchResultState(basePageSize: initialPageSize)) {
    _loadLayoutPreference();
  }

  Future<void> _loadLayoutPreference() async {
    final layoutType = await _layoutPreference.load();
    if (!mounted || layoutType == null || layoutType == state.layoutType) {
      return;
    }
    state = state.copyWith(
      layoutType: layoutType,
      error: state.error,
      loadMoreError: state.loadMoreError,
    );
  }

  Future<void> initializeSearch({
    required String keyword,
    Map<String, dynamic>? searchParams,
  }) async {
    state = state.copyWith(
      keyword: keyword,
      searchParams: searchParams,
      currentPage: 1,
      totalCount: 0,
      hasMore: true,
      works: [],
      rawWorks: [],
    );
    await loadResults(targetPage: 1, supersede: true);
  }

  void updatePageSize(int newSize) {
    if (state.basePageSize == newSize) return;
    state = state.copyWith(basePageSize: newSize);
    // 如果当前有搜索内容，刷新列表
    if (state.keyword.isNotEmpty || state.searchParams != null) {
      refresh();
    }
  }

  Future<void> loadResults({
    int? targetPage,
    bool append = false,
    bool supersede = false,
  }) async {
    final requestToken = _requestGate.begin(supersede: supersede);
    if (requestToken == null) return;

    final request = state;
    final pageSize = request.pageSize;
    var page = targetPage ?? (append ? request.currentPage + 1 : 1);
    final vaId = request.searchParams?['vaId'];
    final tagId = request.searchParams?['tagId'];
    final parsedQuery = ParsedSearchQuery.parse(request.keyword);
    final useSingleTagEndpoint =
        tagId != null &&
        !parsedQuery.hasKeywords &&
        !parsedQuery.hasExclusions &&
        parsedQuery.includedTags.length <= 1;
    var rawWorks = append ? request.rawWorks : const <Work>[];
    final existingIds = append
        ? request.works.map((work) => work.id).toSet()
        : const <int>{};
    var loadedPages = 0;

    state = state.copyWith(
      isLoading: true,
      isRefreshing: !append,
      isLoadingMore: append,
      canScanMore: false,
    );

    try {
      var hasNewResults = false;
      do {
        Map<String, dynamic> result;
        if (vaId != null) {
          result = await _apiService.getWorksByVa(
            vaId: vaId,
            page: page,
            pageSize: pageSize,
            order: request.sortOption.value,
            sort: request.sortDirection.value,
            subtitle: 0,
          );
        } else if (useSingleTagEndpoint) {
          result = await _apiService.getWorksByTag(
            tagId: tagId,
            page: page,
            pageSize: pageSize,
            order: request.sortOption.value,
            sort: request.sortDirection.value,
            subtitle: 0,
          );
        } else {
          result = await _apiService.searchWorks(
            keyword: request.keyword,
            page: page,
            pageSize: pageSize,
            order: request.sortOption.value,
            sort: request.sortDirection.value,
            subtitle: 0,
          );
        }
        if (!mounted || !_requestGate.isCurrent(requestToken)) return;

        final pageWorks = (result['works'] as List).map(
          (json) => Work.fromJson(json),
        );
        final entries = pageWorks.toList();
        rawWorks = mergePagedItems(
          existing: rawWorks,
          incoming: entries,
          idOf: (work) => work.id,
        );
        final filteredWorks = _filterWorks(
          rawWorks,
          _ref.read(blockedItemsProvider),
        );
        final pagination = result['pagination'] as Map?;
        final count = int.tryParse('${pagination?['totalCount']}');
        final hasMore =
            entries.isNotEmpty &&
            (count != null && count > 0
                ? rawWorks.length < count && page * pageSize < count
                : entries.length >= pageSize);
        hasNewResults = filteredWorks.any(
          (work) => !existingIds.contains(work.id),
        );
        loadedPages++;
        state = state.copyWith(
          works: filteredWorks,
          rawWorks: rawWorks,
          currentPage: page,
          totalCount: count ?? rawWorks.length,
          hasMore: hasMore,
        );
        page++;
      } while (state.hasMore && !hasNewResults && loadedPages < 5);

      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        isLoadingMore: false,
        canScanMore: state.hasMore && !hasNewResults,
      );
    } catch (e) {
      if (!mounted || !_requestGate.isCurrent(requestToken)) return;
      final retryMore = append || loadedPages > 0;
      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        isLoadingMore: false,
        error: retryMore ? null : e.toString(),
        loadMoreError: retryMore ? e.toString() : null,
      );
    } finally {
      _requestGate.complete(requestToken);
    }
  }

  void reapplyFilters() {
    final blockedItems = _ref.read(blockedItemsProvider);
    final filteredWorks = _filterWorks(state.rawWorks, blockedItems);
    state = state.copyWith(works: filteredWorks);
  }

  List<Work> _filterWorks(List<Work> works, BlockedItemsState blockedItems) {
    // 获取本地字幕库的作品ID
    final localSubtitleIds = _ref.read(subtitleLibraryProvider);
    final subtitleFilter = state.subtitleFilter;

    final subtitleFilteredWorks = filterWorksBySubtitleMode(
      works,
      localSubtitleIds,
      subtitleFilter,
    );
    final parsedQuery = ParsedSearchQuery.parse(state.keyword);

    return subtitleFilteredWorks.where((work) {
      if (!parsedQuery.passesExclusions(work)) return false;
      // Check tags
      if (work.tags != null) {
        for (final tag in work.tags!) {
          if (blockedItems.tags.contains(tag.name)) return false;
        }
      }
      // Check CVs
      if (work.vas != null) {
        for (final va in work.vas!) {
          if (blockedItems.cvs.contains(va.name)) return false;
        }
      }
      // Check Circle
      if (work.name != null && blockedItems.circles.contains(work.name)) {
        return false;
      }
      return true;
    }).toList();
  }

  Future<void> refresh() => loadResults(targetPage: 1, supersede: true);

  Future<void> loadMore() async {
    if (state.isLoading || !state.hasMore) return;
    await loadResults(append: true);
  }

  void toggleLayoutType() {
    final nextLayout = switch (state.layoutType) {
      SearchLayoutType.bigGrid => SearchLayoutType.smallGrid,
      SearchLayoutType.smallGrid => SearchLayoutType.list,
      SearchLayoutType.list => SearchLayoutType.bigGrid,
    };
    state = state.copyWith(layoutType: nextLayout);
    unawaited(_layoutPreference.save(nextLayout));
  }

  bool get isSubtitleFilterActive =>
      SubtitleFilterMode.fromValue(state.subtitleFilter).isActive;

  void toggleSubtitleFilter() {
    final filter = SubtitleFilterMode.fromValue(state.subtitleFilter).next;
    state = state.copyWith(
      subtitleFilter: filter.value,
      currentPage: 1,
      works: [],
      rawWorks: [],
    );
    unawaited(refresh());
  }

  void updateSort(SortOrder option, SortDirection direction) {
    state = state.copyWith(
      sortOption: option,
      sortDirection: direction,
      currentPage: 1,
      works: [],
      rawWorks: [],
    );
    refresh();
  }
}

// Provider
final searchResultProvider =
    StateNotifierProvider<SearchResultNotifier, SearchResultState>((ref) {
      final apiService = ref.watch(kikoeruApiServiceProvider);
      final pageSize = ref.read(pageSizeProvider);
      final notifier = SearchResultNotifier(
        apiService,
        ref,
        initialPageSize: pageSize,
      );

      ref.listen(pageSizeProvider, (previous, next) {
        if (previous != next) {
          notifier.updatePageSize(next);
        }
      });

      // 监听屏蔽列表变化，重新过滤
      ref.listen(blockedItemsProvider, (previous, next) {
        if (previous != next) {
          notifier.reapplyFilters();
        }
      });

      // 监听本地字幕库变化，当字幕筛选开启时重新过滤
      ref.listen(subtitleLibraryProvider, (previous, next) {
        if (previous != next && notifier.isSubtitleFilterActive) {
          notifier.reapplyFilters();
        }
      });

      return notifier;
    });
