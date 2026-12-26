import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/llm_api_protocol.dart';
import '../models/work.dart';
import '../providers/local_asr_provider.dart';
import '../screens/llm_settings_screen.dart';
import '../services/local_asr_service.dart';
import '../services/script_attachment.dart';
import '../services/subtitle_polish_service.dart';
import '../services/work_audio_collector.dart';
import '../utils/kiko_next_palette.dart';
import '../utils/snackbar_util.dart';
import 'script_picker_section.dart';
import 'studio_menu.dart';

class WholeWorkAsrSheet extends ConsumerStatefulWidget {
  const WholeWorkAsrSheet({
    super.key,
    required this.work,
    required this.items,
    this.currentFolderPath = '',
    this.localDirectory,
    this.fileTree,
    this.polishService,
    this.pageSize = 8,
  });

  final Work work;
  final List<WorkAudioItem> items;
  final String currentFolderPath;
  final String? localDirectory;
  final List<dynamic>? fileTree;
  final SubtitlePolishService? polishService;
  final int pageSize;

  static Future<void> show(
    BuildContext context, {
    required Work work,
    required List<WorkAudioItem> items,
    String currentFolderPath = '',
    String? localDirectory,
    List<dynamic>? fileTree,
  }) => showStudioBottomSheet<void>(
    context: context,
    enableDrag: false,
    isDismissible: false,
    builder: (context) => WholeWorkAsrSheet(
      work: work,
      items: items,
      currentFolderPath: currentFolderPath,
      localDirectory: localDirectory,
      fileTree: fileTree,
    ),
  );

  @override
  ConsumerState<WholeWorkAsrSheet> createState() => _WholeWorkAsrSheetState();
}

class _WholeWorkAsrSheetState extends ConsumerState<WholeWorkAsrSheet> {
  final _excluded = <WorkAudioItem>{};
  late final TextEditingController _hint;
  late final SubtitlePolishService _polishService;
  bool _wholeWork = true;
  bool _skipExisting = true;
  String? _selectedFormat;
  bool _submitting = false;
  int _pageIndex = 0; // Track list pagination (0-based)
  int _sectionTab = 0; // 0: 音轨选择, 1: AI 汉化配置

  bool _autoPolish = false;
  SubtitlePolishMode _polishMode = SubtitlePolishMode.naturalZh;
  LLMThinkingEffort? _thinkingEffort;
  ScriptAttachment? _script;
  SubtitlePolishConfigStatus? _polishConfig;
  bool _loadingPolishConfig = false;

  @override
  void initState() {
    super.initState();
    _polishService = widget.polishService ?? SubtitlePolishService();
    final title = widget.work.title.trim();
    _hint = TextEditingController(text: title.length <= 80 ? title : null);
    _loadPolishConfig();
  }

  @override
  void dispose() {
    _hint.dispose();
    super.dispose();
  }

  Future<void> _loadPolishConfig() async {
    if (!mounted) return;
    setState(() => _loadingPolishConfig = true);
    SubtitlePolishConfigStatus? config;
    try {
      config = await _polishService.loadConfigStatus();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _polishConfig = config;
      _loadingPolishConfig = false;
    });
  }

  Future<void> _openLlmSettings() async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => const LLMSettingsScreen()));
    if (!mounted) return;
    await _loadPolishConfig();
  }

  static String _formatOf(WorkAudioItem item) {
    final ext = p
        .extension(item.track.title)
        .replaceFirst('.', '')
        .trim()
        .toUpperCase();
    return ext.isEmpty ? '未知' : ext;
  }

  bool _eligible(WorkAudioItem item) => !_skipExisting || !item.hasSubtitle;

  Future<void> _submit(List<WorkAudioItem> selected) async {
    setState(() => _submitting = true);
    try {
      final stemCounts = <String, int>{};
      for (final item in selected) {
        final stem = LocalAsrService.sanitizeOutputBaseName(
          item.track.title,
        ).toLowerCase();
        stemCounts.update(stem, (value) => value + 1, ifAbsent: () => 1);
      }
      final autoPolish = _autoPolish
          ? LocalAsrAutoPolishConfig(
              mode: _polishMode,
              thinkingEffort: _thinkingEffort,
              contextHint: _hint.text.trim(),
              script: _script,
            )
          : null;
      final count = await ref
          .read(localAsrProvider.notifier)
          .enqueueTracksBatch([
            for (final item in selected)
              (
                track: item.track,
                work: widget.work,
                outputBaseName:
                    stemCounts[LocalAsrService.sanitizeOutputBaseName(
                              item.track.title,
                            ).toLowerCase()] ==
                            1
                        ? LocalAsrService.sanitizeOutputBaseName(
                            item.track.title,
                          )
                        : item.outputBaseName,
              ),
          ], autoPolish: autoPolish);
      if (!mounted) return;
      SnackBarUtil.showSuccess(
        context,
        count == 0
            ? '所选音轨已在队列中'
            : _autoPolish
            ? '已将 $count 条音轨加入听写队列，完成后将自动合并汉化'
            : '已将 $count 条音轨加入听写队列',
      );
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      SnackBarUtil.showError(context, '提交听写任务失败：$error');
      setState(() => _submitting = false);
    }
  }

  Widget _buildAutoPolishPanel(KikoNextPalette palette, bool enabled) {
    final config = _polishConfig;
    final hasKey = config?.hasApiKey == true;
    final selectedEffort =
        _thinkingEffort ?? config?.thinkingEffort ?? LLMThinkingEffort.auto;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: palette.surface2,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: palette.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (config != null)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        '${config.model} · ${config.protocol.name}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: enabled && !_loadingPolishConfig
                        ? _openLlmSettings
                        : null,
                    child: const Text('配置 LLM'),
                  ),
                ],
              ),
              if (!_loadingPolishConfig && !hasKey)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    config == null ? '无法读取 LLM 配置' : '尚未配置 LLM API Key，请先配置',
                    style: TextStyle(color: palette.amber, fontSize: 12),
                  ),
                ),
              const SizedBox(height: 10),
              const Text('汉化模式', style: TextStyle(fontSize: 13)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final mode in SubtitlePolishMode.values)
                    ChoiceChip(
                      label: Text(mode.label),
                      selected: _polishMode == mode,
                      onSelected: enabled
                          ? (_) => setState(() => _polishMode = mode)
                          : null,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              const Text('思考强度', style: TextStyle(fontSize: 13)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final effort in LLMThinkingEffort.values)
                    ChoiceChip(
                      label: Text(effort.label),
                      selected: selectedEffort == effort,
                      onSelected: enabled
                          ? (_) => setState(() => _thinkingEffort = effort)
                          : null,
                    ),
                ],
              ),
              ScriptPickerSection(
                workId: widget.work.id,
                localDirectory: widget.localDirectory,
                fileTree: widget.fileTree,
                enabled: enabled,
                onChanged: (script) => setState(() => _script = script),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _hint,
                enabled: enabled,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: '角色 / 场景提示（可选）',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTrackStep({
    required BuildContext context,
    required KikoNextPalette palette,
    required List<WorkAudioItem> scopeItems,
    required Map<String, int> formatCounts,
    required List<String> formats,
    required String? activeFormat,
    required List<WorkAudioItem> visible,
    required bool enabled,
  }) {
    final perPage = widget.pageSize.clamp(1, 50);
    final totalPages = visible.isEmpty ? 1 : (visible.length / perPage).ceil();
    final safePage = _pageIndex.clamp(0, totalPages - 1);
    final start = safePage * perPage;
    final end = (start + perPage).clamp(0, visible.length);
    final pageItems = visible.sublist(start, end);

    return Column(
      children: [
        if (widget.currentFolderPath.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('当前目录')),
                ButtonSegment(value: true, label: Text('整部作品')),
              ],
              selected: {_wholeWork},
              onSelectionChanged: enabled
                  ? (value) => setState(() {
                      _wholeWork = value.single;
                      _selectedFormat = null;
                      _pageIndex = 0;
                    })
                  : null,
            ),
          ),
        if (formats.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text('全部 (${scopeItems.length})'),
                        selected: activeFormat == null,
                        onSelected: enabled
                            ? (_) => setState(() {
                                _selectedFormat = null;
                                _pageIndex = 0;
                              })
                            : null,
                      ),
                    ),
                    for (final fmt in formats)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text('$fmt (${formatCounts[fmt]})'),
                          selected: activeFormat == fmt,
                          onSelected: enabled
                              ? (_) => setState(() {
                                  _selectedFormat =
                                      activeFormat == fmt ? null : fmt;
                                  _pageIndex = 0;
                                })
                              : null,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        SwitchListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          title: const Text('跳过已有字幕'),
          value: _skipExisting,
          onChanged: enabled
              ? (value) => setState(() => _skipExisting = value)
              : null,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          child: Row(
            children: [
              Text(
                totalPages > 1
                    ? '共 ${visible.length} 轨 · 第 ${safePage + 1}/$totalPages 页'
                    : '共 ${visible.length} 轨',
                style: TextStyle(color: palette.muted, fontSize: 12),
              ),
              const Spacer(),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: enabled
                    ? () => setState(() {
                        _excluded.removeAll(visible.where(_eligible));
                      })
                    : null,
                child: const Text('全选'),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: enabled
                    ? () => setState(() {
                        for (final item in visible.where(_eligible)) {
                          if (!_excluded.remove(item)) {
                            _excluded.add(item);
                          }
                        }
                      })
                    : null,
                child: const Text('反选'),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: palette.border),
        Expanded(
          child: visible.isEmpty
              ? Center(
                  child: Text(
                    activeFormat != null
                        ? '当前筛选格式 ($activeFormat) 下没有音轨'
                        : '此目录没有可听写的音轨',
                    style: TextStyle(color: palette.muted),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: pageItems.length,
                  itemBuilder: (context, index) {
                    final item = pageItems[index];
                    return CheckboxListTile(
                      dense: true,
                      title: Text(
                        item.track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      value: _eligible(item) && !_excluded.contains(item),
                      onChanged: enabled && _eligible(item)
                          ? (checked) => setState(() {
                              if (checked == true) {
                                _excluded.remove(item);
                              } else {
                                _excluded.add(item);
                              }
                            })
                          : null,
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            _metaChip(palette, _formatOf(item)),
                            _metaChip(
                              palette,
                              item.folderPath.isEmpty ? '根目录' : item.folderPath,
                            ),
                            if (item.hasSubtitle)
                              Tooltip(
                                message: item.subtitleSourceLabel ?? '已有字幕',
                                child: _metaChip(
                                  palette,
                                  '已有字幕',
                                  highlighted: true,
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        if (totalPages > 1)
          Container(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: palette.border)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: enabled && safePage > 0
                      ? () => setState(() => _pageIndex = safePage - 1)
                      : null,
                  icon: const Icon(Icons.chevron_left_rounded, size: 18),
                  label: const Text('上一页'),
                ),
                Text(
                  '${safePage + 1} / $totalPages',
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: enabled && safePage < totalPages - 1
                      ? () => setState(() => _pageIndex = safePage + 1)
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded, size: 18),
                  label: const Text('下一页'),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _metaChip(
    KikoNextPalette palette,
    String text, {
    bool highlighted = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: highlighted
            ? palette.accent.withValues(alpha: 0.14)
            : palette.surface2,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          color: highlighted ? palette.accent : palette.muted,
          fontWeight: highlighted ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.kikoPalette;
    final state = ref.watch(localAsrProvider);
    final scopeItems = widget.items
        .where(
          (item) => _wholeWork || item.folderPath == widget.currentFolderPath,
        )
        .toList();
    final formatCounts = <String, int>{};
    for (final item in scopeItems) {
      final fmt = _formatOf(item);
      formatCounts.update(fmt, (value) => value + 1, ifAbsent: () => 1);
    }
    final formats = formatCounts.keys.toList()..sort();
    final activeFormat =
        _selectedFormat != null && formatCounts.containsKey(_selectedFormat)
            ? _selectedFormat
            : null;
    final visible = activeFormat == null
        ? scopeItems
        : scopeItems.where((item) => _formatOf(item) == activeFormat).toList();
    final selected = visible
        .where((item) => _eligible(item) && !_excluded.contains(item))
        .toList();
    final enabled = !_submitting;
    final polishReady =
        !_autoPolish ||
        (!_loadingPolishConfig && _polishConfig?.hasApiKey == true);

    return PopScope(
      canPop: enabled,
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 180),
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.80,
            child: Column(
              children: [
                StudioSheetHeader(
                  title: '整部作品听写',
                  subtitle: widget.work.title,
                  onClose: enabled ? () => Navigator.pop(context) : null,
                ),
                // Compact auto-polish switch + 2-page step switcher when enabled
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: Material(
                    color: palette.surface2,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: palette.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        SwitchListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                          ),
                          title: const Text(
                            '听写后自动 AI 汉化',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: const Text(
                            '全部听写完成后按整部作品合并润色/翻译',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          value: _autoPolish,
                          onChanged: enabled
                              ? (value) {
                                  setState(() {
                                    _autoPolish = value;
                                    _sectionTab = value ? 1 : 0;
                                  });
                                  if (value && _polishConfig == null) {
                                    _loadPolishConfig();
                                  }
                                }
                              : null,
                        ),
                        if (_autoPolish) ...[
                          Divider(height: 1, color: palette.border),
                          Padding(
                            padding: const EdgeInsets.all(6),
                            child: Row(
                              children: [
                                Expanded(
                                  child: _stepPill(
                                    palette,
                                    label: '1. 选择音轨 (${selected.length})',
                                    selected: _sectionTab == 0,
                                    onTap: () =>
                                        setState(() => _sectionTab = 0),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: _stepPill(
                                    palette,
                                    label: '2. AI 汉化配置',
                                    selected: _sectionTab == 1,
                                    onTap: () =>
                                        setState(() => _sectionTab = 1),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: _autoPolish && _sectionTab == 1
                      ? _buildAutoPolishPanel(palette, enabled)
                      : _buildTrackStep(
                          context: context,
                          palette: palette,
                          scopeItems: scopeItems,
                          formatCounts: formatCounts,
                          formats: formats,
                          activeFormat: activeFormat,
                          visible: visible,
                          enabled: enabled,
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_submitting) const LinearProgressIndicator(),
                      if (!state.isLoading && !state.runtimeInfo.supported)
                        const Text('本地听写仅在 Android 上可用'),
                      FilledButton(
                        onPressed:
                            enabled &&
                                selected.isNotEmpty &&
                                state.runtimeInfo.supported &&
                                polishReady
                            ? () => _submit(selected)
                            : null,
                        child: Text(
                          _autoPolish
                              ? '开始批量听写并自动汉化 (${selected.length} 条)'
                              : '开始批量听写 (${selected.length} 条)',
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _stepPill(
    KikoNextPalette palette, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? palette.accent : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: selected ? Colors.white : palette.muted,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
