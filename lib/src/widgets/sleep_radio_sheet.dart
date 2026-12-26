import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/sort_options.dart';
import '../models/work.dart';
import '../providers/audio_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/history_provider.dart';
import '../providers/settings_provider.dart';
import '../screens/work_detail_screen.dart';
import '../utils/kiko_next_palette.dart';
import '../utils/snackbar_util.dart';
import 'studio_menu.dart';

enum _RadioSource { discover, history }

/// Sleep Radio / Blind-Box discovery sheet: picks a matching ASMR work with
/// optional duration & vibe tag filters and can arm Smart Sleep automatically.
class SleepRadioSheet extends ConsumerStatefulWidget {
  const SleepRadioSheet({super.key});

  static Future<void> show(BuildContext context) => showStudioBottomSheet<void>(
    context: context,
    builder: (_) => const SleepRadioSheet(),
  );

  @override
  ConsumerState<SleepRadioSheet> createState() => _SleepRadioSheetState();
}

class _SleepRadioSheetState extends ConsumerState<SleepRadioSheet> {
  static const _vibeTags = ['低语', '掏耳', '治愈', '催眠', '双声道', '耳舐め'];

  _RadioSource _source = _RadioSource.discover;
  int _minMinutes = 20;
  final Set<String> _selectedTags = {'低语'};
  bool _autoSmartSleep = true;
  bool _loading = false;

  Future<void> _launchBlindBox() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final candidates = <Work>[];
      if (_source == _RadioSource.history) {
        final history = ref.read(historyProvider).records;
        for (final rec in history) {
          final durMin = (rec.work.duration ?? 0) ~/ 60;
          if (_minMinutes > 0 && durMin > 0 && durMin < _minMinutes) continue;
          candidates.add(rec.work);
        }
      } else {
        final api = ref.read(kikoeruApiServiceProvider);
        final keyword = _selectedTags.map((t) => '\$tag:$t\$').join(' ');
        final resp = keyword.isEmpty
            ? await api.getWorks(
                page: 1,
                pageSize: 30,
                order: SortOrder.randomSeed.value,
              )
            : await api.searchWorks(
                keyword: keyword,
                page: 1,
                pageSize: 30,
                order: SortOrder.randomSeed.value,
              );
        final rawList = resp['works'] as List<dynamic>? ?? const [];
        for (final item in rawList.whereType<Map>()) {
          final work = Work.fromJson(Map<String, dynamic>.from(item));
          final durMin = (work.duration ?? 0) ~/ 60;
          if (_minMinutes > 0 && durMin > 0 && durMin < _minMinutes) continue;
          candidates.add(work);
        }
        // Relax duration constraint if too strict
        if (candidates.isEmpty && rawList.isNotEmpty) {
          for (final item in rawList.whereType<Map>()) {
            candidates.add(Work.fromJson(Map<String, dynamic>.from(item)));
          }
        }
      }

      if (candidates.isEmpty) {
        if (mounted) {
          SnackBarUtil.showWarning(context, '未匹配到合适作品，试着放宽标签或时长条件');
        }
        return;
      }

      final picked = candidates[Random().nextInt(candidates.length)];
      final smartReady = ref.read(smartSleepSupportedProvider).valueOrNull == true;
      if (_autoSmartSleep && smartReady) {
        final smartSettings = ref.read(smartSleepSettingsProvider);
        await ref
            .read(sleepTimerProvider.notifier)
            .startSmartSleep(smartSettings);
      }

      if (!mounted) return;
      Navigator.of(context).pop();
      SnackBarUtil.showSuccess(
        context,
        _autoSmartSleep ? '助眠盲盒已抽取并开启智能入睡' : '已为你抽取盲盒作品',
      );
      await Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => WorkDetailScreen(work: picked)));
    } catch (e) {
      if (mounted) {
        SnackBarUtil.showError(context, '助眠电台抽取失败: $e');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final smartSupported =
        ref.watch(smartSleepSupportedProvider).valueOrNull == true;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StudioSheetHeader(
              title: '助眠电台 · 盲盒随心听',
              subtitle: '按氛围与时长随机挑一部，一键进入助眠状态',
              leading: Icon(
                Icons.nights_stay_rounded,
                color: p.accent,
                size: 21,
              ),
              padding: const EdgeInsets.fromLTRB(4, 2, 0, 12),
            ),
            Text(
              '片源范围',
              style: TextStyle(
                color: p.muted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: StudioBentoTile(
                    icon: Icons.explore_outlined,
                    label: '发现页盲盒',
                    value: '按氛围随机发现',
                    active: _source == _RadioSource.discover,
                    onTap: () =>
                        setState(() => _source = _RadioSource.discover),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: StudioBentoTile(
                    icon: Icons.history_rounded,
                    label: '熟悉回听',
                    value: '从播放历史抽取',
                    active: _source == _RadioSource.history,
                    onTap: () =>
                        setState(() => _source = _RadioSource.history),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              '最短时长',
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
                for (final mins in [0, 20, 40, 60])
                  ChoiceChip(
                    label: Text(mins == 0 ? '不限时长' : '≥ $mins 分钟'),
                    selected: _minMinutes == mins,
                    onSelected: (_) => setState(() => _minMinutes = mins),
                  ),
              ],
            ),
            if (_source == _RadioSource.discover) ...[
              const SizedBox(height: 14),
              Text(
                '氛围偏好（可多选，留空即全随机）',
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
                  for (final tag in _vibeTags)
                    FilterChip(
                      label: Text(tag),
                      selected: _selectedTags.contains(tag),
                      onSelected: (selected) {
                        setState(() {
                          if (selected) {
                            _selectedTags.add(tag);
                          } else {
                            _selectedTags.remove(tag);
                          }
                        });
                      },
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            if (smartSupported)
              Material(
                color: p.surface2,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: p.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: SwitchListTile(
                  dense: true,
                  title: const Text(
                    '开播后自动开启智能入睡',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text(
                    '手机熄屏静置后自动淡出暂停',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  value: _autoSmartSleep,
                  onChanged: (v) => setState(() => _autoSmartSleep = v),
                ),
              ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _loading ? null : _launchBlindBox,
              icon: _loading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.casino_rounded, size: 19),
              label: Text(_loading ? '正在抽取助眠盲盒…' : '抽取盲盒作品'),
            ),
          ],
        ),
      ),
    );
  }
}
