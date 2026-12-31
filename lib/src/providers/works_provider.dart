import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:equatable/equatable.dart';

import '../models/work.dart';
import '../services/kikoeru_api_service.dart' hide kikoeruApiServiceProvider;
import '../services/log_service.dart';
import 'auth_provider.dart';
import 'settings_provider.dart';
import '../models/sort_options.dart';
import 'subtitle_library_provider.dart';
import '../utils/age_rating.dart';
import '../utils/subtitle_filter.dart';
import '../utils/tag_search_matcher.dart';
import '../utils/paged_collection.dart';
import '../utils/persistent_enum_preference.dart';

final _log = LogService.instance;

// Display mode - 展示模式
enum DisplayMode {
  all('all', '全部作品'),
  popular('popular', '热门推荐'),
  recommended('recommended', '推荐');

  const DisplayMode(this.value, this.label);
  final String value;
  final String label;
}

// Layout types - 参考原始代码的三种布局
enum LayoutType {
  list, // 列表布局
  smallGrid, // 小网格布局 (3列)
  bigGrid, // 大网格布局 (2列)
}

enum WorksDurationFilter {
  all('不限时长'),
  under30m('30分钟内'),
  between30And90m('30–90分钟'),
  over90m('90分钟以上');

  const WorksDurationFilter(this.label);

  final String label;

  bool matches(int? durationSeconds) => switch (this) {
    all => true,
    under30m =>
      durationSeconds != null && durationSeconds > 0 && durationSeconds < 1800,
    between30And90m =>
      durationSeconds != null &&
          durationSeconds >= 1800 &&
          durationSeconds <= 5400,
    over90m => durationSeconds != null && durationSeconds > 5400,
  };
}

class WorksModeSnapshot extends Equatable {
  static const _noValue = Object();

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
  final bool isLastPage;
  final int? loadedPageSize;
  final String serverQuery;
  final int serverSubtitle;
  final bool usesLocalFallback;
  final bool canScanMore;

  const WorksModeSnapshot({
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
    this.isLastPage = false,
    this.loadedPageSize,
    this.serverQuery = '',
    this.serverSubtitle = 0,
    this.usesLocalFallback = false,
    this.canScanMore = false,
  });

  WorksModeSnapshot copyWith({
    List<Work>? works,
    List<Work>? rawWorks,
    bool? isLoading,
    bool? isRefreshing,
    bool? isLoadingMore,
    Object? error = _noValue,
    Object? loadMoreError = _noValue,
    int? currentPage,
    int? totalCount,
    bool? hasMore,
    bool? isLastPage,
    int? loadedPageSize,
    String? serverQuery,
    int? serverSubtitle,
    bool? usesLocalFallback,
    bool? canScanMore,
  }) {
    return WorksModeSnapshot(
      works: works ?? this.works,
      rawWorks: rawWorks ?? this.rawWorks,
      isLoading: isLoading ?? this.isLoading,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      error: error == _noValue ? this.error : error as String?,
      loadMoreError: loadMoreError == _noValue
          ? this.loadMoreError
          : loadMoreError as String?,
      currentPage: currentPage ?? this.currentPage,
      totalCount: totalCount ?? this.totalCount,
      hasMore: hasMore ?? this.hasMore,
      isLastPage: isLastPage ?? this.isLastPage,
      loadedPageSize: loadedPageSize ?? this.loadedPageSize,
      serverQuery: serverQuery ?? this.serverQuery,
      serverSubtitle: serverSubtitle ?? this.serverSubtitle,
      usesLocalFallback: usesLocalFallback ?? this.usesLocalFallback,
      canScanMore: canScanMore ?? this.canScanMore,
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
    isLastPage,
    loadedPageSize,
    serverQuery,
    serverSubtitle,
    usesLocalFallback,
    canScanMore,
  ];
}

// Works state
class WorksState extends Equatable {
  static const _noValue = Object();

  final LayoutType layoutType;
  final SortOrder sortOption;
  final SortDirection sortDirection;
  final DisplayMode displayMode;
  final int subtitleFilter; // 0: 全部, 1: 有字幕
  final AgeRatingLevel? ageFilter;
  final WorksDurationFilter durationFilter;
  final Set<String> selectedQuickTags;
  final Set<String> excludedTags;
  final String keywordFilter;
  final bool localSubtitleOnly;
  final int basePageSize; // 用户设置的基础分页大小
  final Map<DisplayMode, WorksModeSnapshot> modeStates;

  int get activeFilterCount =>
      (subtitleFilter != 0 ? 1 : 0) +
      (localSubtitleOnly ? 1 : 0) +
      (ageFilter != null ? 1 : 0) +
      (durationFilter != WorksDurationFilter.all ? 1 : 0) +
      (keywordFilter.isNotEmpty ? 1 : 0) +
      selectedQuickTags.length +
      excludedTags.length;

  bool get hasActiveFilters => activeFilterCount > 0;

  int get pageSize => hasActiveFilters ? basePageSize * 2 : basePageSize;

  WorksState({
    this.layoutType = LayoutType.bigGrid, // 默认大网格布局
    this.sortOption = SortOrder.release,
    this.sortDirection = SortDirection.desc,
    this.displayMode = DisplayMode.all, // 默认显示全部作品
    this.subtitleFilter = 0, // 默认显示全部
    this.ageFilter,
    this.durationFilter = WorksDurationFilter.all,
    Set<String> selectedQuickTags = const {},
    Set<String> excludedTags = const {},
    this.keywordFilter = '',
    this.localSubtitleOnly = false,
    this.basePageSize = 40, // 全部模式每页40条
    Map<DisplayMode, WorksModeSnapshot>? modeStates,
  }) : selectedQuickTags = Set.unmodifiable(selectedQuickTags),
       excludedTags = Set.unmodifiable(excludedTags),
       modeStates = modeStates ?? _createInitialModeStates();

  WorksState copyWith({
    LayoutType? layoutType,
    SortOrder? sortOption,
    SortDirection? sortDirection,
    DisplayMode? displayMode,
    int? subtitleFilter,
    Object? ageFilter = _noValue,
    WorksDurationFilter? durationFilter,
    Set<String>? selectedQuickTags,
    Set<String>? excludedTags,
    String? keywordFilter,
    bool? localSubtitleOnly,
    int? basePageSize,
    Map<DisplayMode, WorksModeSnapshot>? modeStates,
  }) {
    return WorksState(
      layoutType: layoutType ?? this.layoutType,
      sortOption: sortOption ?? this.sortOption,
      sortDirection: sortDirection ?? this.sortDirection,
      displayMode: displayMode ?? this.displayMode,
      subtitleFilter: subtitleFilter ?? this.subtitleFilter,
      ageFilter: identical(ageFilter, _noValue)
          ? this.ageFilter
          : ageFilter as AgeRatingLevel?,
      durationFilter: durationFilter ?? this.durationFilter,
      selectedQuickTags: selectedQuickTags ?? this.selectedQuickTags,
      excludedTags: excludedTags ?? this.excludedTags,
      keywordFilter: keywordFilter ?? this.keywordFilter,
      localSubtitleOnly: localSubtitleOnly ?? this.localSubtitleOnly,
      basePageSize: basePageSize ?? this.basePageSize,
      modeStates: modeStates ?? this.modeStates,
    );
  }

  WorksModeSnapshot get _currentModeState =>
      modeStates[displayMode] ?? const WorksModeSnapshot();

  List<Work> get works => _currentModeState.works;
  List<Work> get rawWorks => _currentModeState.rawWorks;
  bool get isLoading => _currentModeState.isLoading;
  bool get isRefreshing => _currentModeState.isRefreshing;
  bool get isLoadingMore => _currentModeState.isLoadingMore;
  String? get error => _currentModeState.error;
  String? get loadMoreError => _currentModeState.loadMoreError;
  int get currentPage => _currentModeState.currentPage;
  int get totalCount => _currentModeState.totalCount;
  bool get hasMore => _currentModeState.hasMore;
  bool get isLastPage => _currentModeState.isLastPage;
  bool get canScanMore => _currentModeState.canScanMore;

  static Map<DisplayMode, WorksModeSnapshot> _createInitialModeStates() {
    return {
      for (final mode in DisplayMode.values) mode: const WorksModeSnapshot(),
    };
  }

  @override
  List<Object?> get props => [
    layoutType,
    sortOption,
    sortDirection,
    displayMode,
    subtitleFilter,
    ageFilter,
    durationFilter,
    selectedQuickTags,
    excludedTags,
    keywordFilter,
    localSubtitleOnly,
    basePageSize,
    modeStates,
  ];
}

// Works notifier
class WorksNotifier extends StateNotifier<WorksState> {
  static const String layoutPreferenceKey = 'works_layout_type';

  final KikoeruApiService _apiService;
  final Ref _ref;
  final _layoutPreference = PersistentEnumPreference<LayoutType>(
    key: layoutPreferenceKey,
    values: LayoutType.values,
    fallback: LayoutType.bigGrid,
  );
  final Map<DisplayMode, PagedRequestGate> _requestGates = {
    for (final mode in DisplayMode.values) mode: PagedRequestGate(),
  };

  WorksNotifier(
    this._apiService,
    this._ref, {
    int initialPageSize = 40,
    SortOrder initialSortOption = SortOrder.release,
    SortDirection initialSortDirection = SortDirection.desc,
  }) : super(
         WorksState(
           basePageSize: initialPageSize,
           sortOption: initialSortOption,
           sortDirection: initialSortDirection,
         ),
       ) {
    _loadLayoutPreference();
  }

  Future<void> _loadLayoutPreference() async {
    final layoutType = await _layoutPreference.load();
    if (!mounted || layoutType == null || layoutType == state.layoutType) {
      return;
    }
    state = state.copyWith(layoutType: layoutType);
  }

  WorksModeSnapshot _getModeState(DisplayMode mode) {
    return state.modeStates[mode] ?? const WorksModeSnapshot();
  }

  void _updateModeState(
    DisplayMode mode,
    WorksModeSnapshot Function(WorksModeSnapshot current) updater,
  ) {
    final updatedStates = Map<DisplayMode, WorksModeSnapshot>.from(
      state.modeStates,
    );
    final currentSnapshot = _getModeState(mode);
    updatedStates[mode] = updater(currentSnapshot);
    state = state.copyWith(modeStates: updatedStates);
  }

  void _updateActiveModeState(
    WorksModeSnapshot Function(WorksModeSnapshot current) updater,
  ) {
    _updateModeState(state.displayMode, updater);
  }

  void updatePageSize(int newSize) {
    if (state.basePageSize == newSize) return;
    state = state.copyWith(basePageSize: newSize);
    _invalidateModeCaches(keep: state.displayMode);
    unawaited(refresh());
  }

  static String _serverQuery(WorksState filters) {
    final age = switch (filters.ageFilter) {
      AgeRatingLevel.general => 'general',
      AgeRatingLevel.r15 => 'r15',
      AgeRatingLevel.r18 => 'adult',
      _ => null,
    };
    final keyword = filters.keywordFilter.trim();
    return [
      if (keyword.isNotEmpty) keyword,
      for (final tag in filters.selectedQuickTags) '\$tag:$tag\$',
      for (final tag in filters.excludedTags) '\$-tag:$tag\$',
      if (age != null) '\$age:$age\$',
    ].join(' ');
  }

  static int _serverSubtitle(WorksState filters) =>
      filters.localSubtitleOnly ? 0 : filters.subtitleFilter;

  Future<void> loadWorks({
    bool refresh = false,
    int? targetPage,
    bool append = false,
    bool supersede = false,
  }) async {
    final filters = state;
    final mode = filters.displayMode;
    final isAllMode = mode == DisplayMode.all;
    final initial = _getModeState(mode);
    final requestGate = _requestGates[mode]!;
    final requestToken = requestGate.begin(supersede: supersede || refresh);
    if (requestToken == null) return;

    final shouldAppend = append && !refresh;
    var page = refresh
        ? 1
        : targetPage ?? (shouldAppend ? initial.currentPage + 1 : 1);
    var snapshot = initial;
    var rawWorks = shouldAppend ? initial.rawWorks : const <Work>[];
    final initialIds = shouldAppend
        ? initial.works.map((work) => work.id).toSet()
        : const <int>{};
    final pageSize = shouldAppend
        ? initial.loadedPageSize ?? filters.pageSize
        : filters.pageSize;
    final query = isAllMode ? _serverQuery(filters) : '';
    final subtitle = isAllMode ? _serverSubtitle(filters) : 0;
    var usesLocalFallback = shouldAppend && initial.usesLocalFallback;
    final sort = filters.sortOption == SortOrder.nsfw
        ? 'asc'
        : filters.sortDirection.value;
    final order = filters.sortOption.value;
    var requests = 0;
    var addedVisible = 0;
    var loadedPages = 0;
    final isCustomServer = !_apiService.isOfficialServer;

    Future<Map<String, dynamic>> fetchPage() {
      requests++;
      if (mode == DisplayMode.popular) {
        return _apiService.getPopularWorks(
          page: page,
          pageSize: pageSize,
          subtitle: subtitle,
        );
      }
      if (mode == DisplayMode.recommended) {
        final recommender = _ref
            .read(authProvider)
            .currentUser
            ?.recommenderUuid;
        return _apiService.getRecommendedWorks(
          recommenderUuid:
              recommender ?? '766cc58d-7f1e-4958-9a93-913400f378dc',
          page: page,
          pageSize: pageSize,
          subtitle: subtitle,
        );
      }
      if (query.isNotEmpty && !usesLocalFallback) {
        return _apiService.searchWorks(
          keyword: query,
          page: page,
          pageSize: pageSize,
          order: order,
          sort: sort,
          subtitle: subtitle,
        );
      }
      return _apiService.getWorks(
        page: page,
        pageSize: pageSize,
        order: order,
        sort: sort,
        subtitle: subtitle,
      );
    }

    bool isCurrent() => mounted && requestGate.isCurrent(requestToken);

    snapshot = snapshot.copyWith(
      isLoading: true,
      isRefreshing: !shouldAppend,
      isLoadingMore: shouldAppend,
      canScanMore: false,
      error: null,
      loadMoreError: null,
    );
    _updateModeState(mode, (_) => snapshot);

    try {
      var droppedWorks = false;
      do {
        Map<String, dynamic> response;
        try {
          response = await fetchPage();
        } on KikoeruApiException {
          if (!isCurrent()) return;
          // Keep server offsets consistent once the first page is committed.
          if (requests != 1 ||
              shouldAppend ||
              query.isEmpty ||
              !isCustomServer) {
            rethrow;
          }
          usesLocalFallback = true;
          response = await fetchPage();
        }
        if (!isCurrent()) return;

        final pageWorks = (response['works'] as List)
            .map((json) => Work.fromJson(json as Map<String, dynamic>))
            .toList();
        final pagination = response['pagination'] as Map?;
        final count = int.tryParse('${pagination?['totalCount']}');
        final hasMore =
            pageWorks.isNotEmpty &&
            (count != null && count > 0
                ? page * pageSize < count
                : pageWorks.length >= pageSize);
        rawWorks = mergePagedItems(
          existing: rawWorks,
          incoming: pageWorks,
          idOf: (work) => work.id,
        );
        final blockedItems = _ref.read(blockedItemsProvider);
        final filteredWorks = _filterWorks(
          rawWorks,
          blockedItems,
          serverQuery: usesLocalFallback ? '' : query,
          serverSubtitle: subtitle,
        );
        addedVisible = filteredWorks
            .where((work) => !initialIds.contains(work.id))
            .length;
        droppedWorks =
            rawWorks.length != filteredWorks.length ||
            state.durationFilter != WorksDurationFilter.all ||
            state.localSubtitleOnly ||
            state.ageFilter == AgeRatingLevel.unknown ||
            (isCustomServer && state.ageFilter == AgeRatingLevel.r15);
        snapshot = snapshot.copyWith(
          works: filteredWorks,
          rawWorks: rawWorks,
          totalCount: count ?? rawWorks.length,
          currentPage: page,
          hasMore: hasMore,
          isLastPage: !hasMore && filteredWorks.isNotEmpty,
          loadedPageSize: pageSize,
          serverQuery: query,
          serverSubtitle: subtitle,
          usesLocalFallback: usesLocalFallback,
        );
        loadedPages++;
        page++;
      } while ((refresh || shouldAppend || targetPage == null) &&
          droppedWorks &&
          addedVisible < 12 &&
          snapshot.hasMore &&
          requests < 5);

      _updateModeState(
        mode,
        (_) => snapshot.copyWith(
          isLoading: false,
          isRefreshing: false,
          isLoadingMore: false,
          canScanMore:
              snapshot.hasMore &&
              (requests >= 5 && addedVisible < 12 ||
                  shouldAppend && addedVisible == 0),
        ),
      );
    } catch (e) {
      if (!isCurrent()) return;
      _log.captureOutput('Failed to load works: $e');
      final message = '加载失败: $e';
      final retryMore = shouldAppend || loadedPages > 0;
      _updateModeState(
        mode,
        (_) => snapshot.copyWith(
          isLoading: false,
          isRefreshing: false,
          isLoadingMore: false,
          error: retryMore ? null : message,
          loadMoreError: retryMore ? message : null,
        ),
      );
    } finally {
      requestGate.complete(requestToken);
    }
  }

  Future<void> refresh({bool resetPage = true}) => loadWorks(refresh: true);

  Future<void> loadMore() async {
    final snapshot = _getModeState(state.displayMode);
    if (snapshot.isLoading || !snapshot.hasMore) return;
    if (snapshot.loadedPageSize == null) {
      await loadWorks(refresh: true);
    } else {
      await loadWorks(append: true);
    }
  }

  void setSortOption(SortOrder option) => applyFilters(sortOption: option);

  void setSortDirection(SortDirection direction) =>
      applyFilters(sortDirection: direction);

  void toggleSortDirection() {
    final newDirection = state.sortDirection == SortDirection.asc
        ? SortDirection.desc
        : SortDirection.asc;
    setSortDirection(newDirection);
  }

  void setLayoutType(LayoutType layoutType) {
    if (state.layoutType == layoutType) return;
    state = state.copyWith(layoutType: layoutType);
    unawaited(_layoutPreference.save(layoutType));
  }

  void toggleLayoutType() {
    late LayoutType newLayoutType;
    switch (state.layoutType) {
      case LayoutType.bigGrid:
        newLayoutType = LayoutType.smallGrid;
        break;
      case LayoutType.smallGrid:
        newLayoutType = LayoutType.list;
        break;
      case LayoutType.list:
        newLayoutType = LayoutType.bigGrid;
        break;
    }
    setLayoutType(newLayoutType);
  }

  void clearError() {
    _updateActiveModeState((modeState) => modeState.copyWith(error: null));
  }

  // Switch between all works and popular works
  void setDisplayMode(DisplayMode mode) {
    if (state.displayMode == mode) return;

    state = state.copyWith(displayMode: mode);

    final targetState = _getModeState(mode);
    final shouldLoadInitial =
        (targetState.loadedPageSize == null || targetState.error != null) &&
        !targetState.isLoading;

    if (shouldLoadInitial) {
      refresh(resetPage: true);
    }
  }

  bool get isSubtitleFilterActive =>
      SubtitleFilterMode.fromValue(state.subtitleFilter).isActive;

  bool get isLocalSubtitleOnlyActive => state.localSubtitleOnly;

  // Cycle subtitle filter: all -> with subtitles -> all
  void toggleSubtitleFilter() {
    final previous = state;
    final mode = SubtitleFilterMode.fromValue(previous.subtitleFilter);
    state = previous.copyWith(subtitleFilter: mode.next.value);
    reapplyFilters();
    final loadedPageSize =
        _getModeState(state.displayMode).loadedPageSize ?? previous.pageSize;
    final currentOffset = (previous.currentPage - 1) * loadedPageSize;
    final newPage = state.displayMode == DisplayMode.all
        ? (currentOffset ~/ state.pageSize + 1).clamp(1, 9999)
        : 1;
    unawaited(loadWorks(targetPage: newPage, supersede: true));
  }

  void setAgeFilter(AgeRatingLevel? level) =>
      applyFilters(ageFilter: level, clearAgeFilter: level == null);

  void setDurationFilter(WorksDurationFilter filter) =>
      applyFilters(durationFilter: filter);

  void toggleQuickTag(String tag) {
    final normalized = tag.trim().toLowerCase();
    if (normalized.isEmpty) return;
    final tags = state.selectedQuickTags.toSet();
    final wasSelected = tags.any(
      (item) => item.trim().toLowerCase() == normalized,
    );
    if (wasSelected) {
      tags.removeWhere((item) => item.trim().toLowerCase() == normalized);
    } else {
      tags.add(tag);
    }
    applyFilters(
      quickTags: tags,
      excludedTags: state.excludedTags
          .where((item) => item.trim().toLowerCase() != normalized)
          .toSet(),
    );
  }

  void setLocalSubtitleOnly(bool value) =>
      applyFilters(localSubtitleOnly: value);

  void applyFilters({
    AgeRatingLevel? ageFilter,
    bool clearAgeFilter = false,
    WorksDurationFilter? durationFilter,
    Set<String>? quickTags,
    Set<String>? excludedTags,
    String? keywordFilter,
    int? subtitleFilter,
    bool? localSubtitleOnly,
    SortOrder? sortOption,
    SortDirection? sortDirection,
  }) {
    final previous = state;
    final next = previous.copyWith(
      ageFilter: clearAgeFilter ? null : ageFilter ?? previous.ageFilter,
      durationFilter: durationFilter,
      selectedQuickTags: quickTags
          ?.where((tag) => tag.trim().isNotEmpty)
          .toSet(),
      excludedTags: excludedTags?.where((tag) => tag.trim().isNotEmpty).toSet(),
      keywordFilter: keywordFilter?.trim(),
      subtitleFilter: subtitleFilter,
      localSubtitleOnly: localSubtitleOnly,
      sortOption: sortOption,
      sortDirection: sortDirection,
    );
    if (next == previous) return;

    state = next;
    reapplyFilters();
    _reloadServerFilters(previous);
  }

  void _reloadServerFilters(WorksState previous) {
    final next = state;
    if (next.sortOption == previous.sortOption &&
        next.sortDirection == previous.sortDirection &&
        _serverSubtitle(next) == _serverSubtitle(previous) &&
        _serverQuery(next) == _serverQuery(previous)) {
      return;
    }
    if (next.displayMode == DisplayMode.all) {
      unawaited(refresh());
    } else {
      _requestGates[DisplayMode.all]!.invalidate();
      _updateModeState(DisplayMode.all, (_) => const WorksModeSnapshot());
    }
  }

  void _invalidateModeCaches({DisplayMode? keep}) {
    for (final mode in DisplayMode.values) {
      if (mode != keep) _requestGates[mode]!.invalidate();
    }
    state = state.copyWith(
      modeStates: {
        for (final mode in DisplayMode.values)
          mode: mode == keep ? _getModeState(mode) : const WorksModeSnapshot(),
      },
    );
  }

  void _refreshForSite() {
    _invalidateModeCaches();
    unawaited(refresh());
  }

  void resetFilters() => applyFilters(
    clearAgeFilter: true,
    durationFilter: WorksDurationFilter.all,
    quickTags: const {},
    excludedTags: const {},
    keywordFilter: '',
    subtitleFilter: SubtitleFilterMode.all.value,
    localSubtitleOnly: false,
  );

  void reapplyFilters() {
    final blockedItems = _ref.read(blockedItemsProvider);
    final updatedStates = state.modeStates.map((mode, snapshot) {
      final queryIsCurrent =
          !snapshot.usesLocalFallback &&
          snapshot.serverQuery == _serverQuery(state);
      final filteredWorks = _filterWorks(
        snapshot.rawWorks,
        blockedItems,
        serverQuery: queryIsCurrent ? snapshot.serverQuery : '',
        serverSubtitle: snapshot.serverSubtitle,
      );
      return MapEntry(mode, snapshot.copyWith(works: filteredWorks));
    });
    state = state.copyWith(modeStates: updatedStates);
  }

  List<Work> _filterWorks(
    List<Work> works,
    BlockedItemsState blockedItems, {
    String serverQuery = '',
    int serverSubtitle = 0,
  }) {
    // 获取本地字幕库的作品ID
    final localSubtitleIds = _ref.read(subtitleLibraryProvider);
    final subtitleFilter = state.subtitleFilter;
    final ageFilter = state.ageFilter;
    final durationFilter = state.durationFilter;
    final localSubtitleOnly = state.localSubtitleOnly;
    final quickTags = state.selectedQuickTags
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toList();
    final excludedTags = state.excludedTags
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toList();
    final keywordFilter = state.keywordFilter.trim();

    final subtitleFilteredWorks = filterWorksBySubtitleMode(
      works,
      localSubtitleIds,
      subtitleFilter == serverSubtitle ? 0 : subtitleFilter,
    );

    return subtitleFilteredWorks.where((work) {
      if (localSubtitleOnly && !localSubtitleIds.contains(work.id)) {
        return false;
      }
      if (ageFilter != null &&
          (serverQuery.isEmpty ||
              ageFilter == AgeRatingLevel.unknown ||
              ageFilter == AgeRatingLevel.r15) &&
          AgeRatingFormatter.level(work.age) != ageFilter) {
        return false;
      }
      if (!durationFilter.matches(work.duration)) return false;
      if (serverQuery.isEmpty && keywordFilter.isNotEmpty) {
        if (!TagSearchMatcher.workMatchesKeywords(work, [keywordFilter])) {
          return false;
        }
      }
      if (serverQuery.isEmpty && quickTags.isNotEmpty) {
        final title = work.title.toLowerCase();
        if (!quickTags.every(
          (query) =>
              TagSearchMatcher.workHasTag(work, query) ||
              title.contains(query.toLowerCase()),
        )) {
          return false;
        }
      }
      // Check excluded & blocked tags across languages
      for (final excluded in excludedTags) {
        if (TagSearchMatcher.workHasTag(work, excluded)) {
          return false;
        }
      }
      if (work.tags != null) {
        for (final tag in work.tags!) {
          if (blockedItems.tags.contains(tag.name)) {
            return false;
          }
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
}

// Provider
final worksProvider = StateNotifierProvider<WorksNotifier, WorksState>((ref) {
  final apiService = ref.watch(kikoeruApiServiceProvider);
  final pageSize = ref.read(pageSizeProvider);
  final defaultSort = ref.read(defaultSortProvider);

  final notifier = WorksNotifier(
    apiService,
    ref,
    initialPageSize: pageSize,
    initialSortOption: defaultSort.order,
    initialSortDirection: defaultSort.direction,
  );

  ref.listen(pageSizeProvider, (previous, next) {
    if (previous != next) {
      notifier.updatePageSize(next);
    }
  });

  ref.listen(defaultSortProvider, (previous, next) {
    if (previous != next) {
      notifier.applyFilters(
        sortOption: next.order,
        sortDirection: next.direction,
      );
    }
  });

  ref.listen(
    authProvider.select(
      (auth) => (
        auth.host,
        auth.isAuthenticated,
        auth.currentUser?.name,
        auth.currentUser?.recommenderUuid,
      ),
    ),
    (previous, next) {
      if (previous != next) notifier._refreshForSite();
    },
  );

  // 监听屏蔽列表变化，重新过滤
  ref.listen(blockedItemsProvider, (previous, next) {
    if (previous != next) {
      notifier.reapplyFilters();
    }
  });

  // 监听本地字幕库变化，当字幕筛选开启时重新过滤
  ref.listen(subtitleLibraryProvider, (previous, next) {
    if (previous != next &&
        (notifier.isSubtitleFilterActive ||
            notifier.isLocalSubtitleOnlyActive)) {
      notifier.reapplyFilters();
    }
  });

  return notifier;
});
