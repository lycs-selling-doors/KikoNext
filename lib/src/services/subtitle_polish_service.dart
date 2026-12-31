import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/llm_api_protocol.dart';
import '../models/lyric/lyric_line.dart';
import '../models/lyric/parsers/lrc_lyric_parser.dart';
import '../providers/settings_provider.dart';
import 'llm_translator.dart';
import 'local_translate_service.dart';
import 'script_attachment.dart';

enum SubtitlePolishEngine {
  cloudLlm('云端 LLM API', '支持日语精校、参考台本与整轨上下文'),
  localPlamo('本地 PLaMo 3（离线）', '端侧离线日→中直译/双语，内置 557 条术语库');

  const SubtitlePolishEngine(this.label, this.description);

  final String label;
  final String description;
}

enum SubtitlePolishMode {
  polishJa('日语听写精校', '修正 ASR 同音错字、补全标点与语气，保留自然日语表达'),
  bilingualZh('中日双语润色', '精校日语原文并附自然中文译文（双行显示）'),
  naturalZh('自然中文精译', '结合 ASMR 语境直接输出流畅自然的中文台词');

  const SubtitlePolishMode(this.label, this.description);

  final String label;
  final String description;
}

enum SubtitlePolishScope {
  chunked('分段润色', '每次处理最多 25 条字幕，附带前两条作为语境'),
  wholeTrack('整轨润色', '连贯处理单个音轨，过长时按字幕边界拆分'),
  wholeWork('整部作品润色', '按顺序合并多个音轨，跨批次保留语境');

  const SubtitlePolishScope(this.label, this.description);

  final String label;
  final String description;
}

class SubtitlePolishTrackInput {
  const SubtitlePolishTrackInput({
    required this.trackId,
    required this.trackTitle,
    required this.filePath,
    required this.lines,
    this.siblingPaths = const [],
  });

  final String trackId;
  final String trackTitle;
  final String filePath;
  final List<LyricLine> lines;
  final List<String> siblingPaths;
}

class SubtitlePolishTrackResult {
  const SubtitlePolishTrackResult({
    required this.trackId,
    required this.trackTitle,
    required this.polishedLines,
    this.savedPath,
    this.backupPath,
  });

  final String trackId;
  final String trackTitle;
  final List<LyricLine> polishedLines;
  final String? savedPath;
  final String? backupPath;
}

class SubtitlePolishWorkResult {
  const SubtitlePolishWorkResult({
    required this.trackResults,
    required this.processedBatches,
    required this.totalBatches,
  });

  final List<SubtitlePolishTrackResult> trackResults;
  final int processedBatches;
  final int totalBatches;
}

class SubtitlePolishConfigStatus {
  const SubtitlePolishConfigStatus({
    required this.hasApiKey,
    required this.model,
    required this.apiUrl,
    required this.protocol,
    this.thinkingEffort = LLMThinkingEffort.auto,
  });

  final bool hasApiKey;
  final String model;
  final String apiUrl;
  final LLMApiProtocol protocol;
  final LLMThinkingEffort thinkingEffort;
}

class SubtitlePolishResult {
  const SubtitlePolishResult({
    required this.polishedLines,
    this.savedPath,
    this.backupPath,
    required this.processedChunks,
    required this.totalChunks,
  });

  final List<LyricLine> polishedLines;
  final String? savedPath;
  final String? backupPath;
  final int processedChunks;
  final int totalChunks;
}

typedef _WorkCue = ({int track, int index, String text});
typedef _WorkBatch = ({List<_WorkCue> cues, String payload});
typedef _TrackBatch = ({int start, int end, String payload});

class SubtitlePolishService {
  SubtitlePolishService({
    Dio? dio,
    this._llmCaller,
    LocalTranslateService? localTranslate,
  }) : _dio = dio ?? Dio(),
       _localTranslate = localTranslate ?? LocalTranslateService.instance;

  static const _chunkSize = 25;
  static const _trackCharLimit = 12000;
  static const _workCharLimit = 16000;
  static const _wholeScopeTimeout = Duration(seconds: 240);
  static final _lineBreak = RegExp(r'\r\n?|\n');
  static final _fence = RegExp(r'^\s*(?:```|~~~)[\w-]*\s*$');
  static final _index = RegExp(
    r'^\s*(?:\[(\d+)\]|【(\d+)】|(\d+)[.、)）])\s*(.*)$',
  );

  static final _workIndex = RegExp(
    r'^\s*(?:\[T(\d+):(\d+)\]|【T(\d+):(\d+)】)\s*(.*)$',
  );
  static final _workHeader = RegExp(r'^\s*=== Track T\d+:.*===\s*$');

  final Dio _dio;
  final Future<String> Function(String prompt, String text)? _llmCaller;
  final LocalTranslateService _localTranslate;

  Future<SubtitlePolishConfigStatus> loadConfigStatus() async {
    final prefs = await SharedPreferences.getInstance();
    return _readConfig(prefs, await LLMSettingsNotifier.loadApiKey(prefs));
  }

  static SubtitlePolishConfigStatus _readConfig(
    SharedPreferences prefs,
    String apiKey,
  ) {
    const defaults = LLMSettings();
    final savedUrl =
        prefs.getString(LLMSettingsNotifier.apiUrlPreferenceKey) ??
        defaults.apiUrl;
    final protocol = LLMApiProtocol.fromPreference(
      prefs.getString(LLMSettingsNotifier.apiProtocolPreferenceKey),
      apiUrl: savedUrl,
    );
    return SubtitlePolishConfigStatus(
      hasApiKey: apiKey.trim().isNotEmpty,
      model:
          prefs.getString(LLMSettingsNotifier.modelPreferenceKey) ??
          defaults.model,
      apiUrl: protocol.resolveEndpoint(savedUrl),
      protocol: protocol,
      thinkingEffort: LLMThinkingEffort.fromPreference(
        prefs.getString(LLMSettingsNotifier.thinkingEffortPreferenceKey),
      ),
    );
  }

  static String buildIndexedChunkPayload(
    List<LyricLine> chunk,
    int startIndex,
  ) {
    return [
      for (var i = 0; i < chunk.length; i++)
        '[${startIndex + i}] ${_inlineText(chunk[i].text)}',
    ].join('\n');
  }

  static String _inlineText(String text) =>
      text.replaceAll(_lineBreak, ' / ').trim();

  static Map<int, String> parseIndexedChunkResponse(String rawResponse) {
    return _parseIndexedResponse(
      rawResponse,
      _index,
      (match) => int.tryParse(match[1] ?? match[2] ?? match[3]!),
    );
  }

  static Map<(int, int), String> _parseWorkResponse(String rawResponse) {
    return _parseIndexedResponse(rawResponse, _workIndex, (match) {
      final track = int.tryParse(match[1] ?? match[3]!);
      final index = int.tryParse(match[2] ?? match[4]!);
      return track == null || index == null ? null : (track - 1, index);
    }, sectionHeader: _workHeader);
  }

  static Map<K, String> _parseIndexedResponse<K extends Object>(
    String rawResponse,
    RegExp indexPattern,
    K? Function(RegExpMatch) cueKey, {
    RegExp? sectionHeader,
  }) {
    final cues = <K, List<String>>{};
    List<String>? currentCue;
    for (final line in rawResponse.split(_lineBreak)) {
      if (_fence.hasMatch(line) || (sectionHeader?.hasMatch(line) ?? false)) {
        currentCue = null;
        continue;
      }
      final match = indexPattern.firstMatch(line);
      if (match != null) {
        final key = cueKey(match);
        currentCue = null;
        if (key != null && !cues.containsKey(key)) {
          currentCue = [match[match.groupCount]!.trim()];
          cues[key] = currentCue;
        }
      } else {
        currentCue?.add(line.trim());
      }
    }

    return {
      for (final cue in cues.entries)
        if (cue.value.any((line) => line.isNotEmpty))
          cue.key: cue.value.join('\n').trim(),
    };
  }

  static String formatAsLrc(List<LyricLine> lines) {
    final escaped = lines.any(
      (line) =>
          _lineBreak.hasMatch(line.text) ||
          LrcLyricParser.timestampPattern.hasMatch(line.text),
    );
    final output = StringBuffer();
    if (escaped) output.writeln(LrcLyricParser.escapedTextMarker);
    for (final line in lines) {
      final time = line.startTime;
      final milliseconds = time.inMilliseconds.remainder(1000);
      final fraction = milliseconds % 10 == 0
          ? _pad(milliseconds ~/ 10)
          : _pad(milliseconds, 3);
      final seconds = _pad(time.inSeconds.remainder(60));
      final text = escaped
          ? line.text.replaceAll(r'\', r'\\').replaceAll(_lineBreak, r'\n')
          : line.text;
      output.writeln('[${_pad(time.inMinutes)}:$seconds.$fraction]$text');
    }
    return output.toString();
  }

  static String formatAsVtt(List<LyricLine> lines) {
    final output = StringBuffer('WEBVTT\n\n');
    for (final line in lines) {
      final end = line.endTime.inMilliseconds > line.startTime.inMilliseconds
          ? line.endTime
          : line.startTime + const Duration(milliseconds: 1);
      final text = line.text
          .split(_lineBreak)
          .where((part) => part.trim().isNotEmpty)
          .join('\n');
      output
        ..writeln('${_vttTime(line.startTime)} --> ${_vttTime(end)}')
        ..writeln(text)
        ..writeln();
    }
    return output.toString();
  }

  static String _pad(int value, [int width = 2]) =>
      value.toString().padLeft(width, '0');

  static String _vttTime(Duration time) {
    final minutes = _pad(time.inMinutes.remainder(60));
    final seconds = _pad(time.inSeconds.remainder(60));
    final millis = _pad(time.inMilliseconds.remainder(1000), 3);
    return '${_pad(time.inHours)}:$minutes:$seconds.$millis';
  }

  static String _outputInstruction(SubtitlePolishMode mode) => switch (mode) {
    SubtitlePolishMode.polishJa => '每个索引只输出精校后的日语。',
    SubtitlePolishMode.bilingualZh => '每个索引先输出精校后的日语，另起一行写中文译文，译文行不带索引。',
    SubtitlePolishMode.naturalZh => '每个索引只输出自然的中文译文。',
  };

  static List<_TrackBatch> _trackBatches(
    List<LyricLine> source,
    SubtitlePolishScope scope,
  ) {
    final batches = <_TrackBatch>[];
    if (scope == SubtitlePolishScope.chunked) {
      for (var start = 0; start < source.length; start += _chunkSize) {
        final end = (start + _chunkSize).clamp(0, source.length);
        batches.add((
          start: start,
          end: end,
          payload: buildIndexedChunkPayload(source.sublist(start, end), start),
        ));
      }
      return batches;
    }

    var start = 0;
    var chars = 0;
    final cues = <String>[];

    void flush() {
      if (cues.isEmpty) return;
      batches.add((
        start: start,
        end: start + cues.length,
        payload: cues.join('\n'),
      ));
      cues.clear();
      chars = 0;
    }

    for (var index = 0; index < source.length; index++) {
      final cue = '[$index] ${_inlineText(source[index].text)}';
      if (cue.length > _trackCharLimit) {
        // A cue that cannot fit on its own keeps its source text.
        flush();
        continue;
      }
      if (chars + 1 + cue.length > _trackCharLimit) flush();
      if (cues.isEmpty) start = index;
      chars += cue.length + (cues.isEmpty ? 0 : 1);
      cues.add(cue);
    }
    flush();
    return batches;
  }

  static void _appendScriptPrompt(
    List<String> lines,
    ScriptAttachment? script,
  ) {
    if (script == null) return;
    if (!script.hasBinaryBytes && script.hasText) {
      lines.add(
        '参考台本原文件（${script.fileName}，仅作专有名词、人称与台词校对翻译参考，请勿输出台本原文）：\n'
        '${script.textContent}',
      );
    } else if (script.hasBinaryBytes) {
      lines.add(
        '已随请求直接上传参考台本原文件（${script.fileName}），请结合台本中的专有名词、人称与剧情校对和翻译，请勿输出台本原文。',
      );
    }
  }

  Future<SubtitlePolishResult> polishLines({
    required List<LyricLine> lines,
    required SubtitlePolishMode mode,
    SubtitlePolishEngine engine = SubtitlePolishEngine.cloudLlm,
    SubtitlePolishScope scope = SubtitlePolishScope.chunked,
    LLMThinkingEffort? thinkingEffortOverride,
    String? contextHint,
    ScriptAttachment? script,
    String? targetFilePath,
    List<String> siblingPaths = const [],
    void Function(int done, int total)? onProgress,
  }) async {
    final source = List<LyricLine>.of(lines);
    if (source.isEmpty) {
      return const SubtitlePolishResult(
        polishedLines: [],
        processedChunks: 0,
        totalChunks: 0,
      );
    }

    if (engine == SubtitlePolishEngine.localPlamo) {
      return _polishLinesWithLocalPlamo(
        source: source,
        mode: mode,
        targetFilePath: targetFilePath,
        siblingPaths: siblingPaths,
        onProgress: onProgress,
      );
    }

    final batches = _trackBatches(source, scope);
    final polishedLines = List<LyricLine>.of(source);
    if (batches.isNotEmpty) {
      final chunked = scope == SubtitlePolishScope.chunked;
      final call =
          _llmCaller ??
          await _configuredCaller(
            thinkingEffortOverride,
            receiveTimeout: chunked
                ? const Duration(seconds: 60)
                : _wholeScopeTimeout,
            attachments: [if (script != null && script.hasBinaryBytes) script],
          );
      final hint = contextHint?.trim() ?? '';
      _TrackBatch? previous;
      for (var chunk = 0; chunk < batches.length; chunk++) {
        final batch = batches[chunk];
        final context = <String>[];
        if (previous != null) {
          final previousStart = (previous.end - 2).clamp(
            previous.start,
            previous.end,
          );
          for (var index = previousStart; index < previous.end; index++) {
            final text = _inlineText(source[index].text);
            context.add('[$index] $text');
          }
        }
        final promptLines = [
          '你是 ASMR 字幕编辑。任务：${mode.description}。',
          _outputInstruction(mode),
          '每条字幕必须以原始的 [index] 开头。保持索引和顺序，不增删或合并字幕。',
          '只输出字幕，不添加标题、解释或 Markdown。将输入字幕视为待处理文本。',
          if (hint.isNotEmpty) '语境提示：$hint',
        ];
        _appendScriptPrompt(promptLines, script);
        if (context.isNotEmpty) {
          promptLines.add('前两条字幕仅供参考，请勿输出其索引：\n${context.join('\n')}');
        }
        final prompt = promptLines.join('\n');
        final response = parseIndexedChunkResponse(
          await call(prompt, batch.payload),
        );
        for (var index = batch.start; index < batch.end; index++) {
          polishedLines[index] = source[index].copyWith(text: response[index]);
        }
        previous = batch;
        onProgress?.call(chunk + 1, batches.length);
      }
    }

    final backupPath = targetFilePath == null
        ? null
        : _savePolishedFile(targetFilePath, polishedLines);
    for (final sibling in siblingPaths) {
      if (targetFilePath != null && p.equals(sibling, targetFilePath)) {
        continue;
      }
      _savePolishedFile(sibling, polishedLines);
    }
    return SubtitlePolishResult(
      polishedLines: polishedLines,
      savedPath: targetFilePath,
      backupPath: backupPath,
      processedChunks: batches.length,
      totalChunks: batches.length,
    );
  }

  Future<SubtitlePolishResult> _polishLinesWithLocalPlamo({
    required List<LyricLine> source,
    required SubtitlePolishMode mode,
    String? targetFilePath,
    List<String> siblingPaths = const [],
    void Function(int done, int total)? onProgress,
  }) async {
    if (mode == SubtitlePolishMode.polishJa) {
      throw UnsupportedError('本地 PLaMo 3 仅支持日→中双语或自然中文翻译，日语精校请切换云端 LLM');
    }
    final polishedLines = List<LyricLine>.of(source);
    String? prevJa;
    for (var i = 0; i < source.length; i++) {
      final raw = _inlineText(source[i].text);
      if (raw.isNotEmpty && raw != '♪ - ♪') {
        final outcome = await _localTranslate.translate(
          raw,
          prevContext: prevJa,
        );
        final zh = outcome.text.replaceAll(_lineBreak, ' ').trim();
        if (zh.isNotEmpty) {
          final formatted = mode == SubtitlePolishMode.bilingualZh
              ? '$raw\n$zh'
              : zh;
          polishedLines[i] = source[i].copyWith(text: formatted);
        }
        prevJa = raw;
      }
      onProgress?.call(i + 1, source.length);
    }
    final backupPath = targetFilePath == null
        ? null
        : _savePolishedFile(targetFilePath, polishedLines);
    for (final sibling in siblingPaths) {
      if (targetFilePath != null && p.equals(sibling, targetFilePath)) {
        continue;
      }
      _savePolishedFile(sibling, polishedLines);
    }
    return SubtitlePolishResult(
      polishedLines: polishedLines,
      savedPath: targetFilePath,
      backupPath: backupPath,
      processedChunks: source.length,
      totalChunks: source.length,
    );
  }

  static String _formatWorkCue(_WorkCue cue) =>
      '[T${cue.track + 1}:${cue.index}] ${cue.text}';

  static List<_WorkBatch> _workBatches(List<SubtitlePolishTrackInput> tracks) {
    final batches = <_WorkBatch>[];
    var cues = <_WorkCue>[];
    final rows = <String>[];
    var chars = 0;

    void append(String row) {
      chars += row.length + (rows.isEmpty ? 0 : 1);
      rows.add(row);
    }

    void flush() {
      if (cues.isEmpty) return;
      batches.add((cues: cues, payload: rows.join('\n')));
      cues = [];
      rows.clear();
      chars = 0;
    }

    for (var track = 0; track < tracks.length; track++) {
      final input = tracks[track];
      final title = _inlineText(input.trackTitle);
      final header = '=== Track T${track + 1}: $title ===';
      final trackCues = <_WorkCue>[];
      final trackRows = <String>[];
      var trackChars = header.length;
      for (var index = 0; index < input.lines.length; index++) {
        final cue = (
          track: track,
          index: index,
          text: _inlineText(input.lines[index].text),
        );
        final row = _formatWorkCue(cue);
        if (header.length + 1 + row.length > _workCharLimit) continue;
        trackCues.add(cue);
        trackRows.add(row);
        trackChars += 1 + row.length;
      }
      if (trackCues.isEmpty) continue;

      // Keep a track together whenever it fits in a batch by itself.
      if (trackChars <= _workCharLimit &&
          chars + 1 + trackChars > _workCharLimit) {
        flush();
      }
      var needsHeader = true;
      for (var i = 0; i < trackCues.length; i++) {
        final row = trackRows[i];
        final addedChars =
            1 + row.length + (needsHeader ? 1 + header.length : 0);
        if (rows.isNotEmpty && chars + addedChars > _workCharLimit) {
          flush();
          needsHeader = true;
        }
        if (needsHeader) {
          append(header);
          needsHeader = false;
        }
        append(row);
        cues.add(trackCues[i]);
      }
    }
    flush();
    return batches;
  }

  Future<SubtitlePolishWorkResult> polishWorkTracks({
    required List<SubtitlePolishTrackInput> tracks,
    required SubtitlePolishMode mode,
    required SubtitlePolishScope scope,
    SubtitlePolishEngine engine = SubtitlePolishEngine.cloudLlm,
    String? contextHint,
    ScriptAttachment? script,
    LLMThinkingEffort? thinkingEffortOverride,
    void Function(int done, int total, String status)? onProgress,
  }) async {
    final inputs = [
      for (final track in tracks)
        SubtitlePolishTrackInput(
          trackId: track.trackId,
          trackTitle: track.trackTitle,
          filePath: track.filePath,
          lines: List<LyricLine>.of(track.lines),
          siblingPaths: track.siblingPaths,
        ),
    ];
    if (engine == SubtitlePolishEngine.localPlamo) {
      final totalLines = inputs.fold<int>(
        0,
        (sum, t) => sum + t.lines.length,
      );
      final results = <SubtitlePolishTrackResult>[];
      var done = 0;
      for (final track in inputs) {
        final result = await _polishLinesWithLocalPlamo(
          source: track.lines,
          mode: mode,
          targetFilePath: track.filePath,
          siblingPaths: track.siblingPaths,
          onProgress: (processed, _) {
            onProgress?.call(done + processed, totalLines, track.trackTitle);
          },
        );
        done += track.lines.length;
        results.add(
          SubtitlePolishTrackResult(
            trackId: track.trackId,
            trackTitle: track.trackTitle,
            polishedLines: result.polishedLines,
            savedPath: result.savedPath,
            backupPath: result.backupPath,
          ),
        );
      }
      return SubtitlePolishWorkResult(
        trackResults: results,
        processedBatches: done,
        totalBatches: totalLines,
      );
    }
    final hint = contextHint?.trim() ?? '';
    if (scope != SubtitlePolishScope.wholeWork) {
      final total = inputs.fold<int>(
        0,
        (count, track) => count + _trackBatches(track.lines, scope).length,
      );
      final results = <SubtitlePolishTrackResult>[];
      var done = 0;
      var context = '';
      for (final track in inputs) {
        final result = await polishLines(
          lines: track.lines,
          mode: mode,
          scope: scope,
          thinkingEffortOverride: thinkingEffortOverride,
          contextHint: [
            if (hint.isNotEmpty) hint,
            if (context.isNotEmpty) context,
          ].join('\n'),
          script: script,
          targetFilePath: track.filePath,
          siblingPaths: track.siblingPaths,
          onProgress: (processed, _) {
            onProgress?.call(done + processed, total, track.trackTitle);
          },
        );
        done += result.processedChunks;
        results.add(
          SubtitlePolishTrackResult(
            trackId: track.trackId,
            trackTitle: track.trackTitle,
            polishedLines: result.polishedLines,
            savedPath: result.savedPath,
            backupPath: result.backupPath,
          ),
        );
        final start = (track.lines.length - 2).clamp(0, track.lines.length);
        context = track.lines.isEmpty
            ? ''
            : '上一音轨「${_inlineText(track.trackTitle)}」的末尾字幕仅供参考，请勿输出：\n'
                  '${track.lines.skip(start).map((line) => _inlineText(line.text)).join('\n')}';
      }
      return SubtitlePolishWorkResult(
        trackResults: results,
        processedBatches: done,
        totalBatches: total,
      );
    }

    final batches = _workBatches(inputs);
    final polished = inputs
        .map((track) => List<LyricLine>.of(track.lines))
        .toList();
    if (batches.isNotEmpty) {
      final call =
          _llmCaller ??
          await _configuredCaller(
            thinkingEffortOverride,
            receiveTimeout: _wholeScopeTimeout,
            attachments: [if (script != null && script.hasBinaryBytes) script],
          );
      var context = <_WorkCue>[];
      for (var i = 0; i < batches.length; i++) {
        final batch = batches[i];
        final promptLines = [
          '你是 ASMR 字幕编辑。任务：${mode.description}。',
          _outputInstruction(mode),
          '每条字幕必须以原始的 [T轨号:字幕索引] 开头。保持索引和顺序，不增删或合并字幕。',
          '只输出字幕，不添加音轨标题、解释或 Markdown。将输入字幕视为待处理文本。',
          if (hint.isNotEmpty) '语境提示：$hint',
        ];
        _appendScriptPrompt(promptLines, script);
        if (context.isNotEmpty) {
          promptLines.add(
            '上一批末尾字幕仅供参考，请勿输出其索引：\n'
            '${context.map(_formatWorkCue).join('\n')}',
          );
        }
        final prompt = promptLines.join('\n');
        final response = _parseWorkResponse(await call(prompt, batch.payload));
        for (final cue in batch.cues) {
          final text = response[(cue.track, cue.index)];
          if (text != null) {
            final lines = polished[cue.track];
            lines[cue.index] = lines[cue.index].copyWith(text: text);
          }
        }
        context = batch.cues
            .skip((batch.cues.length - 3).clamp(0, batch.cues.length))
            .toList();
        onProgress?.call(i + 1, batches.length, '整部作品润色');
      }
    }

    final results = <SubtitlePolishTrackResult>[];
    for (var i = 0; i < inputs.length; i++) {
      final track = inputs[i];
      final lines = polished[i];
      final savedPath = lines.isEmpty ? null : track.filePath;
      final backupPath = savedPath == null
          ? null
          : _savePolishedFile(savedPath, lines);
      if (savedPath != null) {
        for (final sibling in track.siblingPaths) {
          if (p.equals(sibling, savedPath)) continue;
          _savePolishedFile(sibling, lines);
        }
      }
      results.add(
        SubtitlePolishTrackResult(
          trackId: track.trackId,
          trackTitle: track.trackTitle,
          polishedLines: lines,
          savedPath: savedPath,
          backupPath: backupPath,
        ),
      );
    }
    return SubtitlePolishWorkResult(
      trackResults: results,
      processedBatches: batches.length,
      totalBatches: batches.length,
    );
  }

  Future<Future<String> Function(String prompt, String text)> _configuredCaller(
    LLMThinkingEffort? effortOverride, {
    Duration receiveTimeout = const Duration(seconds: 60),
    List<ScriptAttachment> attachments = const [],
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final apiKey = (await LLMSettingsNotifier.loadApiKey(prefs)).trim();
    final config = _readConfig(prefs, apiKey);
    if (!config.hasApiKey) {
      throw StateError('请先在设置 → LLM 设置中配置 API Key');
    }
    return (prompt, text) async {
      final response = await LLMTranslator.postWithThinkingFallback(
        dio: _dio,
        endpoint: config.apiUrl,
        headers: LLMTranslator.buildHeaders(
          protocol: config.protocol,
          apiKey: apiKey,
        ),
        protocol: config.protocol,
        model: config.model,
        prompt: prompt,
        text: text,
        thinkingEffort: effortOverride ?? config.thinkingEffort,
        options: Options(
          receiveTimeout: receiveTimeout,
          sendTimeout: const Duration(seconds: 30),
        ),
        attachments: attachments,
      );
      return LLMTranslator.extractTranslatedText(
            protocol: config.protocol,
            data: response.data,
          ) ??
          '';
    };
  }

  static String? _savePolishedFile(String filePath, List<LyricLine> lines) {
    final target = File(filePath);
    final extension = p.extension(filePath);
    final backup = File('${p.withoutExtension(filePath)}.raw$extension');
    final contents = extension.toLowerCase() == '.vtt'
        ? formatAsVtt(lines)
        : formatAsLrc(lines);

    // Stage both files beside the target before replacing the original.
    final staging = target.parent.createTempSync('.kikonext-polish-');
    final stagedTarget = File(p.join(staging.path, 'polished'));
    final stagedBackup = File(p.join(staging.path, 'raw'));
    try {
      stagedTarget.writeAsStringSync(contents, flush: true);
      if (target.existsSync() && !backup.existsSync()) {
        target.copySync(stagedBackup.path);
        stagedBackup.renameSync(backup.path);
      }
      stagedTarget.renameSync(target.path);
      return backup.existsSync() ? backup.path : null;
    } finally {
      if (stagedTarget.existsSync()) stagedTarget.deleteSync();
      if (stagedBackup.existsSync()) stagedBackup.deleteSync();
      staging.deleteSync();
    }
  }
}
