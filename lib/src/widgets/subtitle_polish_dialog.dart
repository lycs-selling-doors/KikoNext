import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/lyric/lyric_line.dart';
import '../models/lyric/lyric_parser.dart';
import '../providers/lyric_provider.dart';
import '../screens/llm_settings_screen.dart';
import '../services/subtitle_polish_service.dart';
import '../utils/kiko_next_palette.dart';
import '../utils/local_file_url.dart';
import '../utils/snackbar_util.dart';

class SubtitlePolishDialog extends ConsumerStatefulWidget {
  const SubtitlePolishDialog({
    super.key,
    this.localFilePath,
    this.initialLines,
    this.titleHint,
    this.service,
  });

  final String? localFilePath;
  final List<LyricLine>? initialLines;
  final String? titleHint;
  final SubtitlePolishService? service;

  static Future<void> show(
    BuildContext context, {
    String? localFilePath,
    List<LyricLine>? initialLines,
    String? titleHint,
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
      ),
    );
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
  bool _running = false;
  int _done = 0;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? SubtitlePolishService();
    final title = widget.titleHint?.trim() ?? '';
    _hint = TextEditingController(text: title.length <= 80 ? title : null);
    _loadConfig();
    _loadSource();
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
    if (!mounted) return;
    setState(() {
      _config = config;
      _loadingConfig = false;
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

  Future<void> _openSettings() async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => const LLMSettingsScreen()));
    if (!mounted) return;
    setState(() => _loadingConfig = true);
    await _loadConfig();
  }

  Future<void> _polish() async {
    final lines = _lines;
    if (_running || lines == null || lines.isEmpty) return;

    FocusScope.of(context).unfocus();
    final previous = ref.read(lyricControllerProvider);
    setState(() {
      _running = true;
      _done = 0;
      _total = 0;
      _polishError = null;
    });

    try {
      final result = await _service.polishLines(
        lines: lines,
        mode: _mode,
        contextHint: _hint.text.trim(),
        targetFilePath: widget.localFilePath,
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() {
            _done = done;
            _total = total;
          });
        },
      );
      if (!mounted) return;

      final current = ref.read(lyricControllerProvider);
      final savedPath = result.savedPath;
      if (identical(previous.lyrics, current.lyrics) &&
          previous.lyricUrl == current.lyricUrl) {
        ref
            .read(lyricControllerProvider.notifier)
            .applyPolishedLyrics(
              result.polishedLines,
              savedFilePath: savedPath == null
                  ? null
                  : LocalFileUrl.fromPath(savedPath),
            );
      }
      SnackBarUtil.showSuccess(
        context,
        result.backupPath == null ? '字幕润色完成' : '字幕润色完成，已备份原文件',
      );
      Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _polishError = '字幕润色失败，请检查 LLM 配置和字幕文件后重试。';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final config = _config;
    final hasLines = _lines?.isNotEmpty ?? false;
    final titleHint = widget.titleHint?.trim() ?? '';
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
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          children: [
                            if (config != null)
                              Chip(
                                label: Text(
                                  '${config.model} · ${config.protocol.name}',
                                ),
                                labelStyle: TextStyle(
                                  color: p.text,
                                  fontSize: 12,
                                ),
                                backgroundColor: p.surface2,
                                side: BorderSide(color: p.border),
                                shape: shape,
                              ),
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: p.text,
                                side: BorderSide(color: p.border),
                                shape: shape,
                              ),
                              onPressed: _running || _loadingConfig
                                  ? null
                                  : _openSettings,
                              child: const Text('配置 LLM'),
                            ),
                          ],
                        ),
                        if (!_loadingConfig && config?.hasApiKey != true)
                          Text(
                            config == null ? '无法读取 LLM 配置' : '尚未配置 LLM API Key',
                            style: TextStyle(color: p.amber),
                          ),
                        if (_lines != null && !hasLines)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              _sourceError ?? '当前没有可润色的字幕内容',
                              style: TextStyle(color: p.muted),
                            ),
                          ),
                        const SizedBox(height: 12),
                        for (final mode in SubtitlePolishMode.values) ...[
                          _modeCard(p, mode, shape),
                          const SizedBox(height: 8),
                        ],
                        TextField(
                          controller: _hint,
                          enabled: !_running,
                          textInputAction: TextInputAction.done,
                          decoration: InputDecoration(
                            labelText: '角色 / 场景提示（可选）',
                            hintText: titleHint.length > 80 ? titleHint : null,
                            hintMaxLines: 1,
                            isDense: true,
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: p.border),
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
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
                                ? '正在润色字幕…'
                                : '正在润色第 ${(_done + 1).clamp(1, _total)} / $_total 段…',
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
                              hasLines &&
                                  !_loadingConfig &&
                                  config?.hasApiKey == true &&
                                  !_running
                              ? _polish
                              : null,
                          child: const Text('开始 AI 润色'),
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

  Widget _modeCard(
    KikoNextPalette p,
    SubtitlePolishMode mode,
    RoundedRectangleBorder shape,
  ) {
    final selected = mode == _mode;
    return Semantics(
      selected: selected,
      child: Material(
        color: selected ? p.accent.withValues(alpha: 0.10) : p.surface2,
        shape: shape.copyWith(
          side: BorderSide(color: selected ? p.accent : p.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          dense: true,
          leading: Icon(
            selected
                ? Icons.radio_button_checked
                : Icons.radio_button_unchecked,
            size: 18,
            color: selected ? p.accent : p.muted,
          ),
          title: Text(mode.label, style: TextStyle(color: p.text)),
          subtitle: Text(mode.description, style: TextStyle(color: p.muted)),
          onTap: _running ? null : () => setState(() => _mode = mode),
        ),
      ),
    );
  }
}
