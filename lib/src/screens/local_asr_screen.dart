import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/local_asr_models.dart';
import '../providers/audio_provider.dart';
import '../providers/local_asr_provider.dart';
import '../providers/lyric_provider.dart';
import '../utils/kiko_next_palette.dart';
import '../widgets/subtitle_polish_dialog.dart';
import '../utils/snackbar_util.dart';
import '../widgets/kiko_next_brand.dart';

class LocalAsrScreen extends ConsumerStatefulWidget {
  const LocalAsrScreen({
    super.key,
    this.initialTab = 0,
    this.showBackButton = true,
  });

  final int initialTab;
  final bool showBackButton;

  @override
  ConsumerState<LocalAsrScreen> createState() => _LocalAsrScreenState();
}

class _LocalAsrScreenState extends ConsumerState<LocalAsrScreen> {
  late int _tabIndex;
  final _customMirrorController = TextEditingController();
  final _manualRtfController = TextEditingController();
  bool _manualRtfSeeded = false;

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab.clamp(0, 2);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(localAsrProvider.notifier).refreshAll();
    });
  }

  @override
  void dispose() {
    _customMirrorController.dispose();
    _manualRtfController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final state = ref.watch(localAsrProvider);
    if (!_manualRtfSeeded && !state.isLoading) {
      _manualRtfSeeded = true;
      if (state.settings.rtfManualLimit != null) {
        _manualRtfController.text = state.settings.rtfManualLimit!
            .toStringAsFixed(2);
      }
      if (state.settings.customBaseUrl != null) {
        _customMirrorController.text = state.settings.customBaseUrl!;
      }
    }

    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(
        backgroundColor: p.bg,
        elevation: 0,
        automaticallyImplyLeading: widget.showBackButton,
        centerTitle: !widget.showBackButton ? false : true,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!widget.showBackButton) ...[
              const KikoNextLogoMark(size: 26),
              const SizedBox(width: 10),
            ],
            Text(
              '本地听写',
              style: TextStyle(
                color: p.text,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '刷新状态',
            onPressed: () => ref.read(localAsrProvider.notifier).refreshAll(),
            icon: Icon(Icons.refresh, color: p.muted),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: _buildTabBar(p, state),
          ),
          if (state.errorMessage != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: FlatSectionCard(
                color: p.red.withValues(alpha: 0.10),
                borderColor: p.red.withValues(alpha: 0.45),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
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
            ),
          Expanded(
            child: IndexedStack(
              index: _tabIndex,
              children: [
                _buildQueueTab(p, state),
                _buildEngineTab(p, state),
                _buildLogsTab(p, state),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabBar(KikoNextPalette p, LocalAsrState state) {
    final activeCount = state.jobs.where((j) => j.isActive).length;
    final items = [
      (0, activeCount > 0 ? '转写队列 ($activeCount)' : '转写队列'),
      (1, '模型与引擎'),
      (2, '运行日志'),
    ];
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border, width: 1),
      ),
      child: Row(
        children: [
          for (final (idx, label) in items)
            Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _tabIndex = idx),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  decoration: BoxDecoration(
                    color: _tabIndex == idx ? p.accent : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: _tabIndex == idx ? Colors.white : p.muted,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildQueueTab(KikoNextPalette p, LocalAsrState state) {
    final currentTrack = ref.watch(currentTrackProvider).valueOrNull;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        _buildQuickSummaryBanner(p, state),
        const SizedBox(height: 12),
        if (currentTrack != null) ...[
          FlatSectionCard(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: p.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.graphic_eq, color: p.accent, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '当前播放曲目',
                        style: TextStyle(color: p.dim, fontSize: 11),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        currentTrack.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.text,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: p.accent,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: state.runtimeInfo.supported
                      ? () => _enqueueCurrentTrack(context, state)
                      : null,
                  child: const Text('一键转写', style: TextStyle(fontSize: 12.5)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (!state.runtimeInfo.supported)
          FlatSectionCard(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(Icons.phone_android, color: p.orange, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '端侧 AsmrTinyCrnn V3 R18 + Qwen3-ASR 本地转写引擎仅在 Android 设备上运行。',
                    style: TextStyle(color: p.muted, fontSize: 13),
                  ),
                ),
              ],
            ),
          )
        else if (state.jobs.isEmpty)
          FlatSectionCard(
            padding: const EdgeInsets.symmetric(vertical: 42, horizontal: 20),
            child: Column(
              children: [
                Icon(Icons.subtitles_outlined, color: p.dim, size: 42),
                const SizedBox(height: 12),
                Text(
                  '暂无本地转写任务',
                  style: TextStyle(
                    color: p.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '可在播放器底部点击「本地听写」或在作品文件列表中选择曲目发起离线转写。',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.muted, fontSize: 12.5),
                ),
              ],
            ),
          )
        else ...[
          if (state.jobs.any((j) => !j.isActive))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Text(
                    '共 ${state.jobs.length} 条任务',
                    style: TextStyle(color: p.dim, fontSize: 12),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () =>
                        ref.read(localAsrProvider.notifier).clearFinishedJobs(),
                    icon: Icon(
                      Icons.cleaning_services_outlined,
                      size: 15,
                      color: p.muted,
                    ),
                    label: Text(
                      '清理已完成/失败',
                      style: TextStyle(color: p.muted, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          for (final job in state.jobs) ...[
            _buildJobCard(p, state, job),
            const SizedBox(height: 10),
          ],
        ],
      ],
    );
  }

  Widget _buildQuickSummaryBanner(KikoNextPalette p, LocalAsrState state) {
    final modelReady = state.modelStatus.installed;
    final vadReady = state.runtimeInfo.vadModelReady;
    return FlatSectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FlatBadgePill(
                label: state.runtimeInfo.cpuOnly
                    ? 'ARM64 CPU 风味'
                    : 'Snapdragon 风味',
                color: p.accent.withValues(alpha: 0.14),
                textColor: p.accent,
                borderColor: p.accent.withValues(alpha: 0.35),
                icon: Icons.memory,
              ),
              FlatBadgePill(
                label: vadReady ? 'V3 R18 VAD 就绪' : 'VAD 未就绪',
                color: (vadReady ? p.green : p.orange).withValues(alpha: 0.14),
                textColor: vadReady ? p.green : p.orange,
                borderColor: (vadReady ? p.green : p.orange).withValues(
                  alpha: 0.35,
                ),
              ),
              FlatBadgePill(
                label: modelReady ? 'Galgame Q8_0 已安装' : '需安装 ASR 模型',
                color: (modelReady ? p.green : p.orange).withValues(
                  alpha: 0.14,
                ),
                textColor: modelReady ? p.green : p.orange,
                borderColor: (modelReady ? p.green : p.orange).withValues(
                  alpha: 0.35,
                ),
              ),
            ],
          ),
          if (!modelReady && state.runtimeInfo.supported) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '首次转写前请先在「模型与引擎」下载或导入 Qwen3-ASR-0.6B-JA-Anime-Galgame-Q8_0（约 854 MB）。',
                    style: TextStyle(color: p.muted, fontSize: 12),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => setState(() => _tabIndex = 1),
                  child: Text('去配置', style: TextStyle(color: p.accent)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildJobCard(
    KikoNextPalette p,
    LocalAsrState state,
    LocalAsrJob job,
  ) {
    final notifier = ref.read(localAsrProvider.notifier);
    final stageColor = switch (job.stage) {
      'completed' => p.green,
      'failed' => p.red,
      'recovering' || 'paused' => p.orange,
      'cancelled' => p.dim,
      _ => p.accent,
    };
    final liveSegs = state.liveSegmentsByJob[job.jobId] ?? const [];

    return FlatSectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  job.trackTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FlatBadgePill(
                label: _stageLabel(job.stage),
                color: stageColor.withValues(alpha: 0.14),
                textColor: stageColor,
                borderColor: stageColor.withValues(alpha: 0.35),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: job.isCompleted
                  ? 1.0
                  : (job.progress > 0 ? job.progress.clamp(0.0, 1.0) : null),
              minHeight: 5,
              backgroundColor: p.surface2,
              valueColor: AlwaysStoppedAnimation<Color>(stageColor),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              if (job.workId != null && job.workId!.isNotEmpty)
                Text(
                  job.workId!,
                  style: TextStyle(color: p.muted, fontSize: 11.5),
                ),
              if (job.totalClips > 0)
                Text(
                  '片段 ${job.completedClips}/${job.totalClips}',
                  style: TextStyle(color: p.muted, fontSize: 11.5),
                ),
              if (job.latestRtf != null)
                Text(
                  '实时 RTF ${job.latestRtf!.toStringAsFixed(3)}',
                  style: TextStyle(color: p.muted, fontSize: 11.5),
                ),
              if (job.avgRtf != null)
                Text(
                  '均值 RTF ${job.avgRtf!.toStringAsFixed(3)}',
                  style: TextStyle(color: p.muted, fontSize: 11.5),
                ),
              if (job.backend != null && job.backend!.isNotEmpty)
                Text(
                  job.backend!,
                  style: TextStyle(color: p.dim, fontSize: 11.5),
                ),
            ],
          ),
          if (job.error != null && job.error!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(job.error!, style: TextStyle(color: p.red, fontSize: 12)),
          ],
          if (liveSegs.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: p.bg2,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.border, width: 1),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final seg in liveSegs.reversed.take(3))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text(
                        '[${_formatMs(seg.startMs)} · ${seg.channel}] ${seg.text}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.muted, fontSize: 11.5),
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.end,
              children: [
                if (job.isActive) ...[
                  TextButton.icon(
                    onPressed: () => notifier.pauseJob(job.jobId),
                    icon: const Icon(Icons.pause, size: 16),
                    label: const Text('暂停'),
                  ),
                  TextButton.icon(
                    onPressed: () => notifier.cancelJob(job.jobId),
                    icon: Icon(Icons.close, size: 16, color: p.red),
                    label: Text('取消', style: TextStyle(color: p.red)),
                  ),
                ] else if (job.isPaused) ...[
                  TextButton.icon(
                    onPressed: () => notifier.resumeJob(job.jobId),
                    icon: const Icon(Icons.play_arrow, size: 16),
                    label: const Text('继续'),
                  ),
                  TextButton.icon(
                    onPressed: () => notifier.cancelJob(job.jobId),
                    icon: Icon(Icons.close, size: 16, color: p.red),
                    label: Text('取消', style: TextStyle(color: p.red)),
                  ),
                ] else if (job.isCompleted &&
                    (job.lrcPath != null || job.vttPath != null)) ...[
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      backgroundColor: p.accent.withValues(alpha: 0.14),
                      foregroundColor: p.accent,
                      elevation: 0,
                    ),
                    onPressed: () async {
                      final path = job.lrcPath ?? job.vttPath!;
                      if (await File(path).exists()) {
                        await ref
                            .read(lyricControllerProvider.notifier)
                            .loadLyricFromLocalFile(path);
                        if (mounted) {
                          SnackBarUtil.showSuccess(context, '已加载生成的字幕到播放器');
                        }
                      }
                    },
                    icon: const Icon(Icons.subtitles, size: 16),
                    label: const Text('载入播放器字幕'),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.green,
                      backgroundColor: p.surface2,
                      side: BorderSide(color: p.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: () => SubtitlePolishDialog.show(
                      context,
                      localFilePath: job.lrcPath ?? job.vttPath,
                      titleHint: job.trackTitle,
                    ),
                    icon: const Icon(Icons.auto_awesome, size: 16),
                    label: const Text('AI 润色'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEngineTab(KikoNextPalette p, LocalAsrState state) {
    final notifier = ref.read(localAsrProvider.notifier);
    final runtime = state.runtimeInfo;
    final model = state.modelStatus;
    final settings = state.settings;
    final supported = runtime.supported;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
      children: [
        // 1. AsmrTinyCrnn V3 R18 card
        FlatSectionCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.waves, color: p.green, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'AsmrTinyCrnn V3 R18 (内置流式 VAD)',
                      style: TextStyle(
                        color: p.text,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  FlatBadgePill(
                    label: runtime.vadModelReady ? '768 KiB 就绪' : '仅 Android',
                    color: (runtime.vadModelReady ? p.green : p.dim).withValues(
                      alpha: 0.14,
                    ),
                    textColor: runtime.vadModelReady ? p.green : p.dim,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '50 Hz 3 通道 Stereo PCEN + 单线程 CPU ONNX Runtime，支持贴耳气音召回、湿润舔耳/口腔音抑噪、≤8s 声谷切分及主导耳智能单声道提取。',
                style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.45),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Qwen3-ASR-0.6B-JA-Anime-Galgame-Q8_0 model card
        FlatSectionCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.smart_toy_outlined, color: p.accent, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      model.displayName,
                      style: TextStyle(
                        color: p.text,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  FlatBadgePill(
                    label: model.installed ? '已校验就绪' : '未安装',
                    color: (model.installed ? p.green : p.orange).withValues(
                      alpha: 0.14,
                    ),
                    textColor: model.installed ? p.green : p.orange,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _fileRow(p, '主模型 GGUF', model.mainFile),
              const SizedBox(height: 6),
              _fileRow(p, '音频编码器 mmproj', model.mmprojFile),
              if (model.downloading) ...[
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: model.downloadProgress.clamp(0.0, 1.0),
                    minHeight: 6,
                    backgroundColor: p.surface2,
                    valueColor: AlwaysStoppedAnimation<Color>(p.accent),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '正在下载 ${model.currentFile ?? ''} · ${(model.downloadedBytes / 1048576).toStringAsFixed(1)} / ${(model.totalBytes / 1048576).toStringAsFixed(1)} MB (${(model.downloadProgress * 100).toStringAsFixed(1)}%)',
                  style: TextStyle(color: p.muted, fontSize: 12),
                ),
              ],
              if (model.error != null && model.error!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  model.error!,
                  style: TextStyle(color: p.red, fontSize: 12),
                ),
              ],
              const SizedBox(height: 12),
              Text('下载源 / 镜像', style: TextStyle(color: p.muted, fontSize: 12)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _choicePill(
                    p,
                    label: 'Hugging Face',
                    selected: settings.mirrorMode == 'huggingface',
                    onTap: supported
                        ? () => notifier.updateSettings(
                            settings.copyWith(mirrorMode: 'huggingface'),
                          )
                        : null,
                  ),
                  _choicePill(
                    p,
                    label: 'HF Mirror (国内镜像)',
                    selected: settings.mirrorMode == 'hf_mirror',
                    onTap: supported
                        ? () => notifier.updateSettings(
                            settings.copyWith(mirrorMode: 'hf_mirror'),
                          )
                        : null,
                  ),
                  _choicePill(
                    p,
                    label: '自定义地址',
                    selected: settings.mirrorMode == 'custom',
                    onTap: supported
                        ? () => notifier.updateSettings(
                            settings.copyWith(mirrorMode: 'custom'),
                          )
                        : null,
                  ),
                ],
              ),
              if (settings.mirrorMode == 'custom') ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _customMirrorController,
                  style: TextStyle(color: p.text, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'https://example.com/gguf-mirror/',
                    hintStyle: TextStyle(color: p.dim, fontSize: 12.5),
                    filled: true,
                    fillColor: p.surface2,
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: p.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: p.border),
                    ),
                  ),
                  onSubmitted: (value) => notifier.updateSettings(
                    settings.copyWith(customBaseUrl: value.trim()),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (model.downloading)
                    OutlinedButton.icon(
                      onPressed: supported
                          ? notifier.cancelModelDownload
                          : null,
                      icon: Icon(Icons.stop, size: 16, color: p.red),
                      label: Text('取消下载', style: TextStyle(color: p.red)),
                    )
                  else
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: p.accent,
                        foregroundColor: Colors.white,
                        elevation: 0,
                      ),
                      onPressed: supported && !model.installed
                          ? () => notifier.startModelDownload(
                              mirrorMode: settings.mirrorMode,
                              customBaseUrl: settings.mirrorMode == 'custom'
                                  ? _customMirrorController.text.trim()
                                  : null,
                            )
                          : null,
                      icon: const Icon(Icons.download, size: 16),
                      label: Text(model.installed ? '模型已安装' : '下载并校验 (854 MB)'),
                    ),
                  OutlinedButton.icon(
                    onPressed: supported && !model.downloading
                        ? () => notifier.importModelFile('main')
                        : null,
                    icon: const Icon(Icons.folder_open, size: 16),
                    label: const Text('导入主模型'),
                  ),
                  OutlinedButton.icon(
                    onPressed: supported && !model.downloading
                        ? () => notifier.importModelFile('mmproj')
                        : null,
                    icon: const Icon(Icons.folder_open, size: 16),
                    label: const Text('导入 mmproj'),
                  ),
                  if (model.installed)
                    TextButton.icon(
                      onPressed: supported ? notifier.deleteModel : null,
                      icon: Icon(Icons.delete_outline, size: 16, color: p.red),
                      label: Text('删除模型', style: TextStyle(color: p.red)),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 3. Hardware & Flavor backend card
        FlatSectionCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.developer_board, color: p.accent, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '推理后端与硬件自检',
                      style: TextStyle(
                        color: p.text,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  FlatBadgePill(
                    label: runtime.modelLoaded ? '模型常驻内存中' : '未加载',
                    color: (runtime.modelLoaded ? p.green : p.surface2),
                    textColor: runtime.modelLoaded ? p.green : p.dim,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                runtime.runtimeLabel,
                style: TextStyle(color: p.muted, fontSize: 12),
              ),
              const SizedBox(height: 10),
              if (!runtime.cpuOnly) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final mode in runtime.supportedBackends)
                      _choicePill(
                        p,
                        label: switch (mode) {
                          'auto' => '自动 (优先 HTP0)',
                          'HTP0' => 'Hexagon HTP0 NPU',
                          _ => 'CPU',
                        },
                        selected: settings.backendMode == mode,
                        onTap: supported
                            ? () => notifier.updateSettings(
                                settings.copyWith(backendMode: mode),
                              )
                            : null,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
              ] else
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    '当前为通用 ARM64 CPU 风味，固定使用 CPU 多指令集加速后端。',
                    style: TextStyle(color: p.muted, fontSize: 12),
                  ),
                ),
              if (runtime.htpProbeMessage != null &&
                  runtime.htpProbeMessage!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    runtime.htpProbeMessage!,
                    style: TextStyle(
                      color: runtime.htpVerified ? p.green : p.muted,
                      fontSize: 12,
                    ),
                  ),
                ),
              if (state.lastSelfTest != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: FlatSectionCard(
                    color: p.surface2,
                    padding: const EdgeInsets.all(10),
                    child: Text(
                      '${state.lastSelfTest!.ok ? "自检通过" : "自检失败"} · ${state.lastSelfTest!.backend} · '
                      '${state.lastSelfTest!.offloadedLayers}/${state.lastSelfTest!.totalLayers} 层 · '
                      '${state.lastSelfTest!.loadMs} ms\n${state.lastSelfTest!.message}',
                      style: TextStyle(
                        color: state.lastSelfTest!.ok ? p.green : p.red,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              Row(
                children: [
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      backgroundColor: p.accent.withValues(alpha: 0.14),
                      foregroundColor: p.accent,
                      elevation: 0,
                    ),
                    onPressed:
                        supported && model.installed && !state.isRunningSelfTest
                        ? () => notifier.runHardwareSelfTest()
                        : null,
                    icon: state.isRunningSelfTest
                        ? SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: p.accent,
                            ),
                          )
                        : const Icon(Icons.play_circle_outline, size: 16),
                    label: Text(state.isRunningSelfTest ? '自检中...' : '运行硬件自检'),
                  ),
                  const SizedBox(width: 8),
                  if (runtime.modelLoaded)
                    OutlinedButton.icon(
                      onPressed: supported ? notifier.unloadRuntime : null,
                      icon: const Icon(
                        Icons.cleaning_services_outlined,
                        size: 16,
                      ),
                      label: const Text('释放内存'),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 4. Performance preset & RTF watchdog card
        FlatSectionCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.speed, color: p.accent, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    '性能预设与 RTF 失控预警',
                    style: TextStyle(
                      color: p.text,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text('推理性能档位', style: TextStyle(color: p.muted, fontSize: 12)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _choicePill(
                    p,
                    label: '保护前台',
                    selected: settings.performancePreset == 'foreground',
                    onTap: supported
                        ? () => notifier.updateSettings(
                            settings.copyWith(performancePreset: 'foreground'),
                          )
                        : null,
                  ),
                  _choicePill(
                    p,
                    label: '均衡 (默认)',
                    selected: settings.performancePreset == 'balanced',
                    onTap: supported
                        ? () => notifier.updateSettings(
                            settings.copyWith(performancePreset: 'balanced'),
                          )
                        : null,
                  ),
                  _choicePill(
                    p,
                    label: '全速',
                    selected: settings.performancePreset == 'full_speed',
                    onTap: supported
                        ? () => notifier.updateSettings(
                            settings.copyWith(performancePreset: 'full_speed'),
                          )
                        : null,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'RTF 失控预警与断点重载',
                  style: TextStyle(color: p.text, fontSize: 13.5),
                ),
                subtitle: Text(
                  '连续 3 次超过阈值自动扣留异常文本并重启 llama-server 重试',
                  style: TextStyle(color: p.muted, fontSize: 12),
                ),
                value: settings.rtfWatchdogEnabled,
                onChanged: supported
                    ? (val) => notifier.updateSettings(
                        settings.copyWith(rtfWatchdogEnabled: val),
                      )
                    : null,
              ),
              if (settings.rtfWatchdogEnabled) ...[
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  children: [
                    _choicePill(
                      p,
                      label: '自动 (3×中位数 + 1s)',
                      selected: settings.rtfManualLimit == null,
                      onTap: supported
                          ? () => notifier.updateSettings(
                              settings.copyWith(clearRtfManualLimit: true),
                            )
                          : null,
                    ),
                    _choicePill(
                      p,
                      label: '手动阈值',
                      selected: settings.rtfManualLimit != null,
                      onTap: supported
                          ? () {
                              final parsed =
                                  double.tryParse(_manualRtfController.text) ??
                                  1.5;
                              _manualRtfController.text = parsed
                                  .toStringAsFixed(2);
                              notifier.updateSettings(
                                settings.copyWith(
                                  rtfManualLimit: parsed > 0 ? parsed : 1.5,
                                ),
                              );
                            }
                          : null,
                    ),
                  ],
                ),
                if (settings.rtfManualLimit != null) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _manualRtfController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          style: TextStyle(color: p.text, fontSize: 13),
                          decoration: InputDecoration(
                            labelText: 'RTF 上限（正数）',
                            labelStyle: TextStyle(color: p.muted, fontSize: 12),
                            filled: true,
                            fillColor: p.surface2,
                            isDense: true,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(color: p.border),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: supported
                            ? () {
                                final v = double.tryParse(
                                  _manualRtfController.text.trim(),
                                );
                                if (v == null || !v.isFinite || v <= 0) {
                                  SnackBarUtil.showError(
                                    context,
                                    '请输入大于 0 的有限正数',
                                  );
                                  return;
                                }
                                notifier.updateSettings(
                                  settings.copyWith(rtfManualLimit: v),
                                );
                                SnackBarUtil.showSuccess(context, 'RTF 阈值已保存');
                              }
                            : null,
                        child: const Text('保存'),
                      ),
                    ],
                  ),
                ],
              ],
              Divider(color: p.border, height: 22),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '自动注册到字幕库',
                  style: TextStyle(color: p.text, fontSize: 13.5),
                ),
                subtitle: Text(
                  '转写完成后自动写入 .lrc / .vtt 并同步当前播放字幕',
                  style: TextStyle(color: p.muted, fontSize: 12),
                ),
                value: settings.autoSaveToSubtitleLibrary,
                onChanged: supported
                    ? (val) => notifier.updateSettings(
                        settings.copyWith(autoSaveToSubtitleLibrary: val),
                      )
                    : null,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLogsTab(KikoNextPalette p, LocalAsrState state) {
    final notifier = ref.read(localAsrProvider.notifier);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Column(
        children: [
          Row(
            children: [
              Text(
                '共 ${state.logs.length} 条脱敏运行日志',
                style: TextStyle(color: p.muted, fontSize: 12),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: state.logs.isEmpty
                    ? null
                    : () async {
                        final text = state.logs
                            .map(
                              (e) =>
                                  '[${DateTime.fromMillisecondsSinceEpoch(e.timestampMs).toIso8601String()}] [${e.level}] [${e.component}] ${e.message}',
                            )
                            .join('\n');
                        await Clipboard.setData(ClipboardData(text: text));
                        if (mounted) {
                          SnackBarUtil.showSuccess(context, '已复制运行日志');
                        }
                      },
                icon: const Icon(Icons.copy, size: 15),
                label: const Text('复制'),
              ),
              TextButton.icon(
                onPressed: notifier.refreshLogs,
                icon: const Icon(Icons.refresh, size: 15),
                label: const Text('刷新'),
              ),
              TextButton.icon(
                onPressed: state.logs.isEmpty ? null : notifier.clearLogs,
                icon: Icon(Icons.delete_sweep, size: 15, color: p.red),
                label: Text('清空', style: TextStyle(color: p.red)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: FlatSectionCard(
              color: p.bg2,
              padding: const EdgeInsets.all(12),
              child: state.logs.isEmpty
                  ? Center(
                      child: Text(
                        '暂无运行日志',
                        style: TextStyle(color: p.dim, fontSize: 13),
                      ),
                    )
                  : ListView.builder(
                      itemCount: state.logs.length,
                      itemBuilder: (context, index) {
                        final entry = state.logs[state.logs.length - 1 - index];
                        final color = switch (entry.level) {
                          'ERROR' => p.red,
                          'WARN' => p.orange,
                          _ => p.muted,
                        };
                        final ts = DateTime.fromMillisecondsSinceEpoch(
                          entry.timestampMs,
                        );
                        final time =
                            '${ts.hour.toString().padLeft(2, '0')}:${ts.minute.toString().padLeft(2, '0')}:${ts.second.toString().padLeft(2, '0')}';
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: SelectableText(
                            '$time [${entry.level}] [${entry.component}] ${entry.message}',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11.5,
                              color: color,
                              height: 1.35,
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fileRow(KikoNextPalette p, String label, LocalAsrFileInfo file) {
    final mb = (file.size / 1048576).toStringAsFixed(1);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.border, width: 1),
      ),
      child: Row(
        children: [
          Icon(
            file.installed ? Icons.check_circle : Icons.radio_button_unchecked,
            size: 16,
            color: file.installed ? p.green : p.dim,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '${file.name} · $mb MB',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.dim, fontSize: 11),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _choicePill(
    KikoNextPalette p, {
    required String label,
    required bool selected,
    required VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? p.accent : p.surface2,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: selected ? p.accent : p.border, width: 1),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : p.muted,
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Future<void> _enqueueCurrentTrack(
    BuildContext context,
    LocalAsrState state,
  ) async {
    final track = ref.read(currentTrackProvider).valueOrNull;
    if (track == null) return;
    if (!state.modelStatus.installed) {
      setState(() => _tabIndex = 1);
      SnackBarUtil.showWarning(context, '请先下载或导入 Qwen3-ASR Galgame Q8_0 模型');
      return;
    }
    final trackTitle = track.title;
    try {
      await ref.read(localAsrProvider.notifier).enqueueTrack(track: track);
      if (context.mounted) {
        SnackBarUtil.showSuccess(context, '已加入本地转写队列: $trackTitle');
      }
    } catch (e) {
      if (context.mounted) {
        SnackBarUtil.showError(context, '加入转写队列失败: $e');
      }
    }
  }

  String _stageLabel(String stage) => switch (stage) {
    'queued' => '排队中',
    'downloading_audio' => '下载音频',
    'decoding_stereo' => '双声道解码',
    'vad_segmenting' => 'V3-R18 语音切分',
    'loading_model' => '加载 ASR 模型',
    'transcribing' => 'Qwen3-ASR 识别中',
    'recovering' => 'RTF 恢复重载中',
    'writing_subtitles' => '写入字幕',
    'completed' => '已完成',
    'paused' => '已暂停',
    'failed' => '失败',
    'cancelled' => '已取消',
    _ => stage,
  };

  String _formatMs(double ms) {
    final totalSec = (ms / 1000).floor();
    final min = (totalSec ~/ 60).toString().padLeft(2, '0');
    final sec = (totalSec % 60).toString().padLeft(2, '0');
    return '$min:$sec';
  }
}
