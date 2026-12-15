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

class WholeWorkAsrSheet extends ConsumerStatefulWidget {
  const WholeWorkAsrSheet({
    super.key,
    required this.work,
    required this.items,
    this.currentFolderPath = '',
    this.localDirectory,
    this.fileTree,
    this.polishService,
  });

  final Work work;
  final List<WorkAudioItem> items;
  final String currentFolderPath;
  final String? localDirectory;
  final List<dynamic>? fileTree;
  final SubtitlePolishService? polishService;

  static Future<void> show(
    BuildContext context, {
    required Work work,
    required List<WorkAudioItem> items,
    String currentFolderPath = '',
    String? localDirectory,
    List<dynamic>? fileTree,
  }) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: false,
    isDismissible: false,
    backgroundColor: context.kikoPalette.surface,
    elevation: 0,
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
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surface2,
        borderRadius: BorderRadius.circular(12),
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
          const SizedBox(height: 8),
          const Text('汉化模式', style: TextStyle(fontSize: 13)),
          const SizedBox(height: 4),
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
          const SizedBox(height: 8),
          const Text('思考强度', style: TextStyle(fontSize: 13)),
          const SizedBox(height: 4),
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
          const SizedBox(height: 6),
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
        !_autoPolish || (!_loadingPolishConfig && _polishConfig?.hasApiKey == true);

    return PopScope(
      canPop: enabled,
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 180),
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * (_autoPolish ? 0.88 : 0.79),
            child: Column(
              children: [
                ListTile(
                  title: const Text('整部作品听写'),
                  subtitle: Text(
                    widget.work.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: IconButton(
                    tooltip: '关闭',
                    onPressed: enabled ? () => Navigator.pop(context) : null,
                    icon: const Icon(Icons.close),
                  ),
                ),
                Expanded(
                  child: CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(
                        child: Column(
                          children: [
                            if (widget.currentFolderPath.isNotEmpty)
                              SegmentedButton<bool>(
                                segments: const [
                                  ButtonSegment(value: false, label: Text('当前目录')),
                                  ButtonSegment(value: true, label: Text('整部作品')),
                                ],
                                selected: {_wholeWork},
                                onSelectionChanged: enabled
                                    ? (value) => setState(() {
                                          _wholeWork = value.single;
                                          _selectedFormat = null;
                                        })
                                    : null,
                              ),
                            if (formats.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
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
                                              ? (_) => setState(
                                                    () => _selectedFormat = null,
                                                  )
                                              : null,
                                        ),
                                      ),
                                      for (final fmt in formats)
                                        Padding(
                                          padding: const EdgeInsets.only(right: 8),
                                          child: ChoiceChip(
                                            label: Text(
                                              '$fmt (${formatCounts[fmt]})',
                                            ),
                                            selected: activeFormat == fmt,
                                            onSelected: enabled
                                                ? (_) => setState(
                                                      () => _selectedFormat =
                                                          activeFormat == fmt
                                                              ? null
                                                              : fmt,
                                                    )
                                                : null,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            SwitchListTile(
                              dense: true,
                              title: const Text('跳过已有字幕'),
                              value: _skipExisting,
                              onChanged: enabled
                                  ? (value) =>
                                      setState(() => _skipExisting = value)
                                  : null,
                            ),
                            SwitchListTile(
                              dense: true,
                              title: const Text('听写后自动 AI 汉化'),
                              subtitle: const Text('全部听写完成后按整部作品合并润色/翻译'),
                              value: _autoPolish,
                              onChanged: enabled
                                  ? (value) {
                                      setState(() => _autoPolish = value);
                                      if (value && _polishConfig == null) {
                                        _loadPolishConfig();
                                      }
                                    }
                                  : null,
                            ),
                            if (_autoPolish)
                              _buildAutoPolishPanel(palette, enabled),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 2,
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    '共 ${visible.length} 轨',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurfaceVariant,
                                        ),
                                  ),
                                  const Spacer(),
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    onPressed: enabled
                                        ? () => setState(() {
                                            _excluded.removeAll(
                                              visible.where(_eligible),
                                            );
                                          })
                                        : null,
                                    child: const Text('全选'),
                                  ),
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    onPressed: enabled
                                        ? () => setState(() {
                                            for (final item in visible.where(
                                              _eligible,
                                            )) {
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
                            const Divider(height: 1),
                          ],
                        ),
                      ),
                      if (visible.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(
                            child: Text(
                              activeFormat != null
                                  ? '当前筛选格式 ($activeFormat) 下没有音轨'
                                  : '此目录没有可听写的音轨',
                            ),
                          ),
                        )
                      else
                        SliverList(
                          delegate: SliverChildBuilderDelegate((context, index) {
                            final item = visible[index];
                            return CheckboxListTile(
                              dense: true,
                              title: Text(item.track.title),
                              value:
                                  _eligible(item) && !_excluded.contains(item),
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
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.surfaceContainerHighest,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        _formatOf(item),
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall
                                            ?.copyWith(fontSize: 11),
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.surfaceContainerHighest,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        item.folderPath.isEmpty
                                            ? '根目录'
                                            : item.folderPath,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall
                                            ?.copyWith(fontSize: 11),
                                      ),
                                    ),
                                    if (item.hasSubtitle)
                                      Tooltip(
                                        message:
                                            item.subtitleSourceLabel ?? '已有字幕',
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.primaryContainer,
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                          ),
                                          child: Text(
                                            '已有字幕',
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall
                                                ?.copyWith(
                                                  fontSize: 11,
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .onPrimaryContainer,
                                                ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          }, childCount: visible.length),
                        ),
                    ],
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
}
