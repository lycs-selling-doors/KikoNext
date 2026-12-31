// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/local_translate_models.dart';
import '../providers/local_translate_provider.dart';
import '../services/local_translate_service.dart';
import '../utils/kiko_next_palette.dart';
import '../utils/snackbar_util.dart';
import '../widgets/confirmation_dialog.dart';
import '../widgets/kiko_next_brand.dart';

class LocalTranslateScreen extends ConsumerStatefulWidget {
  const LocalTranslateScreen({super.key});

  @override
  ConsumerState<LocalTranslateScreen> createState() =>
      _LocalTranslateScreenState();
}

class _LocalTranslateScreenState extends ConsumerState<LocalTranslateScreen> {
  final TextEditingController _customBaseController = TextEditingController();
  String? _syncedCustomBaseUrl;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(localTranslateProvider.notifier).refreshAll();
    });
  }

  @override
  void dispose() {
    _customBaseController.dispose();
    super.dispose();
  }

  String _formatSize(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GiB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }

  Future<void> _downloadModel(LocalTranslateModelEntry entry) async {
    final settings = ref.read(localTranslateProvider).status.settings;
    final customUrl = settings.mirrorMode == 'custom'
        ? _customBaseController.text.trim()
        : null;
    await ref
        .read(localTranslateProvider.notifier)
        .startModelDownload(
          modelId: entry.id,
          mirrorMode: settings.mirrorMode,
          customBaseUrl: customUrl,
        );
  }

  Future<void> _importModel({String? modelId}) async {
    final ok = await ref
        .read(localTranslateProvider.notifier)
        .importModel(modelId: modelId);
    if (!mounted) return;
    if (ok) {
      SnackBarUtil.showSuccess(context, '已导入 PLaMo 3 离线翻译模型');
    }
  }

  Future<void> _deleteModel(LocalTranslateModelEntry entry) async {
    final confirmed = await showCommonConfirmationDialog(
      context: context,
      title: '移除离线翻译模型',
      content: Text('确定删除 ${entry.displayName} 的本地权重文件吗？删除后需重新导入。'),
      confirmLabel: '删除',
      variant: ConfirmationDialogVariant.danger,
    );
    if (confirmed != true || !mounted) return;
    await ref.read(localTranslateProvider.notifier).deleteModel(entry.id);
    if (mounted) SnackBarUtil.showSuccess(context, '已移除 ${entry.displayName}');
  }

  void _openGlossarySheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: context.kikoPalette.surface,
      builder: (_) => const _GlossaryBrowserSheet(),
    );
  }

  void _openLogsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: context.kikoPalette.surface,
      builder: (_) => const _LocalTranslateLogsSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final state = ref.watch(localTranslateProvider);
    final notifier = ref.read(localTranslateProvider.notifier);
    final status = state.status;
    final runtime = status.runtime;
    final settings = status.settings;
    final glossary = status.glossary;
    final supported = runtime.supported;
    final busy = state.isBusy || status.importing || status.downloading;
    if (_syncedCustomBaseUrl != settings.customBaseUrl) {
      _syncedCustomBaseUrl = settings.customBaseUrl;
      if (_customBaseController.text.trim() != (settings.customBaseUrl ?? '')) {
        _customBaseController.text = settings.customBaseUrl ?? '';
      }
    }

    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(
        backgroundColor: p.bg,
        elevation: 0,
        title: Text(
          '本地离线翻译 · PLaMo 3',
          style: TextStyle(
            color: p.text,
            fontSize: 17.5,
            fontWeight: FontWeight.w800,
          ),
        ),
        actions: [
          IconButton(
            tooltip: '运行日志',
            onPressed: _openLogsSheet,
            icon: Icon(Icons.receipt_long_outlined, color: p.muted),
          ),
          IconButton(
            tooltip: '刷新状态',
            onPressed: notifier.refreshAll,
            icon: Icon(Icons.refresh, color: p.muted),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: [
          if (!supported)
            FlatSectionCard(
              color: p.orange.withValues(alpha: 0.10),
              borderColor: p.orange.withValues(alpha: 0.4),
              padding: const EdgeInsets.all(14),
              child: Text(
                '端侧 PLaMo 3 离线翻译目前仅支持 Android ARM64 设备。',
                style: TextStyle(color: p.orange, fontSize: 13),
              ),
            ),
          if (state.errorMessage != null) ...[
            FlatSectionCard(
              color: p.red.withValues(alpha: 0.10),
              borderColor: p.red.withValues(alpha: 0.45),
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Icon(Icons.error_outline, color: p.red, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      state.errorMessage!,
                      style: TextStyle(color: p.red, fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          FlatSectionCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.translate_rounded, color: p.accent, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'PLaMo 3 ASMR V2 本地模型',
                        style: TextStyle(
                          color: p.text,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    FlatBadgePill(
                      label: status.installed
                          ? (status.verified ? '已校验就绪' : '已导入')
                          : '未导入',
                      color: (status.installed ? p.green : p.orange).withValues(
                        alpha: 0.14,
                      ),
                      textColor: status.installed ? p.green : p.orange,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '复用内置 ${runtime.runtimeLabel} 运行时，完全离线完成日语到简体中文翻译。支持在线断点续传下载或本地导入 GGUF 并自动校验 SHA-256。',
                  style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.5),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text(
                      '下载源',
                      style: TextStyle(
                        color: p.text,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: p.surface2,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: p.border),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: settings.mirrorMode,
                          isDense: true,
                          dropdownColor: p.surface,
                          borderRadius: BorderRadius.circular(10),
                          style: TextStyle(
                            color: p.text,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'hf_mirror',
                              child: Text('HF 镜像（国内推荐）'),
                            ),
                            DropdownMenuItem(
                              value: 'huggingface',
                              child: Text('Hugging Face 官方'),
                            ),
                            DropdownMenuItem(
                              value: 'custom',
                              child: Text('自定义目录地址'),
                            ),
                          ],
                          onChanged: supported && !busy
                              ? (mode) {
                                  if (mode != null) {
                                    notifier.updateSettings(
                                      settings.copyWith(mirrorMode: mode),
                                    );
                                  }
                                }
                              : null,
                        ),
                      ),
                    ),
                  ],
                ),
                if (settings.mirrorMode == 'custom') ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: _customBaseController,
                    enabled: supported && !busy,
                    decoration: const InputDecoration(
                      labelText: '自定义 GGUF 目录 URL',
                      hintText: 'https://example.com/plamo-v2/',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (value) {
                      final trimmed = value.trim();
                      notifier.updateSettings(
                        settings.copyWith(
                          customBaseUrl: trimmed.isEmpty ? null : trimmed,
                          clearCustomBaseUrl: trimmed.isEmpty,
                        ),
                      );
                    },
                  ),
                ],
                if (status.downloadError != null &&
                    status.downloadError!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    status.downloadError!,
                    style: TextStyle(color: p.red, fontSize: 12),
                  ),
                ],
                const SizedBox(height: 10),
                for (final entry in status.models) ...[
                  _buildModelCard(
                    p,
                    status: status,
                    entry: entry,
                    selected: entry.id == status.activeModelId,
                    supported: supported,
                    busy: busy,
                  ),
                  const SizedBox(height: 10),
                ],
                OutlinedButton.icon(
                  onPressed: supported && !busy ? () => _importModel() : null,
                  icon: status.importing
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.file_open_outlined, size: 17),
                  label: Text(
                    status.importing
                        ? '正在导入并校验 SHA-256…'
                        : '本地导入 GGUF（自动识别 0.8B / 2B）',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          FlatSectionCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.menu_book_rounded, color: p.green, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '内置 ASMR / 日语术语库',
                        style: TextStyle(
                          color: p.text,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    FlatBadgePill(
                      label: glossary.ready
                          ? '${glossary.count} 条 · ${glossary.version}'
                          : '未载入',
                      color: (glossary.ready ? p.green : p.dim).withValues(
                        alpha: 0.14,
                      ),
                      textColor: glossary.ready ? p.green : p.dim,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '翻译时自动按「最长非重叠 + 纯片假名 / 纯汉字 / 纯平假名边界保护」检索，每句最多注入 ${glossary.maxTermsPerSentence} 条 PFML3 术语提示，显著修正冷门词、和食与外来语误译。',
                  style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.5),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('启用术语库提示注入'),
                  subtitle: const Text('推荐开启，0.8B 与 2B 模型均原生支持 PFML3 术语槽'),
                  value: settings.glossaryEnabled,
                  onChanged: supported
                      ? (v) => notifier.updateSettings(
                          settings.copyWith(glossaryEnabled: v),
                        )
                      : null,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('携带上一句日语语境 (context)'),
                  subtitle: const Text('连续台词与字幕翻译时保留前一句日文以统一称呼与语气'),
                  value: settings.useContext,
                  onChanged: supported
                      ? (v) => notifier.updateSettings(
                          settings.copyWith(useContext: v),
                        )
                      : null,
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  onPressed: supported && glossary.ready
                      ? _openGlossarySheet
                      : null,
                  icon: const Icon(Icons.search_rounded, size: 17),
                  label: Text('浏览与测试术语库（${glossary.count} 条）'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          FlatSectionCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.developer_board, color: p.accent, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '推理引擎与端侧自检',
                        style: TextStyle(
                          color: p.text,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    FlatBadgePill(
                      label: runtime.modelLoaded ? '已加载' : '未加载',
                      color: runtime.modelLoaded
                          ? p.green.withValues(alpha: 0.14)
                          : p.surface2,
                      textColor: runtime.modelLoaded ? p.green : p.dim,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  [
                    runtime.runtimeLabel,
                    if (runtime.activeBackend != null)
                      runtime.activeBackend == 'HTP0' && runtime.totalLayers > 0
                          ? 'HTP0 (${runtime.offloadedLayers}/${runtime.totalLayers} 层)'
                          : runtime.activeBackend!,
                    status.activeDisplayName,
                  ].join(' · '),
                  style: TextStyle(color: p.muted, fontSize: 12.5),
                ),
                const SizedBox(height: 12),
                if (!runtime.cpuOnly) ...[
                  Text(
                    '推理后端（高通 Hexagon HTP0 NPU）',
                    style: TextStyle(
                      color: p.text,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final mode in runtime.supportedBackends)
                        ChoiceChip(
                          label: Text(switch (mode) {
                            'auto' => '自动（优先 HTP0）',
                            'HTP0' => 'Hexagon HTP0 NPU',
                            _ => 'CPU',
                          }),
                          selected: settings.backendMode == mode,
                          onSelected: supported
                              ? (_) => notifier.updateSettings(
                                  settings.copyWith(backendMode: mode),
                                )
                              : null,
                        ),
                    ],
                  ),
                  if (runtime.htpProbeMessage != null &&
                      runtime.htpProbeMessage!.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      runtime.htpProbeMessage!,
                      style: TextStyle(
                        color: runtime.htpVerified ? p.green : p.muted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                ],
                Text(
                  'CPU 推理线程数',
                  style: TextStyle(
                    color: p.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final t in [2, 4, 6])
                      ChoiceChip(
                        label: Text(t == 4 ? '$t 线程（推荐）' : '$t 线程'),
                        selected: settings.threads == t,
                        onSelected: supported
                            ? (_) => notifier.updateSettings(
                                settings.copyWith(threads: t),
                              )
                            : null,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '空闲自动释放内存',
                  style: TextStyle(
                    color: p.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final m in [0, 2, 5, 10])
                      ChoiceChip(
                        label: Text(m == 0 ? '不自动释放' : '$m 分钟'),
                        selected: settings.idleUnloadMinutes == m,
                        onSelected: supported
                            ? (_) => notifier.updateSettings(
                                settings.copyWith(idleUnloadMinutes: m),
                              )
                            : null,
                      ),
                  ],
                ),
                if (state.lastSelfTest case final test?) ...[
                  const SizedBox(height: 12),
                  FlatSectionCard(
                    color: p.surface2,
                    borderColor: (test.ok ? p.green : p.red).withValues(
                      alpha: 0.45,
                    ),
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          test.ok
                              ? [
                                  '自检通过',
                                  if (test.backend == 'HTP0' &&
                                      test.totalLayers > 0)
                                    'HTP0 (${test.offloadedLayers}/${test.totalLayers} 层)'
                                  else
                                    test.backend,
                                  '加载 ${test.loadMs} ms',
                                  '推理 ${test.inferMs} ms',
                                ].join(' · ')
                              : '自检失败 · ${test.message}',
                          style: TextStyle(
                            color: test.ok ? p.green : p.red,
                            fontWeight: FontWeight.w700,
                            fontSize: 12.5,
                          ),
                        ),
                        if (test.ok) ...[
                          const SizedBox(height: 6),
                          Text(
                            '原文：${test.sampleInput}',
                            style: TextStyle(color: p.muted, fontSize: 12),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '译文：${test.sampleOutput}',
                            style: TextStyle(color: p.text, fontSize: 12.5),
                          ),
                          if (test.matchedTerms.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              '命中术语：${test.matchedTerms.map((t) => '${t.ja} → ${t.zh}').join('、')}',
                              style: TextStyle(color: p.accent, fontSize: 12),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed:
                          supported &&
                              status.installed &&
                              !busy &&
                              !state.isRunningSelfTest
                          ? notifier.runSelfTest
                          : null,
                      icon: state.isRunningSelfTest
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.play_arrow_rounded, size: 18),
                      label: Text(
                        state.isRunningSelfTest ? '正在自检…' : '运行端侧翻译自检',
                      ),
                    ),
                    if (runtime.modelLoaded)
                      OutlinedButton.icon(
                        onPressed: supported && !busy
                            ? notifier.unloadRuntime
                            : null,
                        icon: const Icon(Icons.memory_rounded, size: 17),
                        label: const Text('立即释放内存'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModelCard(
    KikoNextPalette p, {
    required LocalTranslateStatus status,
    required LocalTranslateModelEntry entry,
    required bool selected,
    required bool supported,
    required bool busy,
  }) {
    final notifier = ref.read(localTranslateProvider.notifier);
    final isDownloadingThis =
        status.downloading && status.downloadingModelId == entry.id;
    final hasPartial = !entry.installed && entry.partialBytes > 0;
    final pct = (status.downloadProgress * 100).clamp(0, 100).round();
    return Material(
      color: selected ? p.accent.withValues(alpha: 0.08) : p.surface2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: selected ? p.accent : p.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: supported && !busy ? () => notifier.selectModel(entry.id) : null,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    selected
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    size: 18,
                    color: selected ? p.accent : p.muted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      entry.displayName,
                      style: TextStyle(
                        color: p.text,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  FlatBadgePill(
                    label: isDownloadingThis
                        ? '下载中 $pct%'
                        : entry.installed
                        ? (entry.verified ? '已校验' : '自定义 GGUF')
                        : hasPartial
                        ? '可续传'
                        : '未下载',
                    color:
                        (isDownloadingThis
                                ? p.accent
                                : entry.installed
                                ? p.green
                                : p.dim)
                            .withValues(alpha: 0.14),
                    textColor: isDownloadingThis
                        ? p.accent
                        : entry.installed
                        ? p.green
                        : p.dim,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                entry.subtitle,
                style: TextStyle(color: p.muted, fontSize: 12, height: 1.4),
              ),
              const SizedBox(height: 4),
              Text(
                '${entry.fileName}（${_formatSize(entry.installed ? entry.actualSize : entry.expectedSize)}）',
                style: TextStyle(color: p.dim, fontSize: 11.5),
              ),
              if (isDownloadingThis) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: status.totalBytes > 0 ? status.downloadProgress : null,
                  color: p.accent,
                  backgroundColor: p.track,
                ),
                const SizedBox(height: 4),
                Text(
                  status.downloadedBytes >= entry.expectedSize &&
                          entry.expectedSize > 0
                      ? '下载完成，正在校验 SHA-256…'
                      : '${_formatSize(status.downloadedBytes)} / ${_formatSize(status.totalBytes > 0 ? status.totalBytes : entry.expectedSize)}（$pct%）',
                  style: TextStyle(color: p.muted, fontSize: 11.5),
                ),
              ] else if (hasPartial) ...[
                const SizedBox(height: 4),
                Text(
                  '已缓存 ${_formatSize(entry.partialBytes)} / ${_formatSize(entry.expectedSize)}，支持断点续传',
                  style: TextStyle(color: p.accent, fontSize: 11.5),
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (isDownloadingThis)
                    OutlinedButton.icon(
                      onPressed: supported
                          ? notifier.cancelModelDownload
                          : null,
                      icon: const Icon(Icons.close_rounded, size: 15),
                      label: const Text('暂停 / 取消'),
                    )
                  else ...[
                    if (!entry.installed)
                      FilledButton.tonalIcon(
                        onPressed: supported && !busy
                            ? () => _downloadModel(entry)
                            : null,
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: Text(hasPartial ? '继续下载' : '在线下载'),
                      ),
                    OutlinedButton.icon(
                      onPressed: supported && !busy
                          ? () => _importModel(modelId: entry.id)
                          : null,
                      icon: const Icon(Icons.folder_open, size: 15),
                      label: Text(entry.installed ? '重新导入' : '本地导入'),
                    ),
                    if (entry.installed)
                      TextButton.icon(
                        onPressed: supported && !busy
                            ? () => _deleteModel(entry)
                            : null,
                        icon: Icon(
                          Icons.delete_outline,
                          size: 15,
                          color: p.red,
                        ),
                        label: Text('删除', style: TextStyle(color: p.red)),
                      ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GlossaryBrowserSheet extends StatefulWidget {
  const _GlossaryBrowserSheet();

  @override
  State<_GlossaryBrowserSheet> createState() => _GlossaryBrowserSheetState();
}

class _GlossaryBrowserSheetState extends State<_GlossaryBrowserSheet> {
  final _search = TextEditingController();
  final _probe = TextEditingController(text: 'あ、さきいか天無くなってる……好きだったんだけどな');
  List<PlamoGlossaryTerm> _terms = const [];
  List<PlamoGlossaryTerm> _hits = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadTerms();
    _runProbe(_probe.text);
  }

  @override
  void dispose() {
    _search.dispose();
    _probe.dispose();
    super.dispose();
  }

  Future<void> _loadTerms([String? query]) async {
    final items = await LocalTranslateService.instance.getGlossaryTerms(
      query: query,
      limit: 600,
    );
    if (!mounted) return;
    setState(() {
      _terms = items;
      _loading = false;
    });
  }

  Future<void> _runProbe(String text) async {
    final hits = await LocalTranslateService.instance.matchGlossary(text);
    if (!mounted) return;
    setState(() => _hits = hits);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.78,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'PLaMo 3 术语库浏览与匹配测试',
                style: TextStyle(
                  color: p.text,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _probe,
                decoration: const InputDecoration(
                  labelText: '输入日语句子测试边界匹配（最多命中 3 条）',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                onChanged: _runProbe,
              ),
              const SizedBox(height: 6),
              Text(
                _hits.isEmpty
                    ? '未命中术语'
                    : '命中：${_hits.map((h) => '${h.ja} → ${h.zh}').join('  |  ')}',
                style: TextStyle(
                  color: _hits.isEmpty ? p.dim : p.green,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Divider(height: 20),
              TextField(
                controller: _search,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search, size: 18),
                  hintText: '搜索日语原词或中文译法（共 ${_terms.length} 条）',
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (v) => _loadTerms(v),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : ListView.separated(
                        itemCount: _terms.length,
                        separatorBuilder: (_, __) =>
                            Divider(height: 1, color: p.border),
                        itemBuilder: (_, index) {
                          final term = _terms[index];
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              term.ja,
                              style: TextStyle(
                                color: p.text,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            trailing: Text(
                              term.zh,
                              style: TextStyle(
                                color: p.accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LocalTranslateLogsSheet extends ConsumerWidget {
  const _LocalTranslateLogsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.kikoPalette;
    final logs = ref.watch(localTranslateProvider).logs;
    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.65,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'PLaMo 3 运行日志 (${logs.length})',
                      style: TextStyle(
                        color: p.text,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        ref.read(localTranslateProvider.notifier).clearLogs(),
                    child: const Text('清空'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: logs.isEmpty
                    ? Center(
                        child: Text('暂无日志', style: TextStyle(color: p.dim)),
                      )
                    : ListView.builder(
                        reverse: true,
                        itemCount: logs.length,
                        itemBuilder: (_, index) {
                          final entry = logs[logs.length - 1 - index];
                          final color = entry.level == 'ERROR'
                              ? p.red
                              : entry.level == 'WARN'
                              ? p.orange
                              : p.muted;
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text(
                              '[${entry.component}] ${entry.message}',
                              style: TextStyle(
                                color: color,
                                fontSize: 11.5,
                                fontFamily: 'monospace',
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
