import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../models/llm_api_protocol.dart';
import '../models/lyric/lyric_line.dart';
import '../models/lyric/lyric_parser.dart';
import '../providers/local_translate_provider.dart';
import '../providers/lyric_provider.dart';
import '../screens/llm_settings_screen.dart';
import '../screens/local_translate_screen.dart';
import '../services/script_attachment.dart';
import '../services/subtitle_library_service.dart';
import '../services/subtitle_polish_service.dart';
import '../services/work_audio_collector.dart';
import '../utils/encoding_utils.dart';
import '../utils/kiko_next_palette.dart';
import '../utils/local_file_url.dart';
import '../utils/snackbar_util.dart';
import 'compact_ai_controls.dart';
import 'script_picker_section.dart';

class SubtitlePolishDialog extends ConsumerStatefulWidget {
  const SubtitlePolishDialog({
    super.key,
    this.localFilePath,
    this.initialLines,
    this.titleHint,
    this.workId,
    this.workTitle,
    this.localDirectory,
    this.fileTree,
    this.preloadedTracks,
    this.service,
  });

  final String? localFilePath;
  final List<LyricLine>? initialLines;
  final String? titleHint;
  final int? workId;
  final String? workTitle;
  final String? localDirectory;
  final List<dynamic>? fileTree;
  final List<SubtitlePolishTrackInput>? preloadedTracks;
  final SubtitlePolishService? service;

  static Future<void> show(
    BuildContext context, {
    String? localFilePath,
    List<LyricLine>? initialLines,
    String? titleHint,
    int? workId,
    String? workTitle,
    String? localDirectory,
    List<dynamic>? fileTree,
    List<SubtitlePolishTrackInput>? preloadedTracks,
  }) {
    final p = context.kikoPalette;
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.surface,
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      clipBehavior: Clip.antiAlias,
      useSafeArea: true,
      isScrollControlled: true,
      enableDrag: false,
      builder: (_) => SubtitlePolishDialog(
        localFilePath: localFilePath,
        initialLines: initialLines,
        titleHint: titleHint,
        workId: workId,
        workTitle: workTitle,
        localDirectory: localDirectory,
        fileTree: fileTree,
        preloadedTracks: preloadedTracks,
      ),
    );
  }

  static Future<void> showForWork(
    BuildContext context, {
    required int workId,
    String? workTitle,
    List<SubtitlePolishTrackInput>? preloadedTracks,
    String? localDirectory,
    List<dynamic>? fileTree,
  }) async {
    try {
      final tracks =
          preloadedTracks ??
          await _discoverTracks(workId: workId, directory: localDirectory);
      if (!context.mounted) return;
      if (tracks.isEmpty) {
        SnackBarUtil.showError(context, '没有可用的本地字幕，请先下载字幕或完成听写。');
        return;
      }
      await show(
        context,
        workId: workId,
        workTitle: workTitle,
        localDirectory: localDirectory,
        fileTree: fileTree,
        preloadedTracks: tracks,
      );
    } catch (_) {
      if (context.mounted) SnackBarUtil.showError(context, '无法读取作品的本地字幕。');
    }
  }

  static Future<List<SubtitlePolishTrackInput>> loadTracksInDirectory(
    String directory,
  ) => _discoverTracks(directory: directory);

  static Future<List<SubtitlePolishTrackInput>> _discoverTracks({
    int? workId,
    String? directory,
    String? siblingPath,
  }) async {
    final files = <String>{};
    if (workId != null && workId > 0) {
      try {
        files.addAll(await WorkAudioCollector.librarySubtitlesForWork(workId));
      } catch (_) {
        // A local directory can still provide tracks if the library is unavailable.
      }
    }
    if (directory != null) {
      files.addAll(await WorkAudioCollector.subtitleFilesIn(directory));
    }
    if (siblingPath != null) {
      files.addAll(
        await WorkAudioCollector.subtitleFilesIn(
          path.dirname(siblingPath),
          recursive: false,
        ),
      );
    }
    final tracks = <SubtitlePolishTrackInput>[];
    for (final file in files.map(path.normalize).toSet()) {
      try {
        final lines = LyricParser.parse(
          await EncodingUtils.readFileAsString(File(file)),
        );
        if (lines.isEmpty) continue;
        final title = directory == null
            ? path.basename(file)
            : path.relative(file, from: directory);
        tracks.add(
          SubtitlePolishTrackInput(
            trackId: file,
            trackTitle: title,
            filePath: file,
            lines: lines,
          ),
        );
      } catch (_) {
        // An unreadable subtitle should not hide other tracks.
      }
    }
    return tracks;
  }

  @override
  ConsumerState<SubtitlePolishDialog> createState() =>
      _SubtitlePolishDialogState();
}

class _SubtitlePolishDialogState extends ConsumerState<SubtitlePolishDialog> {
  late final SubtitlePolishService _service;
  late final TextEditingController _hint;
  SubtitlePolishConfigStatus? _config;
  bool _loadingConfig = true;
  List<LyricLine>? _lines;
  String? _sourceError;
  String? _polishError;
  SubtitlePolishMode _mode = SubtitlePolishMode.polishJa;
  SubtitlePolishEngine _engine = SubtitlePolishEngine.cloudLlm;
  bool _engineSeeded = false;
  SubtitlePolishScope _scope = SubtitlePolishScope.chunked;
  LLMThinkingEffort? _effort;
  ScriptAttachment? _script;
  List<SubtitlePolishTrackInput> _tracks = const [];
  final _selected = <String>{};
  bool _loadingTracks = false;
  bool get _workEntry =>
      widget.preloadedTracks != null &&
      widget.localFilePath == null &&
      widget.initialLines == null;
  bool get _useTrackSelection =>
      _workEntry || _scope == SubtitlePolishScope.wholeWork;

  bool _running = false;
  int _done = 0;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? SubtitlePolishService();
    final title = (widget.titleHint ?? widget.workTitle)?.trim() ?? '';
    _hint = TextEditingController(text: title.length <= 80 ? title : null);
    _loadConfig();
    if (!_workEntry) _loadSource();
    if (widget.preloadedTracks case final tracks?) {
      _setTracks(tracks);
      if (_workEntry && _tracks.isNotEmpty) {
        _scope = SubtitlePolishScope.wholeWork;
        _mode = SubtitlePolishMode.naturalZh;
      }
    } else if (widget.workId != null || widget.localFilePath != null) {
      _loadTracks();
    }
  }

  @override
  void dispose() {
    _hint.dispose();
    super.dispose();
  }

  Future<void> _loadConfig() async {
    SubtitlePolishConfigStatus? config;
    try {
      config = await _service.loadConfigStatus();
    } catch (_) {
      // The settings entry remains available when preferences cannot be read.
    }
    await ref.read(localTranslateProvider.notifier).refreshAll();
    if (!mounted) return;
    final localInstalled = ref.read(localTranslateProvider).status.installed;
    setState(() {
      _config = config;
      _loadingConfig = false;
      if (!_engineSeeded) {
        _engineSeeded = true;
        if (localInstalled && config?.hasApiKey != true) {
          _engine = SubtitlePolishEngine.localPlamo;
          if (_mode == SubtitlePolishMode.polishJa) {
            _mode = SubtitlePolishMode.bilingualZh;
          }
        }
      }
    });
  }

  Future<void> _loadSource() async {
    if (widget.initialLines case final lines?) {
      _lines = List.of(lines);
      return;
    }
    final path = widget.localFilePath;
    if (path == null) {
      _lines = List.of(ref.read(lyricControllerProvider).lyrics);
      return;
    }

    List<LyricLine> lines = const [];
    String? error;
    try {
      final content = await File(path).readAsString();
      if (content.trim().isNotEmpty) lines = LyricParser.parse(content);
    } on FormatException {
      error = '无法解析本地字幕';
    } catch (_) {
      error = '无法读取本地字幕';
    }
    if (!mounted) return;
    setState(() {
      _lines = lines;
      _sourceError = error;
    });
  }

  void _setTracks(List<SubtitlePolishTrackInput> tracks) {
    final seen = <String>{};
    _tracks = tracks.where((track) => seen.add(track.filePath)).toList();
    _selected.addAll(_tracks.map((track) => track.filePath));
  }

  Future<void> _loadTracks() async {
    _loadingTracks = true;
    try {
      final tracks = await SubtitlePolishDialog._discoverTracks(
        workId: widget.workId,
        siblingPath: widget.localFilePath,
      );
      if (mounted) setState(() => _setTracks(tracks));
    } catch (_) {
      // Single-track polishing is still available.
    } finally {
      if (mounted) setState(() => _loadingTracks = false);
    }
  }

  Future<void> _openSettings() async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => const LLMSettingsScreen()));
    if (!mounted) return;
    setState(() => _loadingConfig = true);
    await _loadConfig();
  }

  Future<void> _openLocalPlamoSettings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const LocalTranslateScreen()),
    );
    if (!mounted) return;
    await ref.read(localTranslateProvider.notifier).refreshAll();
    if (mounted) setState(() {});
  }

  void _progress(int done, int total) {
    if (!mounted) return;
    setState(() {
      _done = done;
      _total = total;
    });
  }

  Future<void> _refreshModifiedFiles(Set<String> paths) async {
    if (paths.isEmpty) return;
    try {
      final library =
          await SubtitleLibraryService.getSubtitleLibraryDirectory();
      for (final folder in paths.map(path.dirname).toSet()) {
        if (path.equals(library.path, folder) ||
            path.isWithin(library.path, folder)) {
          await SubtitleLibraryService.refreshDirectoryCache(folder);
        }
      }
    } catch (_) {
      // Saved subtitle files remain usable if the library index is unavailable.
    }
  }

  bool _matchesLocalLyric(String? lyricUrl, String file) {
    final local = LocalFileUrl.pathFromUrlOrPath(lyricUrl);
    return local != null && path.equals(local, file);
  }

  Future<void> _polish() async {
    final lines = _lines;
    final selected = _tracks
        .where((track) => _selected.contains(track.filePath))
        .toList();
    if (_running ||
        (_useTrackSelection
            ? selected.isEmpty
            : lines == null || lines.isEmpty)) {
      return;
    }

    FocusScope.of(context).unfocus();
    final previous = ref.read(lyricControllerProvider);
    setState(() {
      _running = true;
      _done = 0;
      _total = 0;
      _polishError = null;
    });

    try {
      final hint = _hint.text.trim();
      final results = <SubtitlePolishTrackResult>[];
      if (_useTrackSelection &&
          (_scope == SubtitlePolishScope.wholeWork || selected.length > 1)) {
        final result = await _service.polishWorkTracks(
          tracks: selected,
          mode: _mode,
          scope: _scope,
          engine: _engine,
          contextHint: hint,
          script: _script,
          thinkingEffortOverride: _effort,
          onProgress: (done, total, _) => _progress(done, total),
        );
        results.addAll(result.trackResults);
      } else {
        final track = _useTrackSelection ? selected.single : null;
        final result = await _service.polishLines(
          lines: track?.lines ?? lines!,
          mode: _mode,
          engine: _engine,
          scope: _scope,
          contextHint: hint,
          script: _script,
          thinkingEffortOverride: _effort,
          targetFilePath: track?.filePath ?? widget.localFilePath,
          onProgress: _progress,
        );
        results.add(
          SubtitlePolishTrackResult(
            trackId: track?.trackId ?? '',
            trackTitle: track?.trackTitle ?? '',
            polishedLines: result.polishedLines,
            savedPath: result.savedPath,
            backupPath: result.backupPath,
          ),
        );
      }
      unawaited(
        _refreshModifiedFiles({
          for (final result in results)
            if (result.savedPath case final file?) file,
        }),
      );
      if (!mounted) return;

      final current = ref.read(lyricControllerProvider);
      final unchanged =
          identical(previous.lyrics, current.lyrics) &&
          previous.lyricUrl == current.lyricUrl;
      for (final result in results) {
        final savedPath = result.savedPath;
        final playingFileUpdated =
            savedPath != null &&
            _matchesLocalLyric(current.lyricUrl, savedPath);
        if (!_useTrackSelection &&
            unchanged &&
            (playingFileUpdated ||
                savedPath == null ||
                current.lyricUrl == null)) {
          ref
              .read(lyricControllerProvider.notifier)
              .applyPolishedLyrics(
                result.polishedLines,
                savedFilePath: savedPath == null
                    ? null
                    : LocalFileUrl.fromPath(savedPath),
              );
        } else if (playingFileUpdated) {
          await ref
              .read(lyricControllerProvider.notifier)
              .loadLyricFromLocalFile(savedPath);
          break;
        }
      }
      if (!mounted) return;
      SnackBarUtil.showSuccess(
        context,
        results.any((result) => result.backupPath != null)
            ? '字幕润色完成，已备份原文件'
            : '字幕润色完成',
      );
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      final unsupportedBinary =
          error is DioException &&
          error.response?.statusCode == 400 &&
          _script?.hasBinaryBytes == true;
      setState(() {
        _running = false;
        _polishError = _engine == SubtitlePolishEngine.localPlamo
            ? '本地 PLaMo 3 离线翻译失败，请检查模型文件或重试。'
            : unsupportedBinary
            ? '当前 LLM 接口不支持直接上传原文件 (${_script!.fileName})，请换用支持文件上传的接口/模型或转为文本后重试。'
            : '字幕润色失败，请检查 LLM 配置和字幕文件后重试。';
      });
    }
  }

  Widget _scopeControls(KikoNextPalette p) {
    const labels = {
      SubtitlePolishScope.chunked: '分段 (25句)',
      SubtitlePolishScope.wholeTrack: '整轨一次',
      SubtitlePolishScope.wholeWork: '整部作品合并',
    };
    final availableScopes = [
      for (final scope in SubtitlePolishScope.values)
        if (scope != SubtitlePolishScope.wholeWork || _tracks.isNotEmpty) scope,
    ];
    final effectiveScope = availableScopes.contains(_scope)
        ? _scope
        : availableScopes.first;
    final selectedEffort =
        _effort ?? _config?.thinkingEffort ?? LLMThinkingEffort.auto;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '润色范围',
                style: TextStyle(
                  color: p.text,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.border),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<SubtitlePolishScope>(
                  value: effectiveScope,
                  isDense: true,
                  dropdownColor: p.surface,
                  borderRadius: BorderRadius.circular(10),
                  icon: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: p.muted,
                  ),
                  style: TextStyle(
                    color: p.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                  items: [
                    for (final scope in availableScopes)
                      DropdownMenuItem<SubtitlePolishScope>(
                        value: scope,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(labels[scope]!),
                        ),
                      ),
                  ],
                  onChanged: _running
                      ? null
                      : (next) {
                          if (next != null) setState(() => _scope = next);
                        },
                ),
              ),
            ),
          ],
        ),
        if (_loadingTracks)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '正在查找同作品的本地字幕…',
              style: TextStyle(color: p.muted, fontSize: 12),
            ),
          ),
        if (_useTrackSelection) ...[
          Row(
            children: [
              Text(
                '已选 ${_selected.length}/${_tracks.length} 轨',
                style: TextStyle(color: p.muted, fontSize: 12),
              ),
              const Spacer(),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: _running
                    ? null
                    : () => setState(() {
                        _selected.addAll(
                          _tracks.map((track) => track.filePath),
                        );
                      }),
                child: const Text('全选'),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: _running ? null : () => setState(_selected.clear),
                child: const Text('清空'),
              ),
            ],
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 160),
            child: ListView.builder(
              shrinkWrap: true,
              primary: false,
              itemCount: _tracks.length,
              itemBuilder: (context, index) {
                final track = _tracks[index];
                final selected = _selected.contains(track.filePath);
                return CheckboxListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  contentPadding: EdgeInsets.zero,
                  title: Tooltip(
                    message: track.filePath,
                    child: Text(
                      track.trackTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  value: selected,
                  onChanged: _running
                      ? null
                      : (_) => setState(() {
                          if (selected) {
                            _selected.remove(track.filePath);
                          } else {
                            _selected.add(track.filePath);
                          }
                        }),
                );
              },
            ),
          ),
        ],
        const SizedBox(height: 10),
        ThinkingEffortSlider(
          value: selectedEffort,
          enabled: !_running,
          onChanged: (effort) => setState(() => _effort = effort),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final config = _config;
    final localStatus = ref.watch(localTranslateProvider).status;
    final isLocalPlamo = _engine == SubtitlePolishEngine.localPlamo;
    final engineReady = isLocalPlamo
        ? localStatus.installed
        : config?.hasApiKey == true;
    final hasLines = _lines?.isNotEmpty ?? false;
    final titleHint = (widget.titleHint ?? widget.workTitle)?.trim() ?? '';
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
    );

    return PopScope(
      canPop: !_running,
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 180),
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.9,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: p.border)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'AI 字幕润色',
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            ),
                            IconButton(
                              onPressed: _running
                                  ? null
                                  : () => Navigator.pop(context),
                              tooltip: '关闭',
                              icon: Icon(Icons.close, color: p.muted),
                            ),
                          ],
                        ),
                        CompactSegmentRow<SubtitlePolishEngine>(
                          values: SubtitlePolishEngine.values,
                          selected: _engine,
                          enabled: !_running,
                          labelOf: (eng) => eng.label,
                          onChanged: (eng) => setState(() {
                            _engine = eng;
                            _polishError = null;
                            if (eng == SubtitlePolishEngine.localPlamo &&
                                _mode == SubtitlePolishMode.polishJa) {
                              _mode = SubtitlePolishMode.bilingualZh;
                            }
                          }),
                        ),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: p.surface2,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: p.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (isLocalPlamo)
                                CompactLlmStatusRow(
                                  icon: Icons.offline_bolt_outlined,
                                  modelName: localStatus.installed
                                      ? '${localStatus.activeDisplayName} · 术语库 ${localStatus.glossary.count} 条'
                                      : 'PLaMo 3 未就绪',
                                  actionLabel: localStatus.installed
                                      ? '管理模型'
                                      : '获取模型',
                                  onAction: _running
                                      ? null
                                      : _openLocalPlamoSettings,
                                )
                              else
                                CompactLlmStatusRow(
                                  modelName: config?.model,
                                  actionLabel: '配置 LLM',
                                  onAction: _running || _loadingConfig
                                      ? null
                                      : _openSettings,
                                ),
                              if (!_loadingConfig && !engineReady)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    isLocalPlamo
                                        ? '尚未获取本地 PLaMo 3 GGUF 模型'
                                        : config == null
                                        ? '无法读取 LLM 配置'
                                        : '尚未配置 LLM API Key',
                                    style: TextStyle(
                                      color: p.amber,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              if (_lines != null && !hasLines)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    _sourceError ?? '当前没有可润色的字幕内容',
                                    style: TextStyle(
                                      color: p.muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 10),
                              SubtitleLanguageDropdown(
                                value: _mode,
                                enabled: !_running,
                                availableModes: isLocalPlamo
                                    ? const [
                                        SubtitlePolishMode.bilingualZh,
                                        SubtitlePolishMode.naturalZh,
                                      ]
                                    : SubtitlePolishMode.values,
                                onChanged: (mode) =>
                                    setState(() => _mode = mode),
                              ),
                              if (!isLocalPlamo) ...[
                                const SizedBox(height: 10),
                                _scopeControls(p),
                                const SizedBox(height: 4),
                                Divider(height: 12, color: p.border),
                                ScriptPickerSection(
                                  workId: widget.workId,
                                  localDirectory:
                                      widget.localDirectory ??
                                      (widget.localFilePath != null
                                          ? path.dirname(widget.localFilePath!)
                                          : null),
                                  fileTree: widget.fileTree,
                                  enabled: !_running,
                                  onChanged: (script) => _script = script,
                                ),
                                const SizedBox(height: 6),
                                TextField(
                                  controller: _hint,
                                  enabled: !_running,
                                  textInputAction: TextInputAction.done,
                                  decoration: InputDecoration(
                                    labelText: '角色 / 场景提示（可选）',
                                    hintText: titleHint.length > 80
                                        ? titleHint
                                        : null,
                                    hintMaxLines: 1,
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide: BorderSide(color: p.border),
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                ),
                              ] else if (_tracks.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Text(
                                  '离线逐句翻译（自动携带前一句语境与内置术语库）',
                                  style: TextStyle(
                                    color: p.muted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    decoration: BoxDecoration(
                      color: p.surface,
                      border: Border(top: BorderSide(color: p.border)),
                    ),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_running) ...[
                          LinearProgressIndicator(
                            color: p.accent,
                            backgroundColor: p.track,
                            value: _total == 0 ? null : _done / _total,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _total == 0
                                ? (isLocalPlamo ? '正在加载本地 PLaMo 3 模型…' : '正在润色字幕…')
                                : isLocalPlamo
                                ? '已完成 $_done / $_total 句'
                                : '已完成 $_done / $_total 批',
                            style: TextStyle(color: p.muted, fontSize: 12),
                          ),
                        ],
                        if (_polishError case final error?)
                          Text(error, style: TextStyle(color: p.red)),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: p.accent,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: shape,
                          ),
                          onPressed:
                              (_useTrackSelection
                                      ? _selected.isNotEmpty
                                      : hasLines) &&
                                  !_loadingConfig &&
                                  engineReady &&
                                  !_running
                              ? _polish
                              : null,
                          child: Text(
                            isLocalPlamo
                                ? '开始本地离线翻译'
                                : widget.workId == null &&
                                      widget.workTitle == null &&
                                      widget.preloadedTracks == null
                                ? '开始 AI 润色'
                                : '开始润色',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
