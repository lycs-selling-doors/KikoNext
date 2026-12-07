import 'dart:math';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../models/sort_options.dart';
import '../models/work.dart';
import '../providers/auth_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/tag_catalog_provider.dart';
import '../providers/works_provider.dart';
import '../utils/kiko_next_palette.dart';
import '../utils/l10n_extensions.dart';
import '../utils/scroll_optimization.dart';
import '../utils/snackbar_util.dart';
import '../utils/system_ui_style.dart';
import '../utils/ui_tokens.dart';
import '../widgets/async_state_view.dart';
import '../widgets/download_fab.dart';
import '../widgets/kiko_next_brand.dart';
import '../widgets/liquid_glass_layout.dart';
import '../widgets/sort_dialog.dart';
import '../widgets/site_switcher_sheet.dart';
import '../widgets/works_filter_sheet.dart';
import '../widgets/works_grid_view.dart';
import 'search_screen.dart';
import 'work_detail_screen.dart';

class WorksScreen extends ConsumerStatefulWidget {
  const WorksScreen({super.key});

  @override
  ConsumerState<WorksScreen> createState() => _WorksScreenState();
}

class _WorksScreenState extends ConsumerState<WorksScreen>
    with AutomaticKeepAliveClientMixin {
  final _scrollControllers = {
    for (final mode in DisplayMode.values) mode: ScrollController(),
  };

  int _slideDirection = 0;
  bool _pickingRandom = false;
  final Map<DisplayMode, double> _scrollPositions = {
    for (final mode in DisplayMode.values) mode: 0.0,
  };

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final worksState = ref.read(worksProvider);
      if (worksState.rawWorks.isEmpty && !worksState.isLoading) {
        ref.read(worksProvider.notifier).loadWorks(refresh: true);
      }
    });
  }

  @override
  void dispose() {
    for (final controller in _scrollControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _openRandomWork() async {
    if (_pickingRandom) return;
    setState(() => _pickingRandom = true);
    try {
      final api = ref.read(kikoeruApiServiceProvider);
      final resp = await api.getWorks(
        page: 1,
        pageSize: 20,
        order: SortOrder.randomSeed.value,
      );
      final rawList = resp['works'] as List<dynamic>? ?? const [];
      if (rawList.isEmpty) {
        if (mounted) SnackBarUtil.showWarning(context, '未找到可随机播放的作品');
        return;
      }
      final picked = rawList[Random().nextInt(rawList.length)];
      final work = Work.fromJson(Map<String, dynamic>.from(picked as Map));
      if (!mounted) return;
      await Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => WorkDetailScreen(work: work)));
    } catch (e) {
      if (mounted) {
        SnackBarUtil.showError(context, '随心听加载失败: $e');
      }
    } finally {
      if (mounted) setState(() => _pickingRandom = false);
    }
  }

  void _showSortDialog(BuildContext context) {
    final displayMode = ref.read(worksProvider).displayMode;
    final isRecommendMode =
        displayMode == DisplayMode.popular ||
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
          ref
              .read(worksProvider.notifier)
              .applyFilters(sortOption: option, sortDirection: direction);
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

  void _changeDisplayMode(DisplayMode mode) {
    final currentMode = ref.read(worksProvider).displayMode;
    if (currentMode == mode) return;

    final controller = _scrollControllers[currentMode]!;
    if (controller.hasClients) {
      _scrollPositions[currentMode] = controller.offset;
    }

    ref.read(worksProvider.notifier).setDisplayMode(mode);
  }

  void _restoreScrollPosition(DisplayMode mode) {
    final targetOffset = _scrollPositions[mode] ?? 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = _scrollControllers[mode]!;
      if (!controller.hasClients) return;
      final maxExtent = controller.position.maxScrollExtent;
      final safeMax = maxExtent.isFinite ? maxExtent : targetOffset;
      final clamped = targetOffset.clamp(0.0, safeMax).toDouble();
      controller.jumpTo(clamped);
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
    ref.listen<WorksState>(worksProvider, (previous, next) {
      if (!mounted || previous == null) return;
      if (previous.displayMode == next.displayMode) return;

      final prevIndex = DisplayMode.values.indexOf(previous.displayMode);
      final nextIndex = DisplayMode.values.indexOf(next.displayMode);
      setState(() {
        _slideDirection = nextIndex >= prevIndex ? 1 : -1;
      });
      _restoreScrollPosition(next.displayMode);
    });

    final p = context.kikoPalette;
    final worksState = ref.watch(worksProvider);
    final auth = ref.watch(authProvider);
    final shieldMode = ref.watch(
      privacyModeSettingsProvider.select((settings) => settings.nsfwShieldMode),
    );
    final isRecommendMode =
        worksState.displayMode == DisplayMode.popular ||
        worksState.displayMode == DisplayMode.recommended;
    final systemOverlayStyle = transparentSystemBarsForBrightness(
      Theme.of(context).brightness,
    );

    final compactSort =
        MediaQuery.sizeOf(context).width <= 380 &&
        Localizations.localeOf(context).languageCode != 'zh';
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
              // 1. Original KikoNext Studio Header
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 14, 6),
                child: Row(
                  children: [
                    const KikoNextLogoMark(size: 28),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'KikoNext',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: p.text,
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                              height: 1.1,
                            ),
                          ),
                          InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => SiteSwitcherSheet.show(context),
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(7, 2, 4, 2),
                              decoration: BoxDecoration(
                                color: p.surface,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: p.border),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      auth.siteLabel ??
                                          (hostText.isEmpty
                                              ? 'asmr.one'
                                              : hostText),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: p.muted,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                  Icon(
                                    Icons.keyboard_arrow_down_rounded,
                                    size: 14,
                                    color: p.muted,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _headerIconButton(
                      p,
                      tooltip: S.of(context).search,
                      icon: Icons.search_rounded,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const SearchScreen()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _headerIconButton(
                      p,
                      tooltip: '随心听',
                      icon: _pickingRandom
                          ? Icons.hourglass_top_rounded
                          : Icons.shuffle_rounded,
                      accentColor: p.accent,
                      onTap: _openRandomWork,
                    ),
                    const SizedBox(width: 8),
                    _headerIconButton(
                      p,
                      tooltip: 'NSFW 封面屏蔽: ${shieldMode.label}',
                      icon: shieldMode == NsfwCoverShieldMode.off
                          ? Icons.shield_outlined
                          : Icons.shield_rounded,
                      accentColor: switch (shieldMode) {
                        NsfwCoverShieldMode.off => null,
                        NsfwCoverShieldMode.all => p.amber,
                        _ => p.red,
                      },
                      onTap: () {
                        final nextMode = ref
                            .read(privacyModeSettingsProvider)
                            .nsfwShieldMode
                            .nextQuickToggle;
                        ref
                            .read(privacyModeSettingsProvider.notifier)
                            .cycleNsfwShieldMode();
                        SnackBarUtil.showInfo(
                          context,
                          'NSFW 封面屏蔽: ${nextMode.label}',
                        );
                      },
                    ),
                  ],
                ),
              ),
              Container(
                height: 42,
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: p.border)),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _underlinedTab(
                              p,
                              label: S.of(context).displayModeAll,
                              selected:
                                  worksState.displayMode == DisplayMode.all,
                              onTap: () => _changeDisplayMode(DisplayMode.all),
                            ),
                            const SizedBox(width: 9),
                            _underlinedTab(
                              p,
                              label: S.of(context).displayModePopular,
                              selected:
                                  worksState.displayMode == DisplayMode.popular,
                              onTap: () =>
                                  _changeDisplayMode(DisplayMode.popular),
                            ),
                            const SizedBox(width: 9),
                            _underlinedTab(
                              p,
                              label: S.of(context).displayModeRecommended,
                              selected:
                                  worksState.displayMode ==
                                  DisplayMode.recommended,
                              onTap: () =>
                                  _changeDisplayMode(DisplayMode.recommended),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    if (!isRecommendMode) ...[
                      Tooltip(
                        message: S.of(context).sort,
                        child: _compactToolButton(
                          p,
                          onTap: () => _showSortDialog(context),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!compactSort)
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 66,
                                  ),
                                  child: Text(
                                    worksState.sortOption.localizedLabel(
                                      context,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: p.muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              Icon(
                                compactSort
                                    ? Icons.sort_rounded
                                    : Icons.keyboard_arrow_down,
                                size: 14,
                                color: p.muted,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                    ],
                    Tooltip(
                      message: '作品筛选',
                      child: _compactToolButton(
                        p,
                        onTap: () => WorksFilterSheet.show(context),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.tune_rounded, size: 16, color: p.muted),
                            const SizedBox(width: 4),
                            if (worksState.hasActiveFilters)
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: p.accent,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                  ),
                                  child: Text(
                                    '${worksState.activeFilterCount}',
                                    maxLines: 1,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              )
                            else
                              Text(
                                '筛选',
                                maxLines: 1,
                                style: TextStyle(color: p.muted, fontSize: 12),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Tooltip(
                      message: '切换布局',
                      child: _compactToolButton(
                        p,
                        onTap: () =>
                            ref.read(worksProvider.notifier).toggleLayoutType(),
                        child: Icon(
                          _getLayoutIcon(worksState.layoutType),
                          size: 16,
                          color: p.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (worksState.hasActiveFilters)
                _buildActiveFilters(p, worksState),
              const SizedBox(height: 8),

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

  Widget _headerIconButton(
    KikoNextPalette p, {
    required String tooltip,
    required IconData icon,
    required VoidCallback onTap,
    Color? accentColor,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: accentColor != null
                ? accentColor.withValues(alpha: 0.14)
                : p.surface,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: accentColor != null
                  ? accentColor.withValues(alpha: 0.45)
                  : p.border,
              width: 1,
            ),
          ),
          child: Icon(icon, size: 18, color: accentColor ?? p.muted),
        ),
      ),
    );
  }

  Widget _underlinedTab(
    KikoNextPalette p, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 41,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: selected ? p.accent : Colors.transparent,
              width: 2.5,
            ),
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            color: selected ? p.text : p.muted,
            fontSize: 13.5,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _compactToolButton(
    KikoNextPalette p, {
    required Widget child,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        constraints: const BoxConstraints(minHeight: 30),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: p.border),
        ),
        child: child,
      ),
    );
  }

  Widget _buildActiveFilters(KikoNextPalette p, WorksState state) {
    final notifier = ref.read(worksProvider.notifier);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
    );
    final side = BorderSide(color: p.border);
    final age = state.ageFilter;
    final catalog = ref.watch(tagCatalogProvider);
    final tags = catalog.isLoading
        ? const <TagCatalogItem>[]
        : catalog.asData?.value ?? const <TagCatalogItem>[];
    final locale = Localizations.localeOf(context);

    Widget removable(
      String label,
      VoidCallback onDeleted, {
      bool excluded = false,
      bool included = false,
    }) => InputChip(
      label: Text(excluded ? '− $label' : label),
      labelStyle: TextStyle(
        color: excluded ? p.red : p.text,
        fontSize: 12,
        decoration: excluded ? TextDecoration.lineThrough : null,
      ),
      backgroundColor: p.surface,
      deleteIcon: Icon(Icons.close, color: p.muted, size: 14),
      shape: shape,
      side: BorderSide(
        color: excluded
            ? p.red
            : included
            ? p.accent
            : p.border,
      ),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      onDeleted: onDeleted,
    );

    return SizedBox(
      height: 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children:
            [
                  if (age != null)
                    removable(
                      WorksFilterSheet.ageLabels[age]!,
                      () => notifier.setAgeFilter(null),
                    ),
                  if (state.localSubtitleOnly)
                    removable(
                      '仅本地字幕库',
                      () => notifier.setLocalSubtitleOnly(false),
                    ),
                  if (state.subtitleFilter != 0)
                    removable(
                      '有字幕',
                      () => notifier.applyFilters(subtitleFilter: 0),
                    ),
                  if (state.durationFilter != WorksDurationFilter.all)
                    removable(
                      state.durationFilter.label,
                      () => notifier.setDurationFilter(WorksDurationFilter.all),
                    ),
                  for (final tag in state.selectedQuickTags)
                    removable(
                      catalogTagLabel(tag, tags, locale),
                      () => notifier.toggleQuickTag(tag),
                      included: true,
                    ),
                  for (final tag in state.excludedTags)
                    removable(
                      catalogTagLabel(tag, tags, locale),
                      () => notifier.applyFilters(
                        excludedTags: {...state.excludedTags}..remove(tag),
                      ),
                      excluded: true,
                    ),
                  ActionChip(
                    label: const Text('清空'),
                    labelStyle: TextStyle(color: p.accent, fontSize: 12),
                    backgroundColor: p.surface,
                    shape: shape,
                    side: side,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    onPressed: notifier.resetFilters,
                  ),
                ]
                .map(
                  (chip) => Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Center(child: chip),
                  ),
                )
                .toList(),
      ),
    );
  }

  Widget _buildEmptyFilters(
    KikoNextPalette p,
    WorksState state,
    WorksNotifier notifier,
  ) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
    );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: FlatSectionCard(
          radius: 10,
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.filter_alt_off_outlined, color: p.muted, size: 26),
              const SizedBox(height: 8),
              Text(
                '当前已加载的作品中没有匹配项',
                textAlign: TextAlign.center,
                style: TextStyle(color: p.text),
              ),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  if (state.hasActiveFilters)
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: p.border),
                        foregroundColor: p.text,
                        shape: shape,
                      ),
                      onPressed: notifier.resetFilters,
                      child: const Text('重置筛选'),
                    ),
                  if (state.hasMore)
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: p.accent,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: shape,
                      ),
                      onPressed: state.isLoadingMore ? null : notifier.loadMore,
                      child: Text(
                        state.loadMoreError == null
                            ? '加载下一页'
                            : S.of(context).retry,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLayoutView(WorksState worksState, EdgeInsetsGeometry padding) {
    final notifier = ref.read(worksProvider.notifier);
    if (worksState.works.isEmpty &&
        !worksState.isLoading &&
        worksState.error == null &&
        (worksState.hasActiveFilters ||
            worksState.rawWorks.isNotEmpty ||
            worksState.loadMoreError != null)) {
      return _buildEmptyFilters(context.kikoPalette, worksState, notifier);
    }
    final grid = WorksGridView(
      works: worksState.works,
      layoutType: worksState.layoutType,
      scrollController: _scrollControllers[worksState.displayMode],
      padding: padding,
      physics: ScrollOptimization.physics,
      isLoading: worksState.isLoading,
      isRefreshing: worksState.isRefreshing,
      isLoadingMore: worksState.isLoadingMore,
      hasMore: worksState.hasMore && !worksState.canScanMore,
      error: worksState.error,
      loadMoreError: worksState.loadMoreError,
      onLoadMore: () async {
        if (ref.read(worksProvider).displayMode == worksState.displayMode) {
          await notifier.loadMore();
        }
      },
      onRetry: notifier.refresh,
      onRefresh: worksState.works.isEmpty ? null : notifier.refresh,
      showEndMessage: worksState.isLastPage,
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
                S
                    .of(context)
                    .excludedNWorks(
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
    return Column(
      children: [
        Expanded(child: grid),
        if (worksState.canScanMore)
          Padding(
            padding: EdgeInsets.only(
              bottom: LiquidGlassDockScope.extentOf(context),
            ),
            child: TextButton(
              onPressed: notifier.loadMore,
              child: const Text('继续扫描'),
            ),
          ),
      ],
    );
  }
}
