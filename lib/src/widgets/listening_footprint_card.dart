import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/history_record.dart';
import '../providers/work_notes_provider.dart';
import '../screens/search_result_screen.dart';
import '../utils/kiko_next_palette.dart';
import 'kiko_next_brand.dart';

/// Offline local listening footprint card shown at the top of HistoryScreen.
class ListeningFootprintCard extends ConsumerWidget {
  const ListeningFootprintCard({
    super.key,
    required this.records,
    required this.totalCount,
  });

  final List<HistoryRecord> records;
  final int totalCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (records.isEmpty) return const SizedBox.shrink();
    final p = context.kikoPalette;
    final notesCount = ref.watch(workNotesProvider).length;

    var totalPlayedSec = 0;
    final vaCounts = <String, int>{};
    final circleCounts = <String, int>{};
    final tagCounts = <String, int>{};

    for (final rec in records) {
      totalPlayedSec += rec.lastPositionMs ~/ 1000;
      final work = rec.work;
      final circleName = work.name?.trim();
      if (circleName != null && circleName.isNotEmpty) {
        circleCounts.update(circleName, (v) => v + 1, ifAbsent: () => 1);
      }
      for (final va in work.vas ?? const []) {
        final name = va.name.trim();
        if (name.isNotEmpty) {
          vaCounts.update(name, (v) => v + 1, ifAbsent: () => 1);
        }
      }
      for (final tag in work.tags ?? const []) {
        final name = tag.name.trim();
        if (name.isNotEmpty) {
          tagCounts.update(name, (v) => v + 1, ifAbsent: () => 1);
        }
      }
    }

    final topVas = vaCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topTags = tagCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topCircle = circleCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final hours = totalPlayedSec ~/ 3600;
    final mins = (totalPlayedSec % 3600) ~/ 60;
    final durationLabel = hours > 0 ? '${hours}h ${mins}m' : '${mins} 分钟';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: FlatSectionCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.insights_rounded, color: p.accent, size: 18),
                const SizedBox(width: 8),
                Text(
                  '本机听音足迹',
                  style: TextStyle(
                    color: p.text,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Text(
                  '仅本机统计',
                  style: TextStyle(color: p.dim, fontSize: 11),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _statBox(
                    p,
                    label: '已听作品',
                    value: '${totalCount > 0 ? totalCount : records.length}',
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _statBox(p, label: '近期进度', value: durationLabel),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _statBox(p, label: '私密笔记', value: '$notesCount'),
                ),
              ],
            ),
            if (topVas.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                '常听声优（点按检索）',
                style: TextStyle(color: p.muted, fontSize: 11.5),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final entry in topVas.take(4))
                    InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => SearchResultScreen(
                            keyword: '\$va:${entry.key}\$',
                            searchTypeLabel: entry.key,
                          ),
                        ),
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: p.accent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: p.accent.withValues(alpha: 0.30),
                          ),
                        ),
                        child: Text(
                          '${entry.key} · ${entry.value}',
                          style: TextStyle(
                            color: p.accent,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
            if (topTags.isNotEmpty || topCircle.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (topCircle.isNotEmpty)
                    _mutedPill(p, '常听社团 · ${topCircle.first.key}'),
                  for (final tag in topTags.take(3))
                    _mutedPill(p, '#${tag.key}'),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _statBox(
    KikoNextPalette p, {
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: p.text,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(color: p.dim, fontSize: 11)),
        ],
      ),
    );
  }

  Widget _mutedPill(KikoNextPalette p, String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: p.surface2,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(label, style: TextStyle(color: p.muted, fontSize: 11)),
  );
}
