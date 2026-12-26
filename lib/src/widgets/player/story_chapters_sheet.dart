import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/audio_track.dart';
import '../../models/story_chapter.dart';
import '../../providers/audio_provider.dart';
import '../../providers/live_subtitle_provider.dart';
import '../../providers/story_chapter_provider.dart';
import '../../screens/llm_settings_screen.dart';
import '../../screens/local_asr_screen.dart';
import '../../utils/kiko_next_palette.dart';
import '../../utils/snackbar_util.dart';
import '../../utils/string_utils.dart';
import '../studio_menu.dart';

class StoryChaptersSheet extends ConsumerStatefulWidget {
  const StoryChaptersSheet({super.key, required this.track});

  final AudioTrack track;

  static Future<void> show(BuildContext context, AudioTrack track) =>
      showStudioBottomSheet<void>(
        context: context,
        builder: (_) => StoryChaptersSheet(track: track),
      );

  @override
  ConsumerState<StoryChaptersSheet> createState() => _StoryChaptersSheetState();
}

class _StoryChaptersSheetState extends ConsumerState<StoryChaptersSheet> {
  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(storyChapterProvider.notifier).loadForTrack(widget.track),
    );
  }

  Future<void> _generate() async {
    final lyrics = ref.read(playerLyricsProvider).lyrics;
    final duration = ref.read(durationProvider).valueOrNull;
    if (lyrics.isEmpty) {
      SnackBarUtil.showWarning(context, '当前曲目暂无字幕，请先加载或听写字幕');
      return;
    }
    final result = await ref
        .read(storyChapterProvider.notifier)
        .generate(
          track: widget.track,
          lyrics: lyrics,
          trackDuration: duration,
        );
    if (!mounted) return;
    if (result != null) {
      SnackBarUtil.showSuccess(context, '已生成 ${result.chapters.length} 个剧情章节');
    }
  }

  Future<void> _addManualChapter() async {
    final pos = ref.read(positionProvider).valueOrNull ?? Duration.zero;
    final titleCtrl = TextEditingController();
    final summaryCtrl = TextEditingController();
    var selectedMood = '对白';
    const moods = ['序幕', '对白', '耳边', '互动', '高能', '助眠'];

    final created = await showStudioBottomSheet<StoryChapter>(
      context: context,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) => SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(ctx).bottom,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    StudioSheetHeader(
                      title: '添加剧情节点',
                      subtitle: '时间点 ${formatDuration(pos, padHours: false)}',
                      padding: const EdgeInsets.fromLTRB(4, 2, 0, 12),
                    ),
                    TextField(
                      controller: titleCtrl,
                      autofocus: true,
                      maxLength: 20,
                      decoration: const InputDecoration(
                        labelText: '章节名称',
                        hintText: '例如：左耳轻声掏耳',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: summaryCtrl,
                      maxLength: 50,
                      decoration: const InputDecoration(
                        labelText: '简短备注（可选）',
                        hintText: '例如：节奏放缓，适合直接入睡',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final mood in moods)
                          ChoiceChip(
                            label: Text(mood),
                            selected: selectedMood == mood,
                            onSelected: (_) =>
                                setModalState(() => selectedMood = mood),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    FilledButton(
                      onPressed: () {
                        final title = titleCtrl.text.trim();
                        if (title.isEmpty) return;
                        Navigator.of(sheetCtx).pop(
                          StoryChapter(
                            startMs: pos.inMilliseconds,
                            title: title,
                            summary: summaryCtrl.text.trim(),
                            mood: selectedMood,
                          ),
                        );
                      },
                      child: Text(
                        '保存到 ${formatDuration(pos, padHours: false)}',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    titleCtrl.dispose();
    summaryCtrl.dispose();
    if (created != null && mounted) {
      await ref
          .read(storyChapterProvider.notifier)
          .addManualChapter(widget.track, created);
      if (mounted) SnackBarUtil.showSuccess(context, '已添加剧情节点');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final state = ref.watch(storyChapterProvider);
    final lyrics = ref.watch(playerLyricsProvider).lyrics;
    final position = ref.watch(positionProvider).valueOrNull ?? Duration.zero;
    final chapters = state.chapters;
    final active = state.chapterSet?.chapterAt(position);

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.80,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            StudioSheetHeader(
              title: '剧情时间轴',
              subtitle: widget.track.title,
              leading: Icon(
                Icons.auto_stories_rounded,
                color: p.green,
                size: 20,
              ),
              trailing: IconButton(
                tooltip: '手动添加当前节点',
                onPressed: _addManualChapter,
                icon: Icon(
                  Icons.add_circle_outline_rounded,
                  color: p.accent,
                  size: 21,
                ),
              ),
            ),
            if (state.isGenerating)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(color: p.accent),
                    const SizedBox(height: 6),
                    Text(
                      '正在根据字幕提炼剧情章节与时间节点…',
                      style: TextStyle(color: p.muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
            if (state.error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: p.orange.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.orange.withValues(alpha: 0.35)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.info_outline, color: p.orange, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          state.error!,
                          style: TextStyle(color: p.text, fontSize: 12.5),
                        ),
                      ),
                      if (state.error!.contains('API Key'))
                        TextButton(
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const LLMSettingsScreen(),
                              ),
                            );
                          },
                          child: const Text('去配置'),
                        ),
                    ],
                  ),
                ),
              ),
            if (chapters.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
                child: Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: p.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Icon(
                        Icons.timeline_rounded,
                        size: 36,
                        color: p.accent.withValues(alpha: 0.85),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '把长轨拆成可跳转的剧情章节',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: p.text,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        lyrics.isNotEmpty
                            ? '当前曲目已有 ${lyrics.length} 条字幕，可直接用 AI 提炼序幕、掏耳、耳边互动、哄睡等时间节点。'
                            : '当前曲目尚未加载字幕。你可以先用 Transcribe 2 听写字幕再自动提炼，或现在就手动标记当前时间点。',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: p.muted,
                          fontSize: 12.5,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (lyrics.isNotEmpty)
                        FilledButton.icon(
                          onPressed: state.isGenerating ? null : _generate,
                          icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                          label: const Text('AI 生成剧情时间轴'),
                        )
                      else
                        FilledButton.icon(
                          onPressed: () {
                            Navigator.of(context).pop();
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const LocalAsrScreen(),
                              ),
                            );
                          },
                          icon: const Icon(Icons.graphic_eq_rounded, size: 18),
                          label: const Text('前往本地听写生成字幕'),
                        ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _addManualChapter,
                        icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                        label: Text(
                          '手动标记当前时刻 (${formatDuration(position, padHours: false)})',
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
                  itemCount: chapters.length,
                  itemBuilder: (context, index) {
                    final chapter = chapters[index];
                    final isCurrent = active == chapter;
                    final isLast = index == chapters.length - 1;
                    return InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () {
                        ref
                            .read(audioPlayerControllerProvider.notifier)
                            .seekAndPersist(chapter.position);
                        Navigator.of(context).pop();
                      },
                      child: IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              width: 24,
                              child: Column(
                                children: [
                                  const SizedBox(height: 14),
                                  Container(
                                    width: isCurrent ? 11 : 8,
                                    height: isCurrent ? 11 : 8,
                                    decoration: BoxDecoration(
                                      color: isCurrent ? p.accent : p.dim,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  if (!isLast)
                                    Expanded(
                                      child: Container(
                                        width: 1.5,
                                        margin: const EdgeInsets.symmetric(
                                          vertical: 4,
                                        ),
                                        color: p.border,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: isCurrent
                                      ? p.accent.withValues(alpha: 0.12)
                                      : p.surface2,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: isCurrent
                                        ? p.accent.withValues(alpha: 0.45)
                                        : p.border,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 7,
                                                      vertical: 2,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: isCurrent
                                                      ? p.accent
                                                      : p.surface3,
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  formatDuration(
                                                    chapter.position,
                                                    padHours: false,
                                                  ),
                                                  style: TextStyle(
                                                    color: isCurrent
                                                        ? Colors.white
                                                        : p.muted,
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w700,
                                                    fontFeatures: const [
                                                      FontFeature.tabularFigures(),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                              if (chapter.mood.isNotEmpty) ...[
                                                const SizedBox(width: 6),
                                                Text(
                                                  chapter.mood,
                                                  style: TextStyle(
                                                    color: p.green,
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            chapter.title,
                                            style: TextStyle(
                                              color: p.text,
                                              fontSize: 14,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          if (chapter.summary.isNotEmpty) ...[
                                            const SizedBox(height: 3),
                                            Text(
                                              chapter.summary,
                                              style: TextStyle(
                                                color: p.muted,
                                                fontSize: 12,
                                                height: 1.35,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: '删除节点',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () => ref
                                          .read(storyChapterProvider.notifier)
                                          .removeChapter(widget.track, index),
                                      icon: Icon(
                                        Icons.delete_outline_rounded,
                                        size: 17,
                                        color: p.dim,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _addManualChapter,
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('标记当前'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: state.isGenerating || lyrics.isEmpty
                            ? null
                            : _generate,
                        icon: const Icon(Icons.auto_awesome_rounded, size: 17),
                        label: const Text('AI 重新提炼'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
