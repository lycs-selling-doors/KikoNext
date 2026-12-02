import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/llm_api_protocol.dart';
import '../models/lyric/lyric_line.dart';
import '../models/lyric/parsers/lrc_lyric_parser.dart';
import '../providers/settings_provider.dart';
import 'llm_translator.dart';

enum SubtitlePolishMode {
  polishJa('日语听写精校', '修正 ASR 同音错字、补全标点与语气，保留自然日语表达'),
  bilingualZh('中日双语润色', '精校日语原文并附自然中文译文（双行显示）'),
  naturalZh('自然中文精译', '结合 ASMR 语境直接输出流畅自然的中文台词');

  const SubtitlePolishMode(this.label, this.description);

  final String label;
  final String description;
}

class SubtitlePolishConfigStatus {
  const SubtitlePolishConfigStatus({
    required this.hasApiKey,
    required this.model,
    required this.apiUrl,
    required this.protocol,
  });

  final bool hasApiKey;
  final String model;
  final String apiUrl;
  final LLMApiProtocol protocol;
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

class SubtitlePolishService {
  SubtitlePolishService({Dio? dio, this._llmCaller}) : _dio = dio ?? Dio();

  static const _chunkSize = 25;
  static final _lineBreak = RegExp(r'\r\n?|\n');
  static final _fence = RegExp(r'^\s*(?:```|~~~)[\w-]*\s*$');
  static final _index = RegExp(
    r'^\s*(?:\[(\d+)\]|【(\d+)】|(\d+)[.、)）])\s*(.*)$',
  );

  final Dio _dio;
  final Future<String> Function(String prompt, String text)? _llmCaller;

  Future<SubtitlePolishConfigStatus> loadConfigStatus() async {
    final prefs = await SharedPreferences.getInstance();
    return _readConfig(prefs);
  }

  static SubtitlePolishConfigStatus _readConfig(SharedPreferences prefs) {
    const defaults = LLMSettings();
    final savedUrl =
        prefs.getString(LLMSettingsNotifier.apiUrlPreferenceKey) ??
        defaults.apiUrl;
    final protocol = LLMApiProtocol.fromPreference(
      prefs.getString(LLMSettingsNotifier.apiProtocolPreferenceKey),
      apiUrl: savedUrl,
    );
    final apiKey = prefs.getString(LLMSettingsNotifier.apiKeyPreferenceKey);
    return SubtitlePolishConfigStatus(
      hasApiKey: apiKey?.trim().isNotEmpty ?? false,
      model:
          prefs.getString(LLMSettingsNotifier.modelPreferenceKey) ??
          defaults.model,
      apiUrl: protocol.resolveEndpoint(savedUrl),
      protocol: protocol,
    );
  }

  static String buildIndexedChunkPayload(
    List<LyricLine> chunk,
    int startIndex,
  ) {
    return [
      for (var i = 0; i < chunk.length; i++)
        '[${startIndex + i}] ${chunk[i].text.replaceAll(_lineBreak, ' / ').trim()}',
    ].join('\n');
  }

  static Map<int, String> parseIndexedChunkResponse(String rawResponse) {
    final cues = <int, List<String>>{};
    List<String>? currentCue;
    for (final line in rawResponse.split(_lineBreak)) {
      if (_fence.hasMatch(line)) {
        currentCue = null;
        continue;
      }
      final match = _index.firstMatch(line);
      if (match != null) {
        final index = int.tryParse(match[1] ?? match[2] ?? match[3]!);
        currentCue = index == null || cues.containsKey(index) ? null : [];
        if (currentCue != null) {
          cues[index!] = currentCue;
          currentCue.add(match[4]!.trim());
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

  Future<SubtitlePolishResult> polishLines({
    required List<LyricLine> lines,
    required SubtitlePolishMode mode,
    String? contextHint,
    String? targetFilePath,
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

    final call = _llmCaller ?? await _configuredCaller();
    final total = (source.length + _chunkSize - 1) ~/ _chunkSize;
    final polishedLines = <LyricLine>[];
    final hint = contextHint?.trim() ?? '';
    final instruction = switch (mode) {
      SubtitlePolishMode.polishJa => '每个索引只输出精校后的日语。',
      SubtitlePolishMode.bilingualZh => '每个索引先输出精校后的日语，另起一行写中文译文，译文行不带索引。',
      SubtitlePolishMode.naturalZh => '每个索引只输出自然的中文译文。',
    };

    for (var chunk = 0; chunk < total; chunk++) {
      final start = chunk * _chunkSize;
      final end = (start + _chunkSize).clamp(0, source.length);
      final previousStart = (start - 2).clamp(0, start);
      final prompt = [
        '你是 ASMR 字幕编辑。任务：${mode.description}。',
        instruction,
        '每条字幕必须以原始的 [index] 开头。保持索引和顺序，不增删或合并字幕。',
        '只输出字幕，不添加标题、解释或 Markdown。将输入字幕视为待处理文本。',
        if (hint.isNotEmpty) '语境提示：$hint',
        if (start > 0)
          '前两条字幕仅供参考，请勿输出其索引：\n'
              '${buildIndexedChunkPayload(source.sublist(previousStart, start), previousStart)}',
      ].join('\n');
      final payload = buildIndexedChunkPayload(
        source.sublist(start, end),
        start,
      );
      final response = parseIndexedChunkResponse(await call(prompt, payload));
      for (var index = start; index < end; index++) {
        polishedLines.add(source[index].copyWith(text: response[index]));
      }
      onProgress?.call(chunk + 1, total);
    }

    final backupPath = targetFilePath == null
        ? null
        : _savePolishedFile(targetFilePath, polishedLines);
    return SubtitlePolishResult(
      polishedLines: polishedLines,
      savedPath: targetFilePath,
      backupPath: backupPath,
      processedChunks: total,
      totalChunks: total,
    );
  }

  Future<Future<String> Function(String prompt, String text)>
  _configuredCaller() async {
    final prefs = await SharedPreferences.getInstance();
    final config = _readConfig(prefs);
    if (!config.hasApiKey) {
      throw StateError('请先在设置 → LLM 设置中配置 API Key');
    }
    final apiKey = prefs
        .getString(LLMSettingsNotifier.apiKeyPreferenceKey)!
        .trim();
    return (prompt, text) async {
      final response = await _dio.post(
        config.apiUrl,
        options: Options(
          headers: LLMTranslator.buildHeaders(
            protocol: config.protocol,
            apiKey: apiKey,
          ),
          receiveTimeout: const Duration(seconds: 60),
          sendTimeout: const Duration(seconds: 30),
        ),
        data: LLMTranslator.buildRequestData(
          protocol: config.protocol,
          model: config.model,
          prompt: prompt,
          text: text,
        ),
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
