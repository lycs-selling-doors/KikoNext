import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/audio_provider.dart';
import '../../providers/lyric_provider.dart';
import '../../providers/live_subtitle_provider.dart';
import '../../services/live_archive.dart';
import '../../utils/kiko_next_palette.dart';
import '../../utils/snackbar_util.dart';

class LiveStatusBar extends StatelessWidget {
  const LiveStatusBar({super.key, required this.live, required this.onStop});
  final LiveView live;
  final VoidCallback onStop;
  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    return Row(
      children: [
        Icon(Icons.graphic_eq_rounded, color: p.accent, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            live.saveError ? '保存失败，请手动导出' : live.status,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              color: live.saveError ? p.red : p.muted,
            ),
          ),
        ),
        if (live.rows.isNotEmpty && !live.saveError)
          Tooltip(
            message: live.saving ? '正在保存' : '已保存在本机',
            child: Icon(
              live.saving
                  ? Icons.bookmark_border_rounded
                  : Icons.bookmark_rounded,
              color: p.muted,
              size: 17,
            ),
          ),
        IconButton(
          tooltip: '停止生成',
          icon: Icon(Icons.stop_circle_outlined, color: p.text),
          onPressed: onStop,
        ),
      ],
    );
  }
}

class LiveTools extends ConsumerWidget {
  const LiveTools({super.key, required this.onToggle, required this.onShow});
  final VoidCallback onToggle, onShow;
  Future<void> _export(
    BuildContext context,
    String title,
    List<SavedCue> rows,
  ) async {
    try {
      final name = title
          .trim()
          .replaceFirst(
            RegExp(r'\.(mp3|wav|flac|m4a|aac|ogg|opus)$', caseSensitive: false),
            '',
          )
          .replaceAll(RegExp(r'[^\p{L}\p{N} ._-]', unicode: true), '_')
          .trim();
      final text = LiveArchive.vtt(rows);
      final path = await FilePicker.platform.saveFile(
        fileName: '${name.isEmpty ? "subtitles" : name}.vtt',
        bytes: utf8.encode(text),
      );
      if (path == null) return;
      if (!Platform.isAndroid && !Platform.isIOS) {
        await File(path).writeAsString(text);
      }
      if (context.mounted) SnackBarUtil.showSuccess(context, '已导出字幕');
    } catch (_) {
      if (context.mounted) SnackBarUtil.showError(context, '无法导出字幕，请重新选择保存位置');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(currentTrackProvider).valueOrNull;
    if (track == null) return const SizedBox.shrink();
    final p = context.kikoPalette;
    final live = ref.watch(liveSubtitleProvider);
    final saved = ref.watch(savedLiveProvider(track));
    final rows = live?.rows ?? saved.valueOrNull ?? const <SavedCue>[];
    final hasOriginal = ref.watch(
      lyricControllerProvider.select((s) => s.lyrics.isNotEmpty),
    );
    final showing = ref.watch(displayedLiveRowsProvider) != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '字幕',
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w700,
                    color: p.text,
                  ),
                ),
              ),
              FilledButton.icon(
                onPressed: onToggle,
                icon: Icon(
                  live == null
                      ? Icons.auto_awesome_outlined
                      : Icons.stop_rounded,
                  size: 17,
                ),
                label: Text(live == null ? '随听随译' : '停止生成'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (rows.isNotEmpty)
            Material(
              color: p.surface2,
              borderRadius: BorderRadius.circular(16),
              child: ListTile(
                leading: Icon(Icons.bookmarks_outlined, color: p.accent),
                title: Text(
                  live?.saveError == true
                      ? '保存失败，请导出'
                      : '本曲字幕 · ${rows.length} 句',
                ),
                subtitle: Text(
                  live != null
                      ? live.status
                      : showing
                      ? (hasOriginal ? '正在使用 · 点按切回原字幕' : '正在使用 · 查看字幕')
                      : '点按载入已保存的字幕',
                ),
                trailing: IconButton(
                  tooltip: '导出 VTT',
                  icon: const Icon(Icons.ios_share_rounded),
                  onPressed: () => _export(context, track.title, rows),
                ),
                onTap: () {
                  if (live == null && (!showing || hasOriginal)) {
                    ref.read(archiveChoiceProvider(track).notifier).state =
                        !showing;
                  }
                  onShow();
                },
              ),
            )
          else if (saved.hasError)
            const Text('暂时无法读取本曲字幕'),
        ],
      ),
    );
  }
}
