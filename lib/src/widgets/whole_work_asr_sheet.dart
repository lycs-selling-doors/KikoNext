import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/work.dart';
import '../providers/local_asr_provider.dart';
import '../services/local_asr_service.dart';
import '../services/work_audio_collector.dart';
import '../utils/kiko_next_palette.dart';
import '../utils/snackbar_util.dart';

class WholeWorkAsrSheet extends ConsumerStatefulWidget {
  const WholeWorkAsrSheet({
    super.key,
    required this.work,
    required this.items,
    this.currentFolderPath = '',
  });

  final Work work;
  final List<WorkAudioItem> items;
  final String currentFolderPath;

  static Future<void> show(
    BuildContext context, {
    required Work work,
    required List<WorkAudioItem> items,
    String currentFolderPath = '',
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
    ),
  );

  @override
  ConsumerState<WholeWorkAsrSheet> createState() => _WholeWorkAsrSheetState();
}

class _WholeWorkAsrSheetState extends ConsumerState<WholeWorkAsrSheet> {
  final _excluded = <WorkAudioItem>{};
  bool _wholeWork = true;
  bool _skipExisting = true;
  bool _submitting = false;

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
          ]);
      if (!mounted) return;
      SnackBarUtil.showSuccess(
        context,
        count == 0 ? '所选音轨已在队列中' : '已将 $count 条音轨加入听写队列',
      );
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      SnackBarUtil.showError(context, '提交听写任务失败：$error');
      setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(localAsrProvider);
    final visible = widget.items
        .where(
          (item) => _wholeWork || item.folderPath == widget.currentFolderPath,
        )
        .toList();
    final selected = visible
        .where((item) => _eligible(item) && !_excluded.contains(item))
        .toList();
    final enabled = !_submitting;
    return PopScope(
      canPop: enabled,
      child: SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.79,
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
              if (widget.currentFolderPath.isNotEmpty)
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('当前目录')),
                    ButtonSegment(value: true, label: Text('整部作品')),
                  ],
                  selected: {_wholeWork},
                  onSelectionChanged: enabled
                      ? (value) => setState(() => _wholeWork = value.single)
                      : null,
                ),
              SwitchListTile(
                dense: true,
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
                      '共 ${visible.length} 轨',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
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
              const Divider(height: 1),
              Expanded(
                child: visible.isEmpty
                    ? const Center(child: Text('此目录没有可听写的音轨'))
                    : ListView.builder(
                        itemCount: visible.length,
                        itemBuilder: (context, index) {
                          final item = visible[index];
                          return CheckboxListTile(
                            dense: true,
                            title: Text(item.track.title),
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
                        },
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
                              state.runtimeInfo.supported
                          ? () => _submit(selected)
                          : null,
                      child: Text('开始批量听写 (${selected.length} 条)'),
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
}
