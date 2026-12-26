// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:url_launcher/url_launcher.dart';
import '../utils/age_rating.dart';
import '../utils/kiko_next_palette.dart';
import '../utils/snackbar_util.dart';
import '../utils/string_utils.dart';
import '../../l10n/app_localizations.dart';

import '../models/work.dart';
import '../providers/auth_provider.dart';
import '../providers/settings_provider.dart';
import '../services/work_audio_collector.dart';
import '../utils/file_tree_utils.dart';
import '../widgets/subtitle_polish_dialog.dart';
import '../widgets/whole_work_asr_sheet.dart';
import '../widgets/studio_menu.dart';
import '../widgets/work_notes_sheet.dart';
import '../providers/work_notes_provider.dart';
import '../services/download_service.dart';
import '../services/downloaded_file_state_scanner.dart';
import '../widgets/add_to_playlist_dialog.dart';
import '../widgets/age_rating_chip.dart';
import '../widgets/circle_chip.dart';
import '../widgets/kiko_next_brand.dart';
import '../widgets/privacy_blur_cover.dart';
import '../widgets/va_chip.dart';
import '../widgets/scrollable_appbar.dart';
import '../services/work_track_file_builder.dart';
import '../utils/system_ui_style.dart';
import '../widgets/file_explorer_widget.dart';
import '../widgets/file_selection_dialog.dart';
import '../widgets/global_audio_player_wrapper.dart';
import '../widgets/responsive_dialog.dart';
import '../widgets/work_bookmark_manager.dart';
import '../widgets/rating_detail_popup.dart';
import '../services/translation_service.dart';
import '../widgets/download_fab.dart';
import '../providers/work_detail_display_provider.dart';
import '../widgets/work_detail/tag_vote_dialog.dart';
import '../widgets/work_detail/add_tag_dialog.dart';
import '../widgets/work_detail/recommendation_section.dart';
import '../widgets/work_detail/work_metadata_sections.dart';
import '../widgets/work_detail/work_extra_sections.dart';
import '../widgets/work_detail/work_detail_error_banner.dart';
import '../widgets/work_detail/work_progress_action_button.dart';

import '../widgets/image_gallery_screen.dart';

class WorkDetailScreen extends ConsumerStatefulWidget {
  final Work work;
  final String? heroTag;
  final ImageProvider<Object>? initialCoverImageProvider;

  const WorkDetailScreen({
    super.key,
    required this.work,
    this.heroTag,
    this.initialCoverImageProvider,
  });

  @override
  ConsumerState<WorkDetailScreen> createState() => _WorkDetailScreenState();
}

class _WorkDetailScreenState extends ConsumerState<WorkDetailScreen> {
  Work? _detailedWork;
  String? _errorMessage;
  bool _showHDImage = false; // 控制是否显示高清图片
  ImageProvider? _hdImageProvider; // 预加载的高清图片
  String? _currentProgress; // 当前收藏状态
  int? _currentRating; // 当前评分
  bool _isUpdatingProgress = false; // 是否正在更新状态
  bool _isOpeningFileSelection = false; // iOS上防止快速重复点击造成对话框立即关闭
  bool _isOpeningProgressDialog = false; // 防止标记状态对话框重复快速打开
  final FileExplorerController _fileExplorerController =
      FileExplorerController();

  // 翻译相关状态
  String? _translatedTitle; // 翻译后的标题
  bool _showTranslation = false; // 是否显示翻译
  bool _isTranslating = false; // 是否正在翻译

  Future<void> _restoreMiniPlayerAfterModalExit(VoidCallback clearFlag) async {
    // A pushed route's Future completes when pop starts, before its reverse
    // transition leaves the overlay. Keep native glass suppressed until then.
    await Future<void>.delayed(kThemeAnimationDuration);
    if (mounted) {
      setState(clearFlag);
    } else {
      clearFlag();
    }
  }

  @override
  void initState() {
    super.initState();
    // 初始化收藏状态（从传入的work中获取）
    _currentProgress = widget.work.progress;
    _currentRating = widget.work.userRating;
    _loadWorkDetail();
    // Hero 动画结束后开始预加载高清图
    Future.delayed(const Duration(milliseconds: 400), () {
      if (mounted) {
        _preloadHDImage();
      }
    });
  }

  // 预加载高清图片，完全加载后再切换
  Future<void> _preloadHDImage() async {
    final authState = ref.read(authProvider);
    final host = authState.host ?? '';
    final token = authState.token ?? '';

    if (host.isEmpty) return;

    final imageUrl = widget.work.getCoverImageUrl(host, token: token);
    final imageProvider = NetworkImage(imageUrl);

    try {
      // 预加载图片到内存
      await precacheImage(imageProvider, context);
      // 图片完全加载后才切换显示
      if (mounted) {
        setState(() {
          _hdImageProvider = imageProvider;
          _showHDImage = true;
        });
      }
    } catch (e) {
      // 预加载失败，保持使用缓存图片
      debugPrint('HD image preload failed: $e');
    }
  }

  // 翻译标题
  Future<void> _translateTitle() async {
    if (_isTranslating) return;

    final work = _detailedWork ?? widget.work;

    // 如果已有翻译，直接切换显示
    if (_translatedTitle != null) {
      setState(() {
        _showTranslation = !_showTranslation;
      });
      return;
    }

    setState(() {
      _isTranslating = true;
    });

    try {
      final translationService = TranslationService();
      final translated =
          await translationService.translate(work.title, sourceLang: 'ja');

      if (mounted) {
        setState(() {
          _translatedTitle = translated;
          _showTranslation = true;
          _isTranslating = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isTranslating = false;
        });

        SnackBarUtil.showError(
          context,
          S.of(context).translationFailed(e.toString()),
          duration: const Duration(seconds: 2),
        );
      }
    }
  }

  // 复制文本到剪贴板并显示提示
  Future<void> _copyToClipboard(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      SnackBarUtil.showSuccess(
        context,
        S.of(context).copiedToClipboard(label, text),
        duration: const Duration(seconds: 2),
      );
    }
  }

  // 显示标签投票信息
  void _showTagInfo(Tag tag) {
    showDialog(
      context: context,
      builder: (context) => TagVoteDialog(
        tag: tag,
        workId: widget.work.id,
        onVoteChanged: (updatedTag) {
          // 投票成功后更新本地状态
          if (mounted) {
            setState(() {
              // 更新 _detailedWork 中的 tag
              if (_detailedWork != null && _detailedWork!.tags != null) {
                final tagIndex = _detailedWork!.tags!
                    .indexWhere((t) => t.id == updatedTag.id);
                if (tagIndex != -1) {
                  final updatedTags = List<Tag>.from(_detailedWork!.tags!);
                  updatedTags[tagIndex] = updatedTag;
                  _detailedWork = _detailedWork!.copyWith(tags: updatedTags);
                }
              }
            });
          }
        },
        onCopyTag: () => _copyToClipboard(tag.name, S.of(context).tagLabel),
      ),
    );
  }

  // 显示添加标签对话框
  void _showAddTagDialog() {
    showDialog(
      context: context,
      builder: (context) => AddTagDialog(
        workId: widget.work.id,
        existingTags: _detailedWork?.tags ?? widget.work.tags ?? [],
        onTagsAdded: () {
          // 添加成功后刷新作品详情
          _loadWorkDetail();
        },
      ),
    );
  }

  // 在外部浏览器打开原始链接
  Future<void> _openSourceUrl(String url) async {
    try {
      final uri = Uri.parse(url);
      // 直接尝试在外部浏览器打开，不依赖 canLaunchUrl 检查
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );

      if (!launched && mounted) {
        // 如果外部应用模式失败，尝试平台默认方式
        final fallbackLaunched = await launchUrl(
          uri,
          mode: LaunchMode.platformDefault,
        );

        if (!fallbackLaunched && mounted) {
          SnackBarUtil.showWarning(
            context,
            S.of(context).cannotOpenLink,
            duration: const Duration(seconds: 2),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        SnackBarUtil.showError(
          context,
          S.of(context).openLinkFailed(e.toString()),
          duration: const Duration(seconds: 2),
        );
      }
    }
  }

  // 显示文件选择对话框
  Future<void> _showFileSelectionDialog() async {
    // 防抖: 避免 iOS 上快速双击导致同一路由被重复创建又立即被关闭
    if (_isOpeningFileSelection) return;
    setState(() => _isOpeningFileSelection = true);

    final preparedWorkFuture = _prepareWorkForFileSelection();

    try {
      await showResponsiveBottomSheet<void>(
        context: context,
        maxHeight: MediaQuery.of(context).size.height * 0.9,
        builder: (dialogContext) {
          return FutureBuilder<Work>(
            future: preparedWorkFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 16),
                        Text(S.of(context).loadingFileList),
                      ],
                    ),
                  ),
                );
              }

              if (snapshot.hasError) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    BottomSheetHeader(
                      title: S.of(context).loadFailed,
                    ),
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(S
                          .of(context)
                          .loadFileListFailed(snapshot.error.toString())),
                    ),
                  ],
                );
              }

              final work = snapshot.data!;
              return FileSelectionDialog(work: work);
            },
          );
        },
      );
    } finally {
      await _restoreMiniPlayerAfterModalExit(
        () => _isOpeningFileSelection = false,
      );
    }
  }

  bool _openingWorkSubtitleAction = false;

  Future<void> _openWorkSubtitleAction(
    Work work, {
    required bool polish,
  }) async {
    if (_openingWorkSubtitleAction) return;
    setState(() => _openingWorkSubtitleAction = true);
    final downloads = DownloadService.instance;
    final formats = ref.read(audioFormatPreferenceProvider).priority;
    try {
      if (polish) {
        final directory = (await downloads.getWorkDirectory(work.id)).path;
        if (!mounted) return;
        await SubtitlePolishDialog.showForWork(
          context,
          workId: work.id,
          workTitle: work.title,
          localDirectory: directory,
        );
        return;
      }

      final resolver = WorkAudioCollector.downloadResolver(
        resolveDownloadedPath: downloads.getDownloadedFilePath,
        downloadRootPath: () async =>
            (await downloads.getDownloadDirectory()).path,
      );
      final auth = ref.read(authProvider);
      final tree = await ref
          .read(kikoeruApiServiceProvider)
          .getWorkTracks(work.id);
      final downloaded = await DownloadedFileStateScanner(
        resolveDownloadedPath: resolver.resolveDownloadedPath,
        downloadRootPath: resolver.downloadRootPath,
      ).scan(workId: work.id, fileTree: tree);
      final items = await WorkAudioCollector.collectFromOnlineWork(
        work: work,
        tree: tree,
        auth: auth,
        urlResolver: resolver,
        downloadedFiles: downloaded.downloadedFiles,
        fileRelativePaths: downloaded.fileRelativePaths,
      );
      final workDirectory = (await downloads.getWorkDirectory(work.id)).path;
      if (!mounted) return;
      if (items.isEmpty) {
        SnackBarUtil.showError(context, '没有找到可听写的音轨。');
        return;
      }
      final mainFolder = FileTreeUtils.identifyMainFolder(tree, formats)?.path;
      await WholeWorkAsrSheet.show(
        context,
        work: work,
        items: items,
        currentFolderPath: items.any((item) => item.folderPath == mainFolder)
            ? mainFolder ?? ''
            : '',
        localDirectory: workDirectory,
        fileTree: tree,
      );
    } catch (_) {
      if (mounted) SnackBarUtil.showError(context, '无法读取作品文件。');
    } finally {
      await _restoreMiniPlayerAfterModalExit(
        () => _openingWorkSubtitleAction = false,
      );
    }
  }

  Future<Work> _prepareWorkForFileSelection() async {
    final apiService = ref.read(kikoeruApiServiceProvider);
    final files = await apiService.getWorkTracks(widget.work.id);
    final authState = ref.read(authProvider);
    final trackFileBuilder = WorkTrackFileBuilder(
      host: authState.host ?? '',
      token: authState.token ?? '',
    );
    final baseWork = _detailedWork ?? widget.work;
    return trackFileBuilder.withTracks(work: baseWork, files: files);
  }

  Future<void> _loadWorkDetail() async {
    try {
      setState(() {
        _errorMessage = null;
      });

      final apiService = ref.read(kikoeruApiServiceProvider);
      final response = await apiService.getWork(widget.work.id);
      final detailedWork = Work.fromJson(response);

      if (mounted) {
        setState(() {
          _detailedWork = detailedWork;
          // 更新收藏状态（从API响应中获取最新状态）
          _currentProgress = detailedWork.progress;
          _currentRating = detailedWork.userRating;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = S.of(context).loadFailedWithError(e.toString());
        });
      }
    }
  }

  // 下拉刷新：强制从网络获取最新数据
  Future<void> _refreshWorkDetail() async {
    try {
      setState(() {
        _errorMessage = null;
      });

      final apiService = ref.read(kikoeruApiServiceProvider);

      // 元数据和文件树都必须绕过缓存，并等待两者完成后再报告刷新成功。
      final refreshResults = await Future.wait<dynamic>([
        apiService.getWork(widget.work.id, forceRefresh: true),
        _fileExplorerController.refresh(forceRefresh: true),
      ]);
      final response = refreshResults.first as Map<String, dynamic>;
      final detailedWork = Work.fromJson(response);

      if (mounted) {
        setState(() {
          _detailedWork = detailedWork;
          _currentProgress = detailedWork.progress;
          _currentRating = detailedWork.userRating;
        });

        // 显示刷新成功提示
        SnackBarUtil.showSuccess(
          context,
          S.of(context).refreshComplete,
          duration: const Duration(seconds: 1),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = S.of(context).refreshFailed(e.toString());
        });

        SnackBarUtil.showError(
          context,
          S.of(context).refreshFailed(e.toString()),
          duration: const Duration(seconds: 2),
        );
      }
    }
  }

  // 显示收藏状态选择对话框
  Future<void> _showProgressDialog() async {
    if (_isOpeningProgressDialog) return; // 防抖避免 iOS 双击导致立即关闭
    setState(() => _isOpeningProgressDialog = true);

    final manager = WorkBookmarkManager(ref: ref, context: context);

    try {
      await manager.showMarkDialog(
        workId: widget.work.id,
        currentProgress: _currentProgress,
        currentRating: _currentRating,
        workTitle: widget.work.title,
        onChanged: (newProgress, newRating) {
          // 更新本地状态
          if (mounted) {
            setState(() {
              _currentProgress = newProgress;
              _currentRating = newRating;
              _isUpdatingProgress = false;
            });
          }
        },
      );
    } finally {
      await _restoreMiniPlayerAfterModalExit(
        () => _isOpeningProgressDialog = false,
      );
    }
  }

  // 显示评分详情弹窗
  Future<void> _showRatingDetailDialog(Work work) async {
    if (work.rateCountDetail == null || work.rateCountDetail!.isEmpty) return;
    if (work.rateAverage == null || work.rateCount == null) return;

    await showDialog(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: Colors.transparent,
        child: RatingDetailPopup(
          ratingDetails: work.rateCountDetail!,
          averageRating: work.rateAverage!,
          totalCount: work.rateCount!,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final brightness = Theme.of(context).brightness;
    final systemOverlayStyle = transparentSystemBarsForBrightness(brightness);
    final work = _detailedWork ?? widget.work;

    return GlobalAudioPlayerWrapper(
      suppressLiquidGlassMiniPlayer:
          _isOpeningFileSelection ||
          _isOpeningProgressDialog ||
          _openingWorkSubtitleAction,
      child: Scaffold(
        backgroundColor: p.bg,
        floatingActionButton: const DownloadFab(),
        appBar: ScrollableAppBar(
          systemOverlayStyle: systemOverlayStyle,
          title: GestureDetector(
            onLongPress: () => _copyToClipboard(
                widget.work.displayId, S.of(context).workIdLabel),
            child: Text(
              '作品详情',
              style: TextStyle(
                color: p.text,
                fontWeight: FontWeight.w700,
                fontSize: 17,
              ),
            ),
          ),
          backgroundColor: p.bg,
          elevation: 0,
          actions: [
            WorkProgressActionButton(
              progress: _currentProgress,
              isLoading: _isUpdatingProgress,
              onPressed: _showProgressDialog,
            ),
            PopupMenuButton<String>(
              icon: Icon(Icons.more_vert, color: p.muted),
              onSelected: (value) {
                if (value == 'work_asr' || value == 'work_polish') {
                  _openWorkSubtitleAction(work, polish: value == 'work_polish');
                } else if (value == 'private_note') {
                  WorkNotesSheet.show(
                    context,
                    workId: work.id,
                    workTitle: work.title,
                  );
                } else if (value == 'copy_id') {
                  _copyToClipboard(
                    widget.work.displayId,
                    S.of(context).workIdLabel,
                  );
                } else if (value == 'source' && work.sourceUrl != null) {
                  _openSourceUrl(work.sourceUrl!);
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'work_asr',
                  child: StudioMenuRow(
                    icon: Icons.graphic_eq_rounded,
                    label: '整部作品听写',
                  ),
                ),
                const PopupMenuItem(
                  value: 'work_polish',
                  child: StudioMenuRow(
                    icon: Icons.auto_awesome_rounded,
                    label: '整部作品 AI 汉化',
                  ),
                ),
                const PopupMenuItem(
                  value: 'private_note',
                  child: StudioMenuRow(
                    icon: Icons.edit_note_rounded,
                    label: '私密笔记与时间戳',
                  ),
                ),
                PopupMenuItem(
                  value: 'copy_id',
                  child: StudioMenuRow(
                    icon: Icons.copy_rounded,
                    label: '复制 ${widget.work.displayId}',
                  ),
                ),
                if (work.sourceUrl != null)
                  const PopupMenuItem(
                    value: 'source',
                    child: StudioMenuRow(
                      icon: Icons.open_in_new_rounded,
                      label: '打开原始链接',
                    ),
                  ),
              ],
            ),
          ],
        ),
        body: _buildFlatBody(p),
      ),
    );
  }

  Widget _buildFlatBody(KikoNextPalette p) {
    final authState = ref.watch(authProvider);
    final host = authState.host ?? '';
    final token = authState.token ?? '';
    final work = _detailedWork ?? widget.work;
    final coverUrl = work.getCoverImageUrl(host, token: token);
    final effectiveHeroTag = widget.heroTag ?? 'work_cover_${widget.work.id}';
    final displaySettings = ref.watch(workDetailDisplayProvider);

    return RefreshIndicator(
      onRefresh: _refreshWorkDetail,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
        children: [
          // Top compact header (Screenshot 3)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ImageGalleryScreen(
                        images: [
                          {'url': coverUrl, 'title': work.title, 'hash': ''},
                        ],
                        initialIndex: 0,
                      ),
                    ),
                  );
                },
                child: Hero(
                  tag: effectiveHeroTag,
                  child: Container(
                    width: 112,
                    height: 112,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: p.border, width: 1),
                      color: p.surface,
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: PrivacyBlurCover(
                      key: ValueKey(widget.work.id),
                      ageRating: widget.work.age,
                      allowTapReveal: true,
                      borderRadius: BorderRadius.circular(14),
                      child: _showHDImage && _hdImageProvider != null
                          ? Image(
                              image: _hdImageProvider!,
                              fit: BoxFit.cover,
                            )
                          : CachedNetworkImage(
                              imageUrl: coverUrl,
                              cacheKey: 'work_cover_${widget.work.id}',
                              fit: BoxFit.cover,
                              placeholder: (_, __) => _buildCoverPlaceholder(),
                              errorWidget: (_, __, ___) =>
                                  _buildCoverPlaceholder(),
                            ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      onLongPress: () => _copyToClipboard(
                          work.title, S.of(context).titleLabel),
                      child: Text(
                        _showTranslation && _translatedTitle != null
                            ? _translatedTitle!
                            : work.title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.text,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          height: 1.3,
                        ),
                      ),
                    ),
                    if (displaySettings.showRating &&
                        work.rateAverage != null &&
                        (work.rateAverage! > 0 ||
                            (work.rateCount ?? 0) > 0)) ...[
                      const SizedBox(height: 6),
                      GestureDetector(
                        onTap: () => _showRatingDetailDialog(work),
                        child: Row(
                          children: [
                            for (var i = 0; i < 5; i++)
                              Icon(
                                i < work.rateAverage!.round()
                                    ? Icons.star
                                    : Icons.star_border,
                                size: 16,
                                color: p.orange,
                              ),
                            const SizedBox(width: 6),
                            Text(
                              work.rateAverage!.toStringAsFixed(1),
                              style: TextStyle(
                                color: p.muted,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        FlatBadgePill(
                          label: work.displayId,
                          color: p.surface2,
                          textColor: p.muted,
                        ),
                        if (displaySettings.showAgeRating &&
                            AgeRatingFormatter.hasValue(work.age))
                          AgeRatingChip(age: work.age, compact: true),
                        if (displaySettings.showReleaseDate &&
                            work.release != null &&
                            work.release!.isNotEmpty)
                          FlatBadgePill(
                            label: work.release!,
                            color: p.surface2,
                            textColor: p.muted,
                          ),
                        if (work.name != null && work.name!.isNotEmpty)
                          CircleChip(
                            circleId: work.circleId ?? 0,
                            circleName: work.name!,
                            fontSize: 11,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            borderRadius: 6,
                          ),
                        if (work.vas != null)
                          for (final va in work.vas!.take(3))
                            VaChip(
                              va: va,
                              fontSize: 11,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              borderRadius: 6,
                            ),
                      ],
                    ),
                    if (displaySettings.showDuration &&
                        work.duration != null &&
                        work.duration! > 0) ...[
                      const SizedBox(height: 6),
                      Text(
                        '时长 ${formatDuration(Duration(seconds: work.duration!))}',
                        style: TextStyle(color: p.dim, fontSize: 11.5),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),
          WorkDetailErrorBanner(
            message: _errorMessage,
            onRetry: _loadWorkDetail,
          ),
          Consumer(
            builder: (context, ref, _) {
              final note = ref.watch(workNotesProvider)[work.id];
              final hasNote = note != null && !note.isEmpty;
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => WorkNotesSheet.show(
                    context,
                    workId: work.id,
                    workTitle: work.title,
                  ),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: hasNote
                          ? p.accent.withValues(alpha: 0.10)
                          : p.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: hasNote
                            ? p.accent.withValues(alpha: 0.35)
                            : p.border,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.edit_note_rounded,
                          size: 18,
                          color: hasNote ? p.accent : p.muted,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            hasNote
                                ? [
                                    if (note.tags.isNotEmpty)
                                      note.tags.map((t) => '#$t').join(' '),
                                    if (note.memo.isNotEmpty) note.memo,
                                    if (note.bookmarks.isNotEmpty)
                                      '${note.bookmarks.length} 个时间戳',
                                  ].join(' · ')
                                : '添加本机私密笔记 / 高能时间戳',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: hasNote ? p.text : p.muted,
                              fontSize: 12.5,
                              fontWeight: hasNote
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: p.dim,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),

          // Horizontal Primary Action Ribbon (original KikoNext Studio style)
          Row(
            children: [
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor:
                        _currentProgress != null ? p.surface2 : p.accent,
                    foregroundColor:
                        _currentProgress != null ? p.text : Colors.white,
                    elevation: 0,
                    minimumSize: const Size.fromHeight(44),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: BorderSide(
                        color: _currentProgress != null ? p.border : p.accent,
                      ),
                    ),
                  ),
                  onPressed: _showProgressDialog,
                  icon: Icon(
                    _currentProgress != null
                        ? Icons.bookmark_added
                        : Icons.bookmark_add_outlined,
                    size: 18,
                    color: _currentProgress != null ? p.accent : Colors.white,
                  ),
                  label: Text(
                    _currentProgress != null ? '已标记收听' : '收藏',
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _ribbonIconButton(
                p,
                tooltip: _isTranslating ? '翻译中...' : '翻译标题',
                icon: Icons.translate,
                active: _showTranslation,
                onTap: _translateTitle,
              ),
              const SizedBox(width: 8),
              _ribbonIconButton(
                p,
                tooltip: '添加至歌单',
                icon: Icons.playlist_add,
                onTap: () => AddToPlaylistDialog.show(
                  context: context,
                  workId: work.id,
                  workTitle: work.title,
                ),
              ),
              const SizedBox(width: 8),
              _ribbonIconButton(
                p,
                tooltip: '下载选中项目',
                icon: Icons.download_outlined,
                onTap: _showFileSelectionDialog,
              ),
            ],
          ),
          const SizedBox(height: 16),

          WorkTagChipsSection(
            tags: work.tags,
            onTagLongPress: _showTagInfo,
            onTagSecondaryTap: _showTagInfo,
            onAddTag: _showAddTagDialog,
          ),

          OtherLanguageEditionsSection(
            editions: work.otherLanguageEditions,
            onEditionSelected: (edition) {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => WorkDetailScreen(
                    work: Work(id: edition.id, title: edition.title),
                  ),
                ),
              );
            },
          ),

          Text(
            '曲目',
            style: TextStyle(
              color: p.muted,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          FlatSectionCard(
            radius: 16,
            padding: const EdgeInsets.all(10),
            child: FileExplorerWidget(
              work: work,
              controller: _fileExplorerController,
            ),
          ),

          const SizedBox(height: 16),
          RecommendationSection(work: work),
        ],
      ),
    );
  }

  Widget _ribbonIconButton(
    KikoNextPalette p, {
    required String tooltip,
    required IconData icon,
    required VoidCallback onTap,
    bool active = false,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: active ? p.accent.withValues(alpha: 0.12) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),

          ),
          child: Icon(
            icon,
            size: 19,
            color: active ? p.accent : p.text,
          ),
        ),
      ),
    );
  }

  Widget _buildCoverPlaceholder() {
    final initialCover = widget.initialCoverImageProvider;
    if (initialCover != null) {
      return Image(
        image: initialCover,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (context, error, stackTrace) =>
            _buildMissingCoverPlaceholder(),
      );
    }
    return _buildMissingCoverPlaceholder();
  }

  Widget _buildMissingCoverPlaceholder() {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      height: 300,
      color: colorScheme.surfaceContainerHighest,
      child: Icon(
        Icons.image_not_supported,
        size: 64,
        color: colorScheme.onSurfaceVariant,
      ),
    );
  }
}
