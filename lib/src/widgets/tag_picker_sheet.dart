import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/tag_catalog_provider.dart';
import '../utils/kiko_next_palette.dart';

typedef TagSelection = ({Set<String> includedTags, Set<String> excludedTags});

class TagPickerSheet extends StatefulWidget {
  const TagPickerSheet({
    super.key,
    required this.includedTags,
    required this.excludedTags,
  });

  final Set<String> includedTags;
  final Set<String> excludedTags;

  static Future<TagSelection?> show(
    BuildContext context, {
    Set<String> includedTags = const {},
    Set<String> excludedTags = const {},
  }) {
    return showModalBottomSheet<TagSelection>(
      context: context,
      backgroundColor: context.kikoPalette.surface,
      elevation: 0,
      isScrollControlled: true,
      useSafeArea: true,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => TagPickerSheet(
        includedTags: includedTags,
        excludedTags: excludedTags,
      ),
    );
  }

  @override
  State<TagPickerSheet> createState() => _TagPickerSheetState();
}

class _TagPickerSheetState extends State<TagPickerSheet> {
  late TagSelection _selection = (
    includedTags: Set.of(widget.includedTags),
    excludedTags: Set.of(widget.excludedTags),
  );

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: FractionallySizedBox(
          heightFactor: 0.9,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '标签',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: TagBrowserPanel(
                  includedTags: _selection.includedTags,
                  excludedTags: _selection.excludedTags,
                  onChanged: (selection) =>
                      setState(() => _selection = selection),
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: p.border)),
                ),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, _selection),
                  child: const Text('应用标签'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Place this panel in a parent that gives it a bounded height.
class TagBrowserPanel extends ConsumerStatefulWidget {
  const TagBrowserPanel({
    super.key,
    required this.includedTags,
    required this.excludedTags,
    required this.onChanged,
  });

  final Set<String> includedTags;
  final Set<String> excludedTags;
  final ValueChanged<TagSelection> onChanged;

  @override
  ConsumerState<TagBrowserPanel> createState() => _TagBrowserPanelState();
}

class _TagBrowserPanelState extends ConsumerState<TagBrowserPanel> {
  var _query = '';
  var _excludeMode = false;

  void _toggle(String name, {bool? forceExclude}) {
    final included = Set.of(widget.includedTags);
    final excluded = Set.of(widget.excludedTags);
    final useExclude = forceExclude ?? _excludeMode;
    final selected = useExclude ? excluded : included;
    if (!selected.remove(name)) {
      (useExclude ? included : excluded).remove(name);
      selected.add(name);
    }
    widget.onChanged((includedTags: included, excludedTags: excluded));
  }

  void _clearAll() {
    widget.onChanged((includedTags: <String>{}, excludedTags: <String>{}));
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final catalog = ref.watch(tagCatalogProvider);
    final knownTags = catalog.isLoading ? null : catalog.asData?.value;
    final selected = {...widget.includedTags, ...widget.excludedTags};
    final tags = knownTags ?? const <TagCatalogItem>[];
    final visible = _query.isEmpty
        ? tags
        : tags.where((tag) => tag.matches(_query, locale)).toList();

    Widget chip(String name, String label) => TagSelectionChip(
      label: label,
      included: widget.includedTags.contains(name),
      excluded: widget.excludedTags.contains(name),
      onTap: () => _toggle(name),
    );

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: '搜索标签（支持中/日/英多词）',
                    isDense: true,
                  ),
                  onChanged: (value) =>
                      setState(() => _query = value.trim().toLowerCase()),
                ),
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: const Text('排除模式'),
                selected: _excludeMode,
                onSelected: (value) => setState(() => _excludeMode = value),
              ),
            ],
          ),
        ),
        if (selected.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '已选标签（包含 ${widget.includedTags.length} · 排除 ${widget.excludedTags.length}）',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ),
                    TextButton(
                      onPressed: _clearAll,
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: const Text('清空'),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final name in widget.includedTags)
                      chip(name, catalogTagLabel(name, tags, locale)),
                    for (final name in widget.excludedTags)
                      chip(name, catalogTagLabel(name, tags, locale)),
                  ],
                ),
              ],
            ),
          ),
        Expanded(
          child: CustomScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              if (_query.isEmpty && tags.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.all(16),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (tags.isNotEmpty) ...[
                          Text(
                            '热门标签',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          Wrap(
                            spacing: 6,
                            children: [
                              for (final tag in tags.take(36))
                                chip(
                                  tag.name,
                                  '${tag.labelFor(locale)} (${tag.count})',
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '全部标签',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              if (catalog.isLoading || visible.isEmpty)
                SliverToBoxAdapter(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: catalog.isLoading
                          ? const CircularProgressIndicator()
                          : catalog.hasError
                          ? TextButton(
                              onPressed: () =>
                                  ref.invalidate(tagCatalogProvider),
                              child: const Text('标签加载失败，重试'),
                            )
                          : const Text('没有匹配的标签'),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverList.builder(
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final tag = visible[index];
                      final isExcluded = widget.excludedTags.contains(tag.name);
                      final p = context.kikoPalette;
                      return Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: chip(
                                tag.name,
                                '${tag.labelFor(locale)} (${tag.count})',
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: isExcluded ? '取消排除' : '排除该标签',
                            visualDensity: VisualDensity.compact,
                            onPressed: () =>
                                _toggle(tag.name, forceExclude: true),
                            icon: Icon(
                              isExcluded
                                  ? Icons.remove_circle
                                  : Icons.remove_circle_outline,
                              size: 18,
                              color: isExcluded ? p.red : p.muted,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class TagSelectionChip extends StatelessWidget {
  const TagSelectionChip({
    super.key,
    required this.label,
    required this.included,
    required this.excluded,
    required this.onTap,
  });

  final String label;
  final bool included;
  final bool excluded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final color = excluded ? p.red : p.accent;
    return FilterChip(
      label: Text(
        excluded ? '− $label' : label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      labelStyle: TextStyle(
        fontSize: 12,
        color: excluded ? p.red : p.text,
        decoration: excluded ? TextDecoration.lineThrough : null,
      ),
      selected: included || excluded,
      showCheckmark: false,
      onSelected: (_) => onTap(),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      side: BorderSide(color: included || excluded ? color : p.border),
      selectedColor: color.withValues(alpha: 0.13),
      backgroundColor: p.surface2,
      visualDensity: VisualDensity.compact,
    );
  }
}
