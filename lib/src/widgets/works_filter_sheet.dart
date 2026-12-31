// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/sort_options.dart';
import '../providers/tag_catalog_provider.dart';
import '../providers/works_provider.dart';
import '../utils/age_rating.dart';
import '../utils/kiko_next_palette.dart';
import '../utils/l10n_extensions.dart';
import '../utils/subtitle_filter.dart';
import 'tag_picker_sheet.dart';

class WorksFilterSheet extends ConsumerStatefulWidget {
  const WorksFilterSheet({super.key});

  static Future<void> show(BuildContext context) {
    final p = context.kikoPalette;
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.surface,
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      clipBehavior: Clip.antiAlias,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const WorksFilterSheet(),
    );
  }

  static const ageLabels = {
    AgeRatingLevel.general: '全年龄',
    AgeRatingLevel.r15: 'R15',
    AgeRatingLevel.r18: 'R18',
    AgeRatingLevel.unknown: '未知分级',
  };

  @override
  ConsumerState<WorksFilterSheet> createState() => _WorksFilterSheetState();
}

class _WorksFilterSheetState extends ConsumerState<WorksFilterSheet> {
  static const _quickTags = ['掏耳', '舔耳', '低语', '双声道', '治愈', '催眠', '纯爱', 'ASMR'];

  late AgeRatingLevel? _age;
  late WorksDurationFilter _duration;
  late Set<String> _tags;
  late Set<String> _excludedTags;
  late TextEditingController _keywordController;
  late SubtitleFilterMode _subtitles;
  late bool _localOnly;
  late SortOrder _sort;
  late SortDirection _direction;

  @override
  void initState() {
    super.initState();
    final state = ref.read(worksProvider);
    _age = state.ageFilter;
    _duration = state.durationFilter;
    _tags = state.selectedQuickTags.toSet();
    _excludedTags = state.excludedTags.toSet();
    _keywordController = TextEditingController(text: state.keywordFilter);
    _subtitles = SubtitleFilterMode.fromValue(state.subtitleFilter);
    _localOnly = state.localSubtitleOnly;
    _sort = state.sortOption;
    _direction = state.sortDirection;
  }

  @override
  void dispose() {
    _keywordController.dispose();
    super.dispose();
  }

  void _selectSubtitles(
    SubtitleFilterMode subtitles, {
    bool localOnly = false,
  }) {
    setState(() {
      _subtitles = subtitles;
      _localOnly = localOnly;
    });
  }

  void _apply() {
    final sortEnabled = ref.read(worksProvider).displayMode == DisplayMode.all;
    ref
        .read(worksProvider.notifier)
        .applyFilters(
          ageFilter: _age,
          clearAgeFilter: _age == null,
          subtitleFilter: _subtitles.value,
          localSubtitleOnly: _localOnly,
          durationFilter: _duration,
          quickTags: _tags,
          excludedTags: _excludedTags,
          keywordFilter: _keywordController.text.trim(),
          sortOption: sortEnabled ? _sort : null,
          sortDirection: sortEnabled ? _direction : null,
        );
    Navigator.pop(context);
  }

  Future<void> _browseTags() async {
    final selection = await TagPickerSheet.show(
      context,
      includedTags: _tags,
      excludedTags: _excludedTags,
    );
    if (!mounted || selection == null) return;
    setState(() {
      _tags = selection.includedTags;
      _excludedTags = selection.excludedTags;
    });
  }

  void _reset() {
    ref.read(worksProvider.notifier).resetFilters();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final catalog = ref.watch(tagCatalogProvider);
    final tags = catalog.isLoading
        ? const <TagCatalogItem>[]
        : catalog.asData?.value ?? const <TagCatalogItem>[];
    final locale = Localizations.localeOf(context);
    final displayedTags = {
      ..._tags,
      ..._excludedTags,
      if (tags.isEmpty)
        ..._quickTags
      else
        ...tags.take(8).map((tag) => tag.name),
    };
    final sortEnabled =
        ref.watch(worksProvider.select((state) => state.displayMode)) ==
        DisplayMode.all;
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: p.border)),
      ),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                    Text('作品筛选', style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 16),
                    _section(p, '分级筛选', [
                      _chip(
                        p,
                        '全部',
                        _age == null,
                        () => setState(() => _age = null),
                      ),
                      for (final age in [
                        AgeRatingLevel.general,
                        AgeRatingLevel.r15,
                        AgeRatingLevel.r18,
                      ])
                        _chip(
                          p,
                          WorksFilterSheet.ageLabels[age]!,
                          _age == age,
                          () => setState(() => _age = age),
                        ),
                    ]),
                    _section(p, '字幕筛选', [
                      _chip(
                        p,
                        '全部',
                        !_localOnly && !_subtitles.isActive,
                        () => _selectSubtitles(SubtitleFilterMode.all),
                      ),
                      _chip(
                        p,
                        '有字幕',
                        !_localOnly && _subtitles.isActive,
                        () =>
                            _selectSubtitles(SubtitleFilterMode.withSubtitles),
                      ),
                      _chip(
                        p,
                        '仅本地字幕库',
                        _localOnly,
                        () => _selectSubtitles(
                          SubtitleFilterMode.all,
                          localOnly: true,
                        ),
                      ),
                    ]),
                    _section(p, '作品时长', [
                      for (final duration in WorksDurationFilter.values)
                        _chip(
                          p,
                          duration.label,
                          _duration == duration,
                          () => setState(() => _duration = duration),
                        ),
                    ]),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '关键词匹配（与标签同时生效）',
                            style: TextStyle(
                              color: p.text,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _keywordController,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              hintText: '输入标题、声优、社团或 RJ 号关键词…',
                              prefixIcon: const Icon(Icons.search, size: 18),
                              suffixIcon: _keywordController.text.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: '清空关键词',
                                      icon: const Icon(Icons.close, size: 18),
                                      onPressed: () => setState(
                                        () => _keywordController.clear(),
                                      ),
                                    ),
                              isDense: true,
                              filled: true,
                              fillColor: p.surface2,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide(color: p.border),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide(color: p.border),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    _section(
                      p,
                      '快捷标签',
                      [
                        for (final tag in displayedTags)
                          TagSelectionChip(
                            label: catalogTagLabel(tag, tags, locale),
                            included: _tags.contains(tag),
                            excluded: _excludedTags.contains(tag),
                            onTap: () => setState(() {
                              if (_tags.remove(tag)) {
                                _excludedTags.add(tag);
                              } else if (!_excludedTags.remove(tag)) {
                                _tags.add(tag);
                              }
                            }),
                          ),
                        TextButton.icon(
                          onPressed: _browseTags,
                          icon: const Icon(
                            Icons.label_outline_rounded,
                            size: 16,
                          ),
                          label: const Text('浏览全部标签 / 排除标签'),
                        ),
                      ],
                      subtitle: '点按循环：包含 → 排除 → 取消',
                    ),
                    if (sortEnabled)
                      _section(p, '排序方式', [
                        for (final order in SortOrder.values)
                          if (order != SortOrder.updatedAt)
                            _chip(
                              p,
                              order.localizedLabel(context),
                              _sort == order,
                              () => setState(() => _sort = order),
                            ),
                      ])
                    else
                      Text(
                        '当前榜单独占排序，其余条件仍可本地过滤',
                        style: TextStyle(color: p.muted, fontSize: 12),
                      ),
                    if (sortEnabled)
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final direction in [
                            SortDirection.desc,
                            SortDirection.asc,
                          ])
                            _chip(
                              p,
                              direction.label,
                              _direction == direction,
                              () => setState(() => _direction = direction),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: p.surface,
                  border: Border(top: BorderSide(color: p.border)),
                ),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: p.text,
                          side: BorderSide(color: p.border),
                          shape: buttonShape,
                        ),
                        onPressed: _reset,
                        child: const Text('重置全部'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: p.accent,
                          foregroundColor: Colors.white,
                          shape: buttonShape,
                          elevation: 0,
                        ),
                        onPressed: _apply,
                        child: const Text('应用筛选'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _section(
    KikoNextPalette p,
    String title,
    List<Widget> chips, {
    String? subtitle,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(color: p.text, fontWeight: FontWeight.w700),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(subtitle, style: TextStyle(color: p.muted, fontSize: 11.5)),
          ],
          const SizedBox(height: 4),
          Wrap(spacing: 8, runSpacing: 4, children: chips),
        ],
      ),
    );
  }

  Widget _chip(
    KikoNextPalette p,
    String label,
    bool selected,
    VoidCallback onTap,
  ) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
    );
    final side = BorderSide(color: selected ? p.accent : p.border);
    final labelStyle = TextStyle(
      color: selected ? p.text : p.muted,
      fontSize: 12,
    );
    final selectedColor = p.accent.withValues(alpha: 0.13);
    return ChoiceChip(
      label: Text(label),
      labelStyle: labelStyle,
      selected: selected,
      onSelected: (_) => onTap(),
      showCheckmark: false,
      shape: shape,
      side: side,
      backgroundColor: p.surface2,
      selectedColor: selectedColor,
    );
  }
}
