import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../models/sort_options.dart';
import '../providers/auth_provider.dart';
import '../providers/theme_provider.dart';
import '../providers/works_provider.dart';
import '../utils/kiko_next_palette.dart';
import '../utils/l10n_extensions.dart';
import '../utils/scroll_optimization.dart';
import '../utils/snackbar_util.dart';
import '../utils/subtitle_filter.dart';
import '../utils/system_ui_style.dart';
import '../utils/ui_tokens.dart';
import '../widgets/async_state_view.dart';
import '../widgets/download_fab.dart';
import '../widgets/kiko_next_brand.dart';
import '../widgets/sort_dialog.dart';
import '../widgets/virtualized_sliver_collection.dart';
import '../widgets/works_grid_view.dart';
import 'account_management_screen.dart';
import 'search_result_screen.dart';
import 'search_screen.dart';

class WorksScreen extends ConsumerStatefulWidget {
  const WorksScreen({super.key});

  @override
  ConsumerState<WorksScreen> createState() => _WorksScreenState();
}

class _WorksScreenState extends ConsumerState<WorksScreen>
    with AutomaticKeepAliveClientMixin {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();

  int _slideDirection = 0;
  final Map<DisplayMode, double> _scrollPositions = {
    for (final mode in DisplayMode.values) mode: 0.0,
  };

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final worksState = ref.read(worksProvider);
      if (worksState.works.isEmpty) {
        ref.read(worksProvider.notifier).loadWorks(refresh: true);
      }
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _submitQuickSearch() {
    final query = _searchController.text.trim();
    if (query.isEmpty) {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const SearchScreen()),
      );
      return;
    }
    final normalized =
        RegExp(r'^\d{5,}$').hasMatch(query) ? 'RJ$query' : query;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SearchResultScreen(keyword: normalized),
      ),
    );
  }

  void _showSortDialog(BuildContext context) {
    final displayMode = ref.read(worksProvider).displayMode;
    final isRecommendMode = displayMode == DisplayMode.popular ||
        displayMode == DisplayMode.recommended;

    if (isRecommendMode) {
      SnackBarUtil.showInfo(
        context,
        displayMode == DisplayMode.popular
            ? S.of(context).popularNoSort
            : S.of(context).recommendedNoSort,
      );
      return;
    }

    final state = ref.read(worksProvider);
    showDialog(
      context: context,
      builder: (context) => CommonSortDialog(
        currentOption: state.sortOption,
        currentDirection: state.sortDirection,
        availableOptions: SortOrder.values
            .where((option) => option != SortOrder.updatedAt)
            .toList(),
        onSort: (option, direction) {
          ref.read(worksProvider.notifier).setSortOption(option);
          ref.read(worksProvider.notifier).setSortDirection(direction);
        },
        autoClose: true,
      ),
    );
  }

  IconData _getLayoutIcon(LayoutType layoutType) {
    switch (layoutType) {
      case LayoutType.bigGrid:
        return Icons.grid_view;
      case LayoutType.smallGrid:
        return Icons.view_comfy_alt_outlined;
      case LayoutType.list:
        return Icons.view_agenda_outlined;
    }
  }

  IconData _getSubtitleFilterIcon(int subtitleFilter) {
    final mode = SubtitleFilterMode.fromValue(subtitleFilter);
    return mode == SubtitleFilterMode.withSubtitles
        ? Icons.closed_caption
        : Icons.closed_caption_off;
  }

  void _changeDisplayMode(DisplayMode mode) {
    final currentMode = ref.read(worksProvider).displayMode;
    if (currentMode == mode) return;

    if (_scrollController.hasClients) {
      _scrollPositions[currentMode] = _scrollController.offset;
    }

    ref.read(worksProvider.notifier).setDisplayMode(mode);
  }

  void _restoreScrollPosition(DisplayMode mode) {
    final targetOffset = _scrollPositions[mode] ?? 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_scrollController.hasClients) return;
      final maxExtent = _scrollController.position.maxScrollExtent;
      final safeMax = maxExtent.isFinite ? maxExtent : targetOffset;
      final clamped = targetOffset.clamp(0.0, safeMax).toDouble();
      _scrollController.jumpTo(clamped);
    });
  }

  void _handleSwipe(DragEndDetails details) {
    if (details.primaryVelocity == null) return;
    final velocity = details.primaryVelocity!;
    final worksState = ref.read(worksProvider);
    if (velocity.abs() < 500) return;

    if (velocity < 0) {
      if (worksState.displayMode == DisplayMode.all) {
        _changeDisplayMode(DisplayMode.popular);
      } else if (worksState.displayMode == DisplayMode.popular) {
        _changeDisplayMode(DisplayMode.recommended);
      }
    } else {
      if (worksState.displayMode == DisplayMode.recommended) {
        _changeDisplayMode(DisplayMode.popular);
      } else if (worksState.displayMode == DisplayMode.popular) {
        _changeDisplayMode(DisplayMode.all);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    ref.listen<WorksState>(
      worksProvider,
      (previous, next) {
        if (!mounted || previous == null) return;
        if (previous.displayMode == next.displayMode) return;

        final prevIndex = DisplayMode.values.indexOf(previous.displayMode);
        final nextIndex = DisplayMode.values.indexOf(next.displayMode);
        setState(() {
          _slideDirection = nextIndex >= prevIndex ? 1 : -1;
        });
        _restoreScrollPosition(next.displayMode);
      },
    );

    final p = context.kikoPalette;
    final worksState = ref.watch(worksProvider);
    final auth = ref.watch(authProvider);
    final themeSettings = ref.watch(themeSettingsProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isRecommendMode = worksState.displayMode == DisplayMode.popular ||
        worksState.displayMode == DisplayMode.recommended;
    final subtitleMode =
        SubtitleFilterMode.fromValue(worksState.subtitleFilter);
    final systemOverlayStyle =
        transparentSystemBarsForBrightness(Theme.of(context).brightness);

    final hostText = (auth.host ?? 'asmr.one')
        .replaceFirst(RegExp(r'^https?://'), '')
        .replaceAll(RegExp(r'/+$'), '');

    return AnnotatedRegion(
      value: systemOverlayStyle,
      child: Scaffold(
        backgroundColor: p.bg,
        floatingActionButton: const DownloadFab(),
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              // 1. Flat Brand Header (Screenshot 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: Row(
                  children: [
                    const KikoNextLogoMark(size: 30),
                    const SizedBox(width: 10),
                    Text(
                      'KikoNext',
                      style: TextStyle(
                        color: p.text,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: S.of(context).accountManagement,
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const AccountManagementScreen()),
                      ),
                      icon: Icon(Icons.people_outline, color: p.muted, size: 22),
                      visualDensity: VisualDensity.compact,
                    ),
                    IconButton(
                      tooltip: isDark ? '切换浅色' : '切换深色',
                      onPressed: () {
                        final nextMode = themeSettings.themeMode ==
                                AppThemeMode.light ||
                            (!isDark &&
                                themeSettings.themeMode == AppThemeMode.system)
                            ? AppThemeMode.dark
                            : AppThemeMode.light;
                        ref
                            .read(themeSettingsProvider.notifier)
                            .setThemeMode(nextMode);
                      },
                      icon: Icon(
                        isDark
                            ? Icons.dark_mode_outlined
                            : Icons.light_mode_outlined,
                        color: p.muted,
                        size: 21,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    const SizedBox(width: 4),
                    InkWell(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const AccountManagementScreen()),
                      ),
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: p.accent,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          hostText.isEmpty ? 'asmr.one' : hostText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // 2. Flat Search Row + Filter Button (Screenshot 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 44,
                        decoration: BoxDecoration(
                          color: p.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: p.border, width: 1),
                        ),
                        child: TextField(
                          controller: _searchController,
                          textInputAction: TextInputAction.search,
                          style: TextStyle(color: p.text, fontSize: 14),
                          onSubmitted: (_) => _submitQuickSearch(),
                          decoration: InputDecoration(
                            hintText: '搜索 RJ 号、作品名、声优...',
                            hintStyle: TextStyle(color: p.dim, fontSize: 13.5),
                            prefixIcon:
                                Icon(Icons.search, color: p.dim, size: 20),
                            suffixIcon: _searchController.text.isNotEmpty
                                ? IconButton(
                                    icon: Icon(Icons.clear,
                                        color: p.dim, size: 18),
                                    onPressed: () {
                                      setState(() {
                                        _searchController.clear();
                                      });
                                    },
                                  )
                                : null,
                            border: InputBorder.none,
                            contentPadding:
                                const EdgeInsets.symmetric(vertical: 11),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    InkWell(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const SearchScreen()),
                      ),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: p.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: p.accent.withValues(alpha: 0.65),
                            width: 1.2,
                          ),
                        ),
                        child: Icon(
                          Icons.filter_alt_outlined,
                          color: p.accent,
                          size: 21,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // 3. Mode Pills + Sort & Tool Pills (Screenshot 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _modePill(
                        p,
                        label: S.of(context).displayModeAll,
                        selected: worksState.displayMode == DisplayMode.all,
                        onTap: () => _changeDisplayMode(DisplayMode.all),
                      ),
                      const SizedBox(width: 8),
                      _modePill(
                        p,
                        label: S.of(context).displayModePopular,
                        selected:
                            worksState.displayMode == DisplayMode.popular,
                        onTap: () => _changeDisplayMode(DisplayMode.popular),
                      ),
                      const SizedBox(width: 8),
                      _modePill(
                        p,
                        label: S.of(context).displayModeRecommended,
                        selected:
                            worksState.displayMode == DisplayMode.recommended,
                        onTap: () =>
                            _changeDisplayMode(DisplayMode.recommended),
                      ),
                      const SizedBox(width: 12),
                      _toolPill(
                        p,
                        onTap: isRecommendMode
                            ? null
                            : () => _showSortDialog(context),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              worksState.sortOption.localizedLabel(context),
                              style: TextStyle(
                                color: isRecommendMode ? p.dim : p.muted,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.keyboard_arrow_down,
                              size: 16,
                              color: isRecommendMode ? p.dim : p.muted,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      _toolPill(
                        p,
                        selected: subtitleMode.isActive,
                        onTap: () => ref
                            .read(worksProvider.notifier)
                            .toggleSubtitleFilter(),
                        child: Icon(
                          _getSubtitleFilterIcon(worksState.subtitleFilter),
                          size: 17,
                          color: subtitleMode.isActive ? p.accent : p.muted,
                        ),
                      ),
                      const SizedBox(width: 8),
                      _toolPill(
                        p,
                        onTap: () => ref
                            .read(worksProvider.notifier)
                            .toggleLayoutType(),
                        child: Icon(
                          _getLayoutIcon(worksState.layoutType),
                          size: 17,
                          color: p.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // 4. Works Grid / List
              Expanded(
                child: GestureDetector(
                  onHorizontalDragEnd: _handleSwipe,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    switchInCurve: Curves.easeOut,
                    switchOutCurve: Curves.easeIn,
                    transitionBuilder: (child, animation) {
                      final direction = _slideDirection == 0
                          ? 0.0
                          : (_slideDirection > 0 ? 0.08 : -0.08);
                      final offsetAnimation = Tween<Offset>(
                        begin: Offset(direction, 0),
                        end: Offset.zero,
                      ).animate(animation);
                      return FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: offsetAnimation,
                          child: child,
                        ),
                      );
                    },
                    child: KeyedSubtree(
                      key: ValueKey(worksState.displayMode),
                      child: _buildLayoutView(
                        worksState,
                        const EdgeInsets.fromLTRB(12, 2, 12, 16),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _modePill(
    KikoNextPalette p, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? p.accent : p.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? p.accent : p.border,
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : p.muted,
            fontSize: 13,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _toolPill(
    KikoNextPalette p, {
    required Widget child,
    VoidCallback? onTap,
    bool selected = false,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? p.accent.withValues(alpha: 0.14) : p.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? p.accent : p.border,
            width: 1,
          ),
        ),
        child: child,
      ),
    );
  }

  Widget _buildLayoutView(
    WorksState worksState,
    EdgeInsetsGeometry padding,
  ) {
    final notifier = ref.read(worksProvider.notifier);
    return WorksGridView(
      works: worksState.works,
      layoutType: worksState.layoutType,
      scrollController: _scrollController,
      padding: padding,
      physics: ScrollOptimization.physics,
      isLoading: worksState.isLoading,
      isRefreshing: worksState.isLoading && worksState.works.isNotEmpty,
      isLoadingMore: worksState.isLoadingMore,
      hasMore: worksState.hasMore,
      error: worksState.error,
      loadMoreError: null,
      onLoadMore:
          worksState.displayMode == DisplayMode.all ? null : notifier.loadMore,
      onRetry: notifier.refresh,
      onRefresh: worksState.works.isEmpty ? null : notifier.refresh,
      pagination: worksState.displayMode == DisplayMode.all
          ? VirtualizedPagination(
              currentPage: worksState.currentPage,
              pageSize: worksState.pageSize,
              totalCount: worksState.totalCount,
              hasMore: worksState.hasMore,
              isLoading: worksState.isLoading || worksState.isRefreshing,
              onPreviousPage: notifier.previousPage,
              onNextPage: notifier.nextPage,
              onGoToPage: notifier.goToPage,
              nextPageOnOverscroll: true,
              scrollDuration: const Duration(milliseconds: 500),
              scrollCurve: Curves.easeInOut,
              extraBuilder: worksState.rawWorks.length > worksState.works.length
                  ? (context) => Text(
                        S.of(context).pageExcludedNWorks(
                              worksState.rawWorks.length -
                                  worksState.works.length,
                            ),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      )
                  : null,
            )
          : null,
      showEndMessage:
          worksState.displayMode != DisplayMode.all && worksState.isLastPage,
      loadingBuilder: (context) => AsyncStateView(
        icon: const CircularProgressIndicator(),
        message: Text(S.of(context).loading),
        iconToTitleSpacing: UiSpacing.large,
      ),
      errorBuilder: (context, error, retry) => AsyncStateView(
        icon: Icon(
          Icons.error_outline,
          size: 64,
          color: Theme.of(context).colorScheme.error,
        ),
        title: Text(
          S.of(context).loadFailed,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        message: Text(
          error.toString(),
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
          textAlign: TextAlign.center,
        ),
        action: ElevatedButton.icon(
          onPressed: retry,
          icon: const Icon(Icons.refresh),
          label: Text(S.of(context).retry),
        ),
      ),
      emptyBuilder: (context) => AsyncStateView(
        icon: Icon(
          Icons.audiotrack,
          size: 64,
          color: Theme.of(context).colorScheme.outline,
        ),
        title: Text(
          S.of(context).noWorks,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        message: Text(
          S.of(context).checkNetworkOrRetry,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
      ),
      endBuilder: (context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.check_circle_outline,
                  size: 16,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Text(
                  S.of(context).reachedEnd,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
            if (worksState.rawWorks.length > worksState.works.length) ...[
              const SizedBox(height: 8),
              Text(
                S.of(context).excludedNWorks(
                      worksState.rawWorks.length - worksState.works.length,
                    ),
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
