import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/local_asr_models.dart';
import '../providers/audio_provider.dart';
import '../providers/local_asr_provider.dart';
import '../providers/local_translate_provider.dart';
import '../providers/lyric_provider.dart';
import 'local_translate_screen.dart';
import '../utils/kiko_next_palette.dart';
import '../widgets/subtitle_polish_dialog.dart';
import '../utils/snackbar_util.dart';
import '../widgets/kiko_next_brand.dart';
import '../widgets/studio_menu.dart';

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
  bool _mirrorSeeded = false;
  bool _modelCommandBusy = false;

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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final state = ref.watch(localAsrProvider);
    if (!_mirrorSeeded && !state.isLoading) {
      _mirrorSeeded = true;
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
          PopupMenuButton<String>(
            tooltip: '更多选项',
            icon: Icon(Icons.more_vert, color: p.muted),
            onSelected: (value) {
              if (value == 'logs') {
                setState(() => _tabIndex = 2);
              } else if (value == 'expert_settings') {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const LocalAsrExpertSettingsScreen(),
                  ),
                );
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem<String>(
                value: 'logs',
                child: StudioMenuRow(
                  icon: Icons.receipt_long_outlined,
                  label: '运行日志',
                ),
              ),
              PopupMenuItem<String>(
                value: 'expert_settings',
                child: StudioMenuRow(
                  icon: Icons.tune_outlined,
                  label: '推理高级设置',
                ),
              ),
            ],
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
                      child: _EngineMessage(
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
      if (_tabIndex == 2) (2, '运行日志'),
    ];
    return Row(
      children: [
        for (final (idx, label) in items)
          Expanded(
            child: Semantics(
              selected: _tabIndex == idx,
              button: true,
              child: InkWell(
                onTap: () => setState(() => _tabIndex = idx),
                child: Column(
                  children: [
                    SizedBox(
                      height: 42,
                      child: Center(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _tabIndex == idx ? p.text : p.muted,
                            fontSize: 14,
                            fontWeight: _tabIndex == idx
                                ? FontWeight.w700
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                    ),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      height: 3,
                      width: _tabIndex == idx ? 26 : 0,
                      decoration: BoxDecoration(
                        color: p.accent,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildQueueTab(KikoNextPalette p, LocalAsrState state) {
    final currentTrack = ref.watch(currentTrackProvider).valueOrNull;
    return ListView(
      key: const PageStorageKey("asr-queue-scroll"),
      primary: false,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        if (state.runtimeInfo.supported) ...[
          _buildQuickSummaryBanner(p, state),
          const SizedBox(height: 12),
        ],
        for (final batch in state.autoPolishBatches) ...[
          _buildAutoPolishBatchCard(p, state, batch),
          const SizedBox(height: 12),
        ],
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
                    '本地听写仅支持 Android 设备。',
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
                  '还没有听写任务',
                  style: TextStyle(
                    color: p.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '在播放器「更多」中选择「本地听写」，或从作品页选择曲目。',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.muted, fontSize: 12.5),
                ),
              ],
            ),
          )
        else ...[
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: state.jobs.any((job) => job.isActive)
                    ? ref.read(localAsrProvider.notifier).pauseAllJobs
                    : null,
                child: const Text('全部暂停'),
              ),
              OutlinedButton(
                onPressed: state.jobs.any((job) => job.isPaused)
                    ? ref.read(localAsrProvider.notifier).resumeAllJobs
                    : null,
                child: const Text('全部继续'),
              ),
              OutlinedButton(
                onPressed:
                    state.jobs.any(
                      (job) => job.stage == 'queued' || job.isPaused,
                    )
                    ? ref.read(localAsrProvider.notifier).cancelPendingJobs
                    : null,
                child: const Text('取消待处理'),
              ),
            ],
          ),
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
          ...(() {
            final ordered = LocalAsrJob.sortForDisplay(state.jobs);
            final activeJobs = ordered
                .where((job) => job.isActive || job.isPaused)
                .toList();
            final historyJobs = ordered
                .where((job) => !job.isActive && !job.isPaused)
                .toList();
            return [
              if (activeJobs.isNotEmpty) ...[
                if (historyJobs.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 8),
                    child: Text(
                      '正在处理与待处理 (${activeJobs.length})',
                      style: TextStyle(
                        color: p.accent,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                for (final job in activeJobs) ...[
                  _buildJobCard(p, state, job),
                  const SizedBox(height: 10),
                ],
              ],
              if (historyJobs.isNotEmpty) ...[
                if (activeJobs.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 8),
                    child: Text(
                      '历史任务 (${historyJobs.length})',
                      style: TextStyle(
                        color: p.dim,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                for (final job in historyJobs) ...[
                  _buildJobCard(p, state, job),
                  const SizedBox(height: 10),
                ],
              ],
            ];
          })(),
        ],
      ],
    );
  }

  Widget _buildAutoPolishBatchCard(
    KikoNextPalette p,
    LocalAsrState state,
    LocalAsrAutoPolishBatch batch,
  ) {
    final byId = {for (final job in state.jobs) job.jobId: job};
    final doneJobs = batch.jobIds
        .where((id) => byId[id]?.isCompleted == true)
        .length;
    final notifier = ref.read(localAsrProvider.notifier);
    final (statusText, statusColor) = switch (batch.phase) {
      AutoPolishPhase.waitingForAsr => (
        '等待听写完成 ($doneJobs/${batch.jobIds.length} 轨) 后自动合并汉化',
        p.accent,
      ),
      AutoPolishPhase.polishing => (
        batch.totalBatches > 0
            ? '正在整部作品合并汉化 (${batch.doneBatches}/${batch.totalBatches} 批)…'
            : '正在准备整部作品合并汉化…',
        p.accent,
      ),
      AutoPolishPhase.completed => ('整部作品自动汉化已完成', p.green),
      AutoPolishPhase.failed => (batch.errorMessage ?? '自动汉化失败', p.red),
    };
    return FlatSectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome, color: statusColor, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '自动汉化 · ${batch.workTitle}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (batch.phase != AutoPolishPhase.polishing)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '关闭提示',
                  onPressed: () =>
                      notifier.dismissAutoPolishBatch(batch.batchId),
                  icon: Icon(Icons.close, size: 16, color: p.muted),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(statusText, style: TextStyle(color: statusColor, fontSize: 12.5)),
          if (batch.phase == AutoPolishPhase.polishing) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(
              color: p.accent,
              backgroundColor: p.track,
              value: batch.totalBatches > 0
                  ? batch.doneBatches / batch.totalBatches
                  : null,
            ),
          ],
          if (batch.phase == AutoPolishPhase.failed) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => notifier.retryAutoPolishBatch(batch.batchId),
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('重试汉化'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildQuickSummaryBanner(KikoNextPalette p, LocalAsrState state) {
    final modelReady = state.modelStatus.installed;
    final model = state.modelStatus;
    final ready = modelReady && state.runtimeInfo.vadModelReady;
    return FlatSectionCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                ready ? Icons.graphic_eq_rounded : Icons.headphones_rounded,
                color: ready ? p.green : p.accent,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  ready
                      ? '听写已就绪'
                      : model.downloading
                      ? '正在准备听写'
                      : '准备本地听写',
                  style: TextStyle(
                    color: p.text,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => setState(() => _tabIndex = 1),
                child: Text(modelReady ? '切换模型' : '选择模型'),
              ),
            ],
          ),
          Text(
            !state.runtimeInfo.supported
                ? '本地听写需要兼容的 Android 设备。'
                : modelReady
                ? model.displayName
                : model.modelId == 'transcribe2-nano-galgame'
                ? '导入微调模型包后即可使用。'
                : '选择一个模型即可开始。音频在本机处理。',
            style: TextStyle(color: p.muted, height: 1.45),
          ),
          if (model.downloading) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: model.downloadProgress),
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
              if (job.modelName case final name?)
                Text(name, style: TextStyle(color: p.muted, fontSize: 11.5)),
              if (job.backend != null && job.backend!.isNotEmpty)
                Text(
                  job.backend == 'ONNX' ? 'ONNX Runtime · CPU' : job.backend!,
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
                  for (final seg in liveSegs.reversed)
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

  Widget _buildLocalTranslateCard(KikoNextPalette p) {
    final translateState = ref.watch(localTranslateProvider);
    final status = translateState.status;
    final glossary = status.glossary;
    final subtitle = !status.runtime.supported
        ? '仅支持 Android ARM64 设备'
        : status.installed
        ? '${status.activeDisplayName} · 术语库 ${glossary.count} 条'
        : '导入 PLaMo 3 0.8B Full SFT V2 / 2B QLoRA V2，支持离线随听随译与字幕翻译';
    return FlatSectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.offline_bolt_outlined, color: p.accent, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '离线翻译模型 · PLaMo 3 V2 + 术语库',
                  style: TextStyle(
                    color: p.text,
                    fontSize: 14.5,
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
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.45),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const LocalTranslateScreen()),
              );
            },
            icon: const Icon(Icons.tune_rounded, size: 16),
            label: Text(status.installed ? '管理翻译模型与术语库' : '导入 PLaMo 3 模型'),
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
    final loaded =
        runtime.modelLoaded && runtime.activeModelId == model.modelId;
    final activeBuiltin = !model.models.any(
      (entry) => entry.id == model.modelId && !entry.builtin,
    );

    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(
        context,
      ).copyWith(scrollbars: false, overscroll: false),
      child: SingleChildScrollView(
        key: const PageStorageKey('engine-scroll'),
        primary: false,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _modelManager(p, state),
            const SizedBox(height: 12),
            _buildLocalTranslateCard(p),
            const SizedBox(height: 12),
            if (model.modelId == 'transcribe2-nano-galgame')
              FlatSectionCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      model.displayName,
                      style: TextStyle(
                        color: p.text,
                        fontWeight: FontWeight.w700,
                        fontSize: 17,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      model.installed
                          ? '已用于本地听写和随听随译。'
                          : '选择 Nano 模型包（ZIP），导入后自动识别版本并试运行。',
                      style: TextStyle(color: p.muted, height: 1.45),
                    ),
                    const SizedBox(height: 10),
                    if (!model.installed)
                      FilledButton.icon(
                        icon: const Icon(Icons.folder_open),
                        label: const Text('导入 Nano 模型包'),
                        onPressed:
                            supported &&
                                !_modelCommandBusy &&
                                state.activeJob == null
                            ? () => _runModelCommand(
                                () => notifier.importCustomModelFile(
                                  model.modelId,
                                  'nano',
                                ),
                              )
                            : null,
                      )
                    else
                      TextButton(
                        onPressed: state.activeJob == null
                            ? () => _deleteModel(notifier, model.displayName)
                            : null,
                        child: const Text('移除模型'),
                      ),
                  ],
                ),
              ),
            if (activeBuiltin &&
                (model.format == 'gguf' || model.isNanoRelease)) ...[
              FlatSectionCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.smart_toy_outlined,
                          color: p.accent,
                          size: 20,
                        ),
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
                          color: (model.installed ? p.green : p.orange)
                              .withValues(alpha: 0.14),
                          textColor: model.installed ? p.green : p.orange,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (model.isNanoRelease)
                      Text(
                        model.installed
                            ? '已用于本地听写和随听随译。'
                            : '日语 Galgame / ASMR 微调版 · 仅限非商用',
                        style: TextStyle(color: p.muted, fontSize: 13),
                      ),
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
                      _EngineMessage(
                        model.error!,
                        style: TextStyle(color: p.red, fontSize: 12),
                      ),
                    ],
                    const SizedBox(height: 12),
                    ExpansionTile(
                      key: const PageStorageKey('asr-mirrors'),
                      tilePadding: EdgeInsets.zero,
                      title: const Text('下载源与镜像'),
                      children: [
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
                                      settings.copyWith(
                                        mirrorMode: 'huggingface',
                                      ),
                                    )
                                  : null,
                            ),
                            _choicePill(
                              p,
                              label: 'HF Mirror (国内镜像)',
                              selected: settings.mirrorMode == 'hf_mirror',
                              onTap: supported
                                  ? () => notifier.updateSettings(
                                      settings.copyWith(
                                        mirrorMode: 'hf_mirror',
                                      ),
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
                              hintText: 'https://example.com/model/',
                              hintStyle: TextStyle(
                                color: p.dim,
                                fontSize: 12.5,
                              ),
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
                      ],
                    ),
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
                            onPressed:
                                supported &&
                                    !_modelCommandBusy &&
                                    !model.installed
                                ? () => notifier.startModelDownload(
                                    mirrorMode: settings.mirrorMode,
                                    customBaseUrl:
                                        settings.mirrorMode == 'custom'
                                        ? _customMirrorController.text.trim()
                                        : null,
                                  )
                                : null,
                            icon: const Icon(Icons.download, size: 16),
                            label: Text(
                              model.installed
                                  ? '模型已安装'
                                  : model.isNanoRelease
                                  ? '下载并校验 · ${model.modelId == LocalAsrModelStatus.nanoW8 ? 623 : 432} MiB'
                                  : '下载并校验',
                            ),
                          ),
                        if (model.installed)
                          TextButton.icon(
                            onPressed: supported && !_modelCommandBusy
                                ? () =>
                                      _deleteModel(notifier, model.displayName)
                                : null,
                            icon: Icon(
                              Icons.delete_outline,
                              size: 16,
                              color: p.red,
                            ),
                            label: Text('删除模型', style: TextStyle(color: p.red)),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],

            ExpansionTile(
              key: const PageStorageKey('asr-advanced'),
              title: const Text('高级设置'),
              subtitle: const Text('模型文件、语音检测、性能与推理参数'),
              children: [
                ListTile(
                  leading: const Icon(Icons.tune),
                  title: const Text('推理参数与恢复默认值'),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const LocalAsrExpertSettingsScreen(),
                    ),
                  ),
                ),
                if (activeBuiltin && model.format == 'gguf') ...[
                  _fileRow(p, '主模型 GGUF', model.mainFile),
                  const SizedBox(height: 6),
                  _fileRow(p, '音频编码器 mmproj', model.mmprojFile),
                ],
                if (activeBuiltin && model.format == 'gguf')
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed:
                            supported &&
                                !_modelCommandBusy &&
                                !model.downloading
                            ? () => _runModelCommand(
                                () => notifier.importModelFile('main'),
                              )
                            : null,
                        icon: const Icon(Icons.folder_open, size: 16),
                        label: const Text('导入主模型'),
                      ),
                      OutlinedButton.icon(
                        onPressed: supported && !model.downloading
                            ? () => _runModelCommand(
                                () => notifier.importModelFile('mmproj'),
                              )
                            : null,
                        icon: const Icon(Icons.folder_open, size: 16),
                        label: const Text('导入 mmproj'),
                      ),
                    ],
                  ),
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
                            label: runtime.vadModelReady
                                ? '768 KiB 就绪'
                                : '仅 Android',
                            color: (runtime.vadModelReady ? p.green : p.dim)
                                .withValues(alpha: 0.14),
                            textColor: runtime.vadModelReady ? p.green : p.dim,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '50 Hz 3 通道 Stereo PCEN + 单线程 CPU ONNX Runtime，支持贴耳气音召回、湿润舔耳/口腔音抑噪、≤8s 声谷切分及主导耳智能单声道提取。',
                        style: TextStyle(
                          color: p.muted,
                          fontSize: 12.5,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        model.vadCustomInstalled
                            ? '正在使用自定义 VAD'
                            : '正在使用内置 V3CrnnVad',
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed:
                                supported &&
                                    !_modelCommandBusy &&
                                    !model.downloading
                                ? () => _runModelCommand(
                                    notifier.importCustomVadModel,
                                  )
                                : null,
                            child: const Text('导入自定义 VAD (.onnx)'),
                          ),
                          TextButton(
                            onPressed:
                                supported &&
                                    !_modelCommandBusy &&
                                    model.vadCustomInstalled
                                ? () => _resetVad(notifier)
                                : null,
                            child: const Text('恢复内置 VAD'),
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
                          Icon(
                            Icons.developer_board,
                            color: p.accent,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '推理引擎与自检',
                              style: TextStyle(
                                color: p.text,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          FlatBadgePill(
                            label: loaded ? '已加载' : '未加载',
                            color: (loaded ? p.green : p.surface2),
                            textColor: loaded ? p.green : p.dim,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        model.displayName,
                        style: TextStyle(
                          color: p.text,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      _EngineMessage(
                        model.format == 'onnx'
                            ? 'ONNX Runtime · CPU'
                            : runtime.runtimeLabel,
                        style: TextStyle(color: p.muted, fontSize: 12),
                      ),
                      const SizedBox(height: 10),
                      if (model.format != 'onnx' && !runtime.cpuOnly) ...[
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
                      ] else if (model.format != 'onnx')
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Text(
                            '当前为通用 ARM64 CPU 风味，固定使用 CPU 多指令集加速后端。',
                            style: TextStyle(color: p.muted, fontSize: 12),
                          ),
                        ),
                      if (model.format != 'onnx' &&
                          runtime.htpProbeMessage != null &&
                          runtime.htpProbeMessage!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _EngineMessage(
                            runtime.htpProbeMessage!,
                            style: TextStyle(
                              color: runtime.htpVerified ? p.green : p.muted,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      if (state.lastSelfTest case final result?)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: FlatSectionCard(
                            color: p.surface2,
                            padding: const EdgeInsets.all(10),
                            child: _EngineMessage(
                              [
                                [
                                  result.ok ? '自检通过' : '自检失败',
                                  if (result.backend == 'HTP0' &&
                                      result.totalLayers > 0)
                                    'HTP0 · 已卸载到 NPU ${result.offloadedLayers}/${result.totalLayers} 层'
                                  else if (result.backend.isNotEmpty &&
                                      model.format != 'onnx')
                                    result.backend,
                                  if (result.loadMs > 0)
                                    '模型加载 ${result.loadMs} ms',
                                ].join(' · '),
                                if (!result.ok && result.message.isNotEmpty)
                                  result.message,
                              ].join('\n'),
                              style: TextStyle(
                                color: result.ok ? p.green : p.red,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              backgroundColor: p.accent.withValues(alpha: 0.14),
                              foregroundColor: p.accent,
                              elevation: 0,
                            ),
                            onPressed:
                                supported &&
                                    model.installed &&
                                    !state.isRunningSelfTest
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
                                : const Icon(
                                    Icons.play_circle_outline,
                                    size: 16,
                                  ),
                            label: Text(
                              state.isRunningSelfTest ? '自检中...' : '运行自检',
                            ),
                          ),
                          if (loaded)
                            OutlinedButton.icon(
                              onPressed: supported
                                  ? notifier.unloadRuntime
                                  : null,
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
                            '推理性能预设',
                            style: TextStyle(
                              color: p.text,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '推理性能档位',
                        style: TextStyle(color: p.muted, fontSize: 12),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _choicePill(
                            p,
                            label: '保护前台',
                            selected:
                                settings.performancePreset == 'foreground',
                            onTap: supported
                                ? () => notifier.updateSettings(
                                    settings.copyWith(
                                      performancePreset: 'foreground',
                                    ),
                                  )
                                : null,
                          ),
                          _choicePill(
                            p,
                            label: '均衡 (默认)',
                            selected: settings.performancePreset == 'balanced',
                            onTap: supported
                                ? () => notifier.updateSettings(
                                    settings.copyWith(
                                      performancePreset: 'balanced',
                                    ),
                                  )
                                : null,
                          ),
                          _choicePill(
                            p,
                            label: '全速',
                            selected:
                                settings.performancePreset == 'full_speed',
                            onTap: supported
                                ? () => notifier.updateSettings(
                                    settings.copyWith(
                                      performancePreset: 'full_speed',
                                    ),
                                  )
                                : null,
                          ),
                          _choicePill(
                            p,
                            label: model.format == 'onnx' ? '后台静默' : '双小核后台静默',
                            selected:
                                settings.performancePreset ==
                                'silent_background',
                            onTap: supported
                                ? () => notifier.updateSettings(
                                    settings.copyWith(
                                      performancePreset: 'silent_background',
                                    ),
                                  )
                                : null,
                          ),
                        ],
                      ),
                      if (settings.performancePreset == 'silent_background')
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            model.format == 'onnx'
                                ? '默认使用双线程和静默通知，不绑定 CPU 核心。'
                                : '预设默认 2小核taskset + nice=10 + 静默通知，骁龙仍保留HTP0',
                          ),
                        ),
                      const SizedBox(height: 12),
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
                                settings.copyWith(
                                  autoSaveToSubtitleLibrary: val,
                                ),
                              )
                            : null,
                      ),
                      if (_hasExpertOverrides(settings)) ...[
                        const SizedBox(height: 6),
                        InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  const LocalAsrExpertSettingsScreen(),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.tune_outlined,
                                  size: 14,
                                  color: p.accent,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '已启用高级推理参数覆盖 · 点击调整',
                                    style: TextStyle(
                                      color: p.accent,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right,
                                  size: 16,
                                  color: p.accent,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _runModelCommand(Future<void> Function() action) async {
    if (_modelCommandBusy) return;
    setState(() => _modelCommandBusy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _modelCommandBusy = false);
    }
  }

  Future<bool> _confirmModelChange(String title, String confirmLabel) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(confirmLabel),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _deleteModel(
    LocalAsrNotifier notifier,
    String name, {
    String? id,
  }) async {
    if (await _confirmModelChange('删除模型「$name」？', '删除') && mounted) {
      await _runModelCommand(
        id == null
            ? notifier.deleteModel
            : () => notifier.deleteCustomModel(id),
      );
    }
  }

  Future<void> _resetVad(LocalAsrNotifier notifier) async {
    if (await _confirmModelChange('恢复内置 VAD 并移除自定义文件？', '恢复') && mounted) {
      await _runModelCommand(notifier.resetVadModel);
    }
  }

  Future<void> _createModel(LocalAsrNotifier notifier) async {
    final form = GlobalKey<FormState>();
    var name = '';
    var format = 'gguf';
    var prompt = '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('添加自定义 ASR 模型'),
          content: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    decoration: const InputDecoration(labelText: '模型名称'),
                    onChanged: (value) => name = value.trim(),
                    validator: (_) => name.isEmpty ? '请输入模型名称' : null,
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: format,
                    decoration: const InputDecoration(labelText: '模型格式'),
                    items: const [
                      DropdownMenuItem(value: 'gguf', child: Text('GGUF')),
                      DropdownMenuItem(value: 'onnx', child: Text('ONNX')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => format = value);
                    },
                  ),
                  if (format == 'gguf')
                    TextFormField(
                      decoration: const InputDecoration(labelText: '推理提示词（可选）'),
                      initialValue: prompt,
                      onChanged: (value) => prompt = value,
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                if (form.currentState?.validate() ?? false) {
                  Navigator.pop(context, true);
                }
              },
              child: const Text('添加'),
            ),
          ],
        ),
      ),
    );
    if (mounted && confirmed == true) {
      await _runModelCommand(
        () => notifier.createCustomModel(
          displayName: name,
          format: format,
          customPrompt: format == 'gguf' ? prompt.trim() : null,
        ),
      );
    }
  }

  Widget _modelManager(KikoNextPalette p, LocalAsrState state) {
    final notifier = ref.read(localAsrProvider.notifier);
    final model = state.modelStatus;
    final enabled =
        state.runtimeInfo.supported && !_modelCommandBusy && !model.downloading;
    return FlatSectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('选择听写模型', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          Column(
            children: [
              for (final entry in model.models.where(
                (e) =>
                    e.id == model.modelId ||
                    e.installed ||
                    e.id == LocalAsrModelStatus.nanoW8 ||
                    e.id == 'qwen3-asr-0.6b-ja-anime-galgame-q8_0',
              ))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: enabled && entry.id != model.modelId
                        ? () => _runModelCommand(
                            () => notifier.selectModel(entry.id),
                          )
                        : null,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: entry.id == model.modelId
                            ? p.accent.withValues(alpha: 0.10)
                            : p.surface2,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: entry.id == model.modelId
                              ? p.accent
                              : p.border,
                          width: 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            entry.id == model.modelId
                                ? Icons.radio_button_checked
                                : Icons.radio_button_unchecked,
                            size: 18,
                            color: entry.id == model.modelId
                                ? p.accent
                                : p.muted,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.displayName,
                                  style: TextStyle(
                                    color: p.text,
                                    fontSize: 13.5,
                                    fontWeight: entry.id == model.modelId
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  switch (entry.id) {
                                    LocalAsrModelStatus.nanoW8 =>
                                      '推荐 · 日语对白与耳语',
                                    LocalAsrModelStatus.nanoW4 =>
                                      '轻量 · 日语对白与耳语',
                                    'transcribe2-nano-galgame' => '离线模型包',
                                    'qwen3-asr-0.6b-ja-anime-galgame-q8_0' =>
                                      state.runtimeInfo.cpuOnly
                                          ? '日语对白 · CPU 多指令集加速'
                                          : '日语对白 · 支持硬件加速',
                                    _ => entry.format.toUpperCase(),
                                  },
                                  style: TextStyle(
                                    color: p.muted,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          FlatBadgePill(
                            label: entry.installed ? '已安装' : '待安装',
                            color: (entry.installed ? p.green : p.orange)
                                .withValues(alpha: 0.14),
                            textColor: entry.installed ? p.green : p.orange,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (_modelCommandBusy) const LinearProgressIndicator(),
          ExpansionTile(
            key: const PageStorageKey('asr-models'),
            tilePadding: EdgeInsets.zero,
            title: const Text('更多模型与自定义导入'),
            children: [
              for (final entry in model.models.where(
                (e) =>
                    !e.installed &&
                    e.id != model.modelId &&
                    e.id != LocalAsrModelStatus.nanoW8 &&
                    e.id != 'qwen3-asr-0.6b-ja-anime-galgame-q8_0',
              ))
                ListTile(
                  title: Text(entry.displayName),
                  subtitle: entry.id == LocalAsrModelStatus.nanoW4
                      ? const Text('轻量版 · 432 MiB')
                      : null,
                  onTap: enabled
                      ? () => _runModelCommand(
                          () => notifier.selectModel(entry.id),
                        )
                      : null,
                ),
              TextButton.icon(
                onPressed: enabled ? () => _createModel(notifier) : null,
                icon: const Icon(Icons.add),
                label: const Text('添加自定义 GGUF / ONNX'),
              ),

              for (final entry in model.models.where((entry) => !entry.builtin))
                ExpansionTile(
                  key: PageStorageKey('asr-custom-${entry.id}'),
                  tilePadding: EdgeInsets.zero,
                  title: Text(entry.displayName),
                  subtitle: Text(entry.format.toUpperCase()),
                  children: [
                    if (entry.mainFile case final file?)
                      _fileRow(p, '主模型', file),
                    if (entry.mmprojFile case final file?)
                      _fileRow(p, '音频编码器', file),
                    if (entry.tokensFile case final file?)
                      _fileRow(p, '词表', file),
                    if (entry.cmvnFile case final file?)
                      _fileRow(p, 'CMVN', file),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final kind
                            in entry.format == 'onnx'
                                ? const ['onnx', 'tokens', 'cmvn']
                                : const ['main', 'mmproj'])
                          OutlinedButton(
                            onPressed: enabled
                                ? () => _runModelCommand(
                                    () => notifier.importCustomModelFile(
                                      entry.id,
                                      kind,
                                    ),
                                  )
                                : null,
                            child: Text('导入 $kind'),
                          ),
                        TextButton(
                          onPressed: enabled
                              ? () => _deleteModel(
                                  notifier,
                                  entry.displayName,
                                  id: entry.id,
                                )
                              : null,
                          child: const Text('删除自定义模型'),
                        ),
                      ],
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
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
                icon: Icon(
                  Icons.delete_sweep,
                  size: 15,
                  color: state.logs.isEmpty ? p.dim : p.red,
                ),
                label: Text(
                  '清空',
                  style: TextStyle(color: state.logs.isEmpty ? p.dim : p.red),
                ),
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
                      key: const PageStorageKey('asr-log-scroll'),
                      primary: false,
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
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.dim, fontSize: 11, height: 1.3),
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
      SnackBarUtil.showWarning(context, '请先下载或导入听写模型');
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
    'vad_segmenting' => '语音切分',
    'loading_model' => '加载 ASR 模型',
    'transcribing' => '识别中',
    'recovering' => '正在重试',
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

bool _hasExpertOverrides(LocalAsrSettings s) =>
    s.cpuAffinityMode != 'auto' ||
    s.customThreads != null ||
    s.customNice != null ||
    s.customBulkGapMillis != null ||
    s.batchSize != 512 ||
    s.ubatchSize != null ||
    s.contextSize != 2048 ||
    s.maxTokens != 256 ||
    s.idleUnloadMinutes != 5 ||
    !s.rtfWatchdogEnabled ||
    s.rtfManualLimit != null;

class LocalAsrExpertSettingsScreen extends ConsumerWidget {
  const LocalAsrExpertSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.kikoPalette;
    final state = ref.watch(localAsrProvider);
    final settings = state.settings;
    final onnx = state.modelStatus.format == 'onnx';
    final topology = state.runtimeInfo.cpuTopology;
    final notifier = ref.read(localAsrProvider.notifier);
    final enabled = state.runtimeInfo.supported;
    final manualCores = settings.cpuAffinityMode == 'custom_cores';
    final manualMask = settings.cpuAffinityMode == 'custom_mask';
    const modes = {
      'auto': '不绑定',
      'little_2': '自动双小核',
      'little_all': '全部小核',
      'custom_cores': '手动选核',
      'custom_mask': '十六进制掩码',
    };

    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(
        backgroundColor: p.bg,
        elevation: 0,
        title: Text(
          '推理高级设置',
          style: TextStyle(
            color: p.text,
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
        actions: [
          TextButton(
            onPressed: enabled && _hasExpertOverrides(settings)
                ? () => _resetDefaults(context, notifier)
                : null,
            child: const Text('恢复默认'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: [
          FlatSectionCard(
            color: p.surface2,
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, color: p.accent, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '仅建议进阶用户调整。留空参数将自动沿用性能预设，修改后将在下次推理或重载模型时生效。',
                    style: TextStyle(
                      color: p.muted,
                      fontSize: 12,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 1. CPU Affinity & Scheduling
          FlatSectionCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  onnx ? 'CPU 线程与间隔' : 'CPU 亲和性与调度',
                  style: TextStyle(
                    color: p.text,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                if (!onnx) ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final mode in modes.entries)
                        ChoiceChip(
                          label: Text(mode.value),
                          selected: settings.cpuAffinityMode == mode.key,
                          onSelected: enabled
                              ? (_) => notifier.patchSettings({
                                  'cpuAffinityMode': mode.key,
                                })
                              : null,
                        ),
                    ],
                  ),
                  if (settings.cpuAffinityMode == 'auto' &&
                      settings.performancePreset == 'silent_background') ...[
                    const SizedBox(height: 6),
                    Text(
                      '后台静默预设自动绑定两个小核',
                      style: TextStyle(color: p.muted, fontSize: 12),
                    ),
                  ],
                  if (!topology.tasksetAvailable && enabled) ...[
                    const SizedBox(height: 6),
                    Text(
                      '设备未提供 taskset',
                      style: TextStyle(color: p.orange, fontSize: 12),
                    ),
                  ],
                  if (state.runtimeInfo.activeAffinityMask
                      case final mask?) ...[
                    const SizedBox(height: 6),
                    Text(
                      '当前生效掩码 $mask',
                      style: TextStyle(color: p.muted, fontSize: 12),
                    ),
                  ],
                  if (topology.cores.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final core in topology.cores)
                          FilterChip(
                            label: Text(_coreLabel(core)),
                            selected:
                                manualCores &&
                                settings.customCpuCores.contains(core.id),
                            onSelected: enabled && manualCores && core.allowed
                                ? (selected) {
                                    final cores = {
                                      ...ref
                                          .read(localAsrProvider)
                                          .settings
                                          .customCpuCores,
                                    };
                                    if (selected) {
                                      cores.add(core.id);
                                    } else {
                                      cores.remove(core.id);
                                    }
                                    notifier.patchSettings({
                                      'customCpuCores': cores.toList()..sort(),
                                    });
                                  }
                                : null,
                          ),
                      ],
                    ),
                  ],
                  if (manualMask)
                    _settingTile(
                      context: context,
                      ref: ref,
                      keyName: 'customCpuMask',
                      label: '十六进制 CPU 掩码',
                      value: settings.customCpuMask,
                      fallback: '未设置',
                      enabled: enabled,
                      parse: (value) {
                        if (value.isEmpty) return null;
                        if (value.length > 16386 ||
                            !RegExp(
                              r'^(?:0[xX])?[0-9a-fA-F]+$',
                            ).hasMatch(value)) {
                          throw const FormatException('请输入十六进制掩码，例如 0x3');
                        }
                        return value;
                      },
                    ),
                  const Divider(),
                ],
                _intSettingTile(
                  context: context,
                  ref: ref,
                  keyName: 'customThreads',
                  label: '线程数',
                  value: settings.customThreads,
                  min: 1,
                  max: 16,
                  optional: true,
                  enabled: enabled,
                ),
                if (!onnx)
                  _intSettingTile(
                    context: context,
                    ref: ref,
                    keyName: 'customNice',
                    label: '进程优先级 (nice)',
                    value: settings.customNice,
                    min: 0,
                    max: 19,
                    optional: true,
                    enabled: enabled,
                  ),
                _intSettingTile(
                  context: context,
                  ref: ref,
                  keyName: 'customBulkGapMillis',
                  label: '批量任务间隔（毫秒）',
                  value: settings.customBulkGapMillis,
                  min: 0,
                  max: 5000,
                  optional: true,
                  enabled: enabled,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 2. Decoding & Memory Params
          FlatSectionCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  onnx ? '内存管理' : '解码与内存参数',
                  style: TextStyle(
                    color: p.text,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                if (!onnx) ...[
                  _intSettingTile(
                    context: context,
                    ref: ref,
                    keyName: 'batchSize',
                    label: '批大小 (batchSize)',
                    value: settings.batchSize,
                    min: 64,
                    max: 2048,
                    optional: false,
                    enabled: enabled,
                  ),
                  _intSettingTile(
                    context: context,
                    ref: ref,
                    keyName: 'ubatchSize',
                    label: '微批大小 (ubatchSize)',
                    value: settings.ubatchSize,
                    min: 32,
                    max: 1024,
                    optional: true,
                    enabled: enabled,
                  ),
                  _intSettingTile(
                    context: context,
                    ref: ref,
                    keyName: 'contextSize',
                    label: '上下文长度',
                    value: settings.contextSize,
                    min: 512,
                    max: 8192,
                    optional: false,
                    enabled: enabled,
                  ),
                  _intSettingTile(
                    context: context,
                    ref: ref,
                    keyName: 'maxTokens',
                    label: '最大输出 token 数',
                    value: settings.maxTokens,
                    min: 32,
                    max: 1024,
                    optional: false,
                    enabled: enabled,
                  ),
                ],
                _intSettingTile(
                  context: context,
                  ref: ref,
                  keyName: 'idleUnloadMinutes',
                  label: '闲置卸载（分钟，0 为关闭）',
                  value: settings.idleUnloadMinutes,
                  min: 0,
                  max: 2147483647,
                  optional: false,
                  enabled: enabled,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 3. Stability Protection
          FlatSectionCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '稳定性保护',
                  style: TextStyle(
                    color: p.text,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('RTF 失控预警与断点重载'),
                  subtitle: const Text('连续 3 次超过阈值时重启推理并重试'),
                  value: settings.rtfWatchdogEnabled,
                  onChanged: enabled
                      ? (value) => notifier.patchSettings({
                          'rtfWatchdogEnabled': value,
                        })
                      : null,
                ),
                if (settings.rtfWatchdogEnabled)
                  _settingTile(
                    context: context,
                    ref: ref,
                    keyName: 'rtfManualLimit',
                    label: 'RTF 上限',
                    value: settings.rtfManualLimit,
                    fallback: '自动（3×中位数 + 1 秒）',
                    enabled: enabled,
                    parse: (text) {
                      if (text.isEmpty) return null;
                      final value = double.tryParse(text);
                      if (value == null || !value.isFinite || value <= 0) {
                        throw const FormatException('请输入大于 0 的有限正数');
                      }
                      return value;
                    },
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _resetDefaults(
    BuildContext context,
    LocalAsrNotifier notifier,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('恢复默认高级推理参数？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('恢复默认'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await notifier.patchSettings({
        'cpuAffinityMode': 'auto',
        'customCpuCores': <int>[],
        'customCpuMask': null,
        'customThreads': null,
        'batchSize': 512,
        'ubatchSize': null,
        'contextSize': 2048,
        'maxTokens': 256,
        'customNice': null,
        'customBulkGapMillis': null,
        'idleUnloadMinutes': 5,
        'rtfWatchdogEnabled': true,
        'rtfManualLimit': null,
      });
    }
  }

  String _coreLabel(CpuCoreInfo core) {
    final cluster = switch (core.cluster) {
      'little' => '小核',
      'medium' => '中核',
      'big' => '大核',
      _ => core.cluster,
    };
    final mhz = core.maxFreqKhz ~/ 1000;
    final frequency = mhz > 0 ? ' · $mhz MHz' : '';
    return 'CPU ${core.id} $cluster$frequency';
  }

  Widget _intSettingTile({
    required BuildContext context,
    required WidgetRef ref,
    required String keyName,
    required String label,
    required int? value,
    required int min,
    required int max,
    required bool optional,
    required bool enabled,
  }) => _settingTile(
    context: context,
    ref: ref,
    keyName: keyName,
    label: label,
    value: value,
    enabled: enabled,
    keyboardType: TextInputType.number,
    parse: (text) {
      if (text.isEmpty && optional) return null;
      final parsed = int.tryParse(text);
      if (parsed == null || parsed < min || parsed > max) {
        throw FormatException('请输入 $min 到 $max 之间的整数');
      }
      return parsed;
    },
  );

  Widget _settingTile({
    required BuildContext context,
    required WidgetRef ref,
    required String keyName,
    required String label,
    required Object? value,
    required bool enabled,
    required Object? Function(String) parse,
    String fallback = '使用预设',
    TextInputType? keyboardType,
  }) => ListTile(
    dense: true,
    contentPadding: EdgeInsets.zero,
    title: Text(label),
    subtitle: Text(value?.toString() ?? fallback),
    trailing: const Icon(Icons.edit_outlined, size: 18),
    onTap: enabled
        ? () async {
            final form = GlobalKey<FormState>();
            var text = value?.toString() ?? '';
            Object? parsed;
            final confirmed = await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: Text(label),
                content: Form(
                  key: form,
                  child: TextFormField(
                    autofocus: true,
                    initialValue: text,
                    keyboardType: keyboardType,
                    decoration: InputDecoration(hintText: fallback),
                    onChanged: (value) => text = value.trim(),
                    validator: (_) {
                      try {
                        parsed = parse(text);
                        return null;
                      } on FormatException catch (error) {
                        return error.message;
                      }
                    },
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: () {
                      if (form.currentState?.validate() ?? false) {
                        Navigator.pop(context, true);
                      }
                    },
                    child: const Text('保存'),
                  ),
                ],
              ),
            );
            if (confirmed == true) {
              await ref.read(localAsrProvider.notifier).patchSettings({
                keyName: parsed,
              });
            }
          }
        : null,
  );
}

class _EngineMessage extends StatelessWidget {
  const _EngineMessage(this.message, {required this.style});
  final String message;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: message,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 3,
          ellipsis: '…',
        )..layout(maxWidth: constraints.maxWidth);
        final truncated = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              message,
              style: style,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            if (truncated)
              TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('详细信息'),
                    content: SingleChildScrollView(
                      child: SelectableText(message),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                ),
                child: const Text('查看详情'),
              ),
          ],
        );
      },
    );
  }
}
