import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/audio_track.dart';
import '../models/work_private_note.dart';
import '../providers/audio_provider.dart';
import '../providers/work_notes_provider.dart';
import '../utils/kiko_next_palette.dart';
import '../utils/snackbar_util.dart';
import '../utils/string_utils.dart';
import 'studio_menu.dart';

class WorkNotesSheet extends ConsumerStatefulWidget {
  const WorkNotesSheet({
    super.key,
    required this.workId,
    required this.workTitle,
    this.activeTrack,
    this.currentPosition,
  });

  final int workId;
  final String workTitle;
  final AudioTrack? activeTrack;
  final Duration? currentPosition;

  static Future<void> show(
    BuildContext context, {
    required int workId,
    required String workTitle,
    AudioTrack? activeTrack,
    Duration? currentPosition,
  }) => showStudioBottomSheet<void>(
    context: context,
    builder: (_) => WorkNotesSheet(
      workId: workId,
      workTitle: workTitle,
      activeTrack: activeTrack,
      currentPosition: currentPosition,
    ),
  );

  @override
  ConsumerState<WorkNotesSheet> createState() => _WorkNotesSheetState();
}

class _WorkNotesSheetState extends ConsumerState<WorkNotesSheet> {
  static const _presetTags = [
    '助眠神作',
    '高能耳边',
    '掏耳必听',
    '纯爱剧情',
    '适合午休',
    '注意音量',
  ];

  late final TextEditingController _memoController;
  late final TextEditingController _bookmarkController;
  late Set<String> _selectedTags;

  @override
  void initState() {
    super.initState();
    final existing = ref.read(workNotesProvider.notifier).noteFor(widget.workId);
    _memoController = TextEditingController(text: existing.memo);
    _bookmarkController = TextEditingController();
    _selectedTags = existing.tags.toSet();
  }

  @override
  void dispose() {
    _memoController.dispose();
    _bookmarkController.dispose();
    super.dispose();
  }

  Future<void> _saveMemo() async {
    await ref
        .read(workNotesProvider.notifier)
        .updateMemoAndTags(
          widget.workId,
          memo: _memoController.text,
          tags: _selectedTags.toList(),
        );
    if (mounted) SnackBarUtil.showSuccess(context, '私密笔记已保存（仅本机可见）');
  }

  Future<void> _addCurrentBookmark() async {
    final track = widget.activeTrack;
    final pos = widget.currentPosition ?? Duration.zero;
    if (track == null) return;
    await ref
        .read(workNotesProvider.notifier)
        .addBookmark(
          widget.workId,
          trackId: track.id,
          trackTitle: track.title,
          positionMs: pos.inMilliseconds,
          note: _bookmarkController.text,
        );
    _bookmarkController.clear();
    if (mounted) {
      SnackBarUtil.showSuccess(
        context,
        '已标记 ${formatDuration(pos, padHours: false)}',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final notesMap = ref.watch(workNotesProvider);
    final note = notesMap[widget.workId] ?? WorkPrivateNote(workId: widget.workId);
    final pos = widget.currentPosition ?? Duration.zero;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.82,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              StudioSheetHeader(
                title: '私密笔记与时间戳',
                subtitle: widget.workTitle,
                leading: Icon(
                  Icons.edit_note_rounded,
                  color: p.accent,
                  size: 22,
                ),
                trailing: TextButton(
                  onPressed: _saveMemo,
                  child: const Text('保存'),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 20),
                  children: [
                    if (widget.activeTrack != null) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: p.accent.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: p.accent.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.bookmark_add_rounded,
                                  size: 16,
                                  color: p.accent,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '记录此刻 · ${formatDuration(pos, padHours: false)}',
                                    style: TextStyle(
                                      color: p.text,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _bookmarkController,
                                    decoration: const InputDecoration(
                                      hintText: '写一句备注（如：左耳掏耳超绝）',
                                      isDense: true,
                                    ),
                                    onSubmitted: (_) => _addCurrentBookmark(),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                FilledButton(
                                  onPressed: _addCurrentBookmark,
                                  child: const Text('打点'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],
                    Text(
                      '心情 / 体验标签',
                      style: TextStyle(
                        color: p.muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final tag in _presetTags)
                          FilterChip(
                            label: Text(tag),
                            selected: _selectedTags.contains(tag),
                            onSelected: (checked) {
                              setState(() {
                                if (checked) {
                                  _selectedTags.add(tag);
                                } else {
                                  _selectedTags.remove(tag);
                                }
                              });
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '个人备注（仅存于本机，不受清缓存影响）',
                      style: TextStyle(
                        color: p.muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _memoController,
                      maxLines: 3,
                      minLines: 2,
                      decoration: const InputDecoration(
                        hintText: '记录亮点、雷点提醒、适合的助眠音量等…',
                      ),
                    ),
                    if (note.bookmarks.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Text(
                        '已收藏时间戳 (${note.bookmarks.length})',
                        style: TextStyle(
                          color: p.muted,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final bm in note.bookmarks)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Material(
                            color: p.surface2,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(color: p.border),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: ListTile(
                            dense: true,
                            leading: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: p.accent.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                formatDuration(bm.position, padHours: false),
                                style: TextStyle(
                                  color: p.accent,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                            title: Text(
                              bm.note,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: p.text,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              bm.trackTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: p.muted, fontSize: 11.5),
                            ),
                            trailing: IconButton(
                              tooltip: '删除',
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                size: 18,
                                color: p.dim,
                              ),
                              onPressed: () => ref
                                  .read(workNotesProvider.notifier)
                                  .removeBookmark(widget.workId, bm.id),
                            ),
                            onTap: () {
                              final playing = ref
                                  .read(currentTrackProvider)
                                  .valueOrNull;
                              if (playing != null && playing.id == bm.trackId) {
                                ref
                                    .read(audioPlayerControllerProvider.notifier)
                                    .seekAndPersist(bm.position);
                                Navigator.of(context).pop();
                              } else {
                                SnackBarUtil.showInfo(
                                  context,
                                  '请先播放「${bm.trackTitle}」再跳转到 ${formatDuration(bm.position, padHours: false)}',
                                );
                              }
                            },
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
