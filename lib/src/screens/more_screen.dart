import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/sort_options.dart';
import '../models/work.dart';
import '../providers/auth_provider.dart';
import '../providers/local_asr_provider.dart';
import '../providers/update_provider.dart';
import '../utils/kiko_next_palette.dart';
import '../utils/snackbar_util.dart';
import '../widgets/kiko_next_brand.dart';
import 'account_management_screen.dart';
import 'blocked_items_screen.dart';
import 'downloads_screen.dart';
import 'history_screen.dart';
import 'local_asr_screen.dart';
import 'local_downloads_screen.dart';
import 'playlists_screen.dart';
import 'settings_screen.dart';
import 'subtitle_library_screen.dart';
import 'work_detail_screen.dart';

class MoreScreen extends ConsumerStatefulWidget {
  const MoreScreen({super.key});

  @override
  ConsumerState<MoreScreen> createState() => _MoreScreenState();
}

class _MoreScreenState extends ConsumerState<MoreScreen> {
  bool _pickingRandom = false;

  Future<void> _openRandomWork() async {
    if (_pickingRandom) return;
    setState(() => _pickingRandom = true);
    try {
      final api = ref.read(kikoeruApiServiceProvider);
      final resp = await api.getWorks(
        page: 1,
        pageSize: 20,
        order: SortOrder.randomSeed.value,
      );
      final rawList = resp['works'] as List<dynamic>? ?? const [];
      if (rawList.isEmpty) {
        if (mounted) SnackBarUtil.showWarning(context, '未找到可随机播放的作品');
        return;
      }
      final picked = rawList[Random().nextInt(rawList.length)];
      final work = Work.fromJson(Map<String, dynamic>.from(picked as Map));
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => WorkDetailScreen(work: work)),
      );
    } catch (e) {
      if (mounted) {
        SnackBarUtil.showError(context, '随心听加载失败: $e');
      }
    } finally {
      if (mounted) setState(() => _pickingRandom = false);
    }
  }

  void _pushSubpage(String title, Widget body, {List<Widget>? actions}) {
    final p = context.kikoPalette;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: p.bg,
          appBar: AppBar(
            backgroundColor: p.bg,
            elevation: 0,
            title: Text(
              title,
              style: TextStyle(
                color: p.text,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            actions: actions,
          ),
          body: body,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final auth = ref.watch(authProvider);
    final asrState = ref.watch(localAsrProvider);
    final showUpdateBadge = ref.watch(showUpdateRedDotProvider);
    final activeAsrCount = asrState.jobs.where((j) => j.isActive).length;
    final hostLabel =
        (auth.host != null && auth.host!.trim().isNotEmpty) ? auth.host! : '未连接';

    final items = <_MoreMenuItem>[
      _MoreMenuItem(
        icon: Icons.history,
        title: '播放历史',
        onTap: () => _pushSubpage('播放历史', const HistoryScreen()),
      ),
      _MoreMenuItem(
        icon: Icons.queue_music,
        title: '歌单',
        onTap: () => _pushSubpage('歌单', const PlaylistsScreen()),
      ),
      _MoreMenuItem(
        icon: Icons.block,
        title: '黑名单',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const BlockedItemsScreen()),
        ),
      ),
      _MoreMenuItem(
        icon: Icons.shuffle,
        title: '随心听',
        trailing: _pickingRandom
            ? SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: p.accent,
                ),
              )
            : null,
        onTap: _openRandomWork,
      ),
      _MoreMenuItem(
        icon: Icons.download_outlined,
        title: '下载',
        onTap: () => _pushSubpage(
          '下载',
          const LocalDownloadsScreen(),
          actions: [
            IconButton(
              tooltip: '下载队列',
              icon: const Icon(Icons.downloading),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const DownloadsScreen()),
              ),
            ),
          ],
        ),
      ),
      _MoreMenuItem(
        icon: Icons.subtitles_outlined,
        title: '歌词库',
        onTap: () => _pushSubpage('歌词库', const SubtitleLibraryScreen()),
      ),
      _MoreMenuItem(
        icon: Icons.graphic_eq,
        title: '本地听写',
        badgeText: activeAsrCount > 0 ? '$activeAsrCount 进行中' : null,
        subtitle: asrState.modelStatus.installed
            ? 'V3 R18 + Galgame Q8_0 就绪'
            : '端侧离线字幕转写',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const LocalAsrScreen()),
        ),
      ),
      _MoreMenuItem(
        icon: Icons.settings_outlined,
        title: '设置',
        showDot: showUpdateBadge,
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const SettingsScreen()),
        ),
      ),
    ];

    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            Text(
              '更多',
              style: TextStyle(
                color: p.text,
                fontSize: 24,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 16),
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                    builder: (_) => const AccountManagementScreen()),
              ),
              child: FlatSectionCard(
                radius: 16,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                child: Row(
                  children: [
                    const KikoNextLogoMark(size: 42),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'KikoNext',
                            style: TextStyle(
                              color: p.text,
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '服务器: $hostLabel',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.muted, fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, color: p.dim, size: 20),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            FlatSectionCard(
              radius: 16,
              child: Column(
                children: [
                  for (var i = 0; i < items.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        thickness: 1,
                        indent: 66,
                        color: p.border.withValues(alpha: 0.7),
                      ),
                    _buildMenuTile(p, items[i]),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMenuTile(KikoNextPalette p, _MoreMenuItem item) {
    return InkWell(
      onTap: item.onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: p.surface2,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(item.icon, color: p.accent, size: 19),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    style: TextStyle(
                      color: p.text,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (item.subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      item.subtitle!,
                      style: TextStyle(color: p.dim, fontSize: 11.5),
                    ),
                  ],
                ],
              ),
            ),
            if (item.badgeText != null) ...[
              FlatBadgePill(
                label: item.badgeText!,
                color: p.accent.withValues(alpha: 0.16),
                textColor: p.accent,
                borderColor: p.accent.withValues(alpha: 0.35),
              ),
              const SizedBox(width: 8),
            ],
            if (item.showDot) ...[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: p.red,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
            ],
            item.trailing ??
                Icon(Icons.chevron_right, color: p.dim, size: 19),
          ],
        ),
      ),
    );
  }
}

class _MoreMenuItem {
  const _MoreMenuItem({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.badgeText,
    this.showDot = false,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;
  final String? subtitle;
  final String? badgeText;
  final bool showDot;
  final Widget? trailing;
}
