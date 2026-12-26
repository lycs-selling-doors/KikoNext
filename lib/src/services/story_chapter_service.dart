import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/audio_track.dart';
import '../models/llm_api_protocol.dart';
import '../models/lyric/lyric_line.dart';
import '../models/story_chapter.dart';
import '../providers/settings_provider.dart';
import 'llm_translator.dart';
import 'subtitle_polish_service.dart';

class StoryChapterService {
  StoryChapterService({
    Dio? dio,
    Future<Directory> Function()? directoryProvider,
    Future<String> Function(String prompt, String text)? llmCaller,
  }) : _dio = dio ?? Dio(),
       _directoryProvider = directoryProvider,
       _llmCaller = llmCaller;

  static final StoryChapterService instance = StoryChapterService();

  static String trackKey(AudioTrack track) {
    final workPart = track.workId?.toString() ?? 'local';
    final idPart = (track.hash != null && track.hash!.isNotEmpty)
        ? track.hash!
        : (track.id.isNotEmpty ? track.id : track.title);
    return '$workPart::$idPart';
  }

  final Dio _dio;
  final Future<Directory> Function()? _directoryProvider;
  final Future<String> Function(String prompt, String text)? _llmCaller;

  Future<Directory> _storageDir() async {
    final base = _directoryProvider != null
        ? await _directoryProvider()
        : await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'story-chapters'));
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> _fileForKey(String key) async {
    final dir = await _storageDir();
    final hash = sha256.convert(utf8.encode(key)).toString();
    return File(p.join(dir.path, '$hash.json'));
  }

  Future<StoryChapterSet?> load(AudioTrack track) async {
    try {
      final key = trackKey(track);
      final file = await _fileForKey(key);
      if (!file.existsSync()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return null;
      final set = StoryChapterSet.fromJson(Map<String, dynamic>.from(decoded));
      return set.chapters.isEmpty ? null : set;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(StoryChapterSet chapterSet) async {
    final file = await _fileForKey(chapterSet.trackKey);
    await file.writeAsString(jsonEncode(chapterSet.toJson()), flush: true);
  }

  Future<void> delete(AudioTrack track) async {
    final file = await _fileForKey(trackKey(track));
    if (file.existsSync()) {
      await file.delete();
    }
  }

  /// Generates story chapters from [lyrics] via configured LLM (or test caller)
  /// and persists them permanently under app documents storage.
  Future<StoryChapterSet> generateFromLyrics({
    required AudioTrack track,
    required List<LyricLine> lyrics,
    Duration? trackDuration,
  }) async {
    final nonEmpty = lyrics
        .where((line) => line.text.trim().isNotEmpty)
        .toList(growable: false);
    if (nonEmpty.isEmpty) {
      throw StateError('当前曲目没有字幕，请先加载或用本地听写生成字幕后再提取剧情章节');
    }

    final transcript = _buildCompactTranscript(nonEmpty);
    final prompt =
        '你是一个 ASMR / 同人音声剧情分析助手。请阅读以下带时间戳的音轨字幕，按剧情节奏、场景切换或互动段落将其划分为 3 到 10 个章节。\n'
        '仅输出严格 JSON 数组，不要输出任何额外说明或 Markdown 以外的文字。每项包含字段：\n'
        '- "time": 字符串，章节起始时间（如 "00:00" 或 "06:15"，必须取自字幕真实时间范围）\n'
        '- "title": 简短中文章节名（不超过 12 字，如 "序幕寒暄"、"左耳轻声掏耳"、"哄睡安眠"）\n'
        '- "summary": 一句话剧情/互动说明（不超过 28 字）\n'
        '- "mood": 1 个简短氛围标签（从 "序幕"、"对白"、"耳边"、"互动"、"高能"、"助眠" 中选其一）\n'
        '曲目标题：${track.title}';

    final rawResponse = await _callLlm(prompt, transcript);
    final maxMs = trackDuration?.inMilliseconds;
    final chapters = StoryChapterSet.parseLlmOutput(
      rawResponse,
      maxDurationMs: maxMs,
    );
    if (chapters.isEmpty) {
      throw StateError('模型未能提取出有效章节，请重试或手动添加');
    }

    final chapterSet = StoryChapterSet(
      trackKey: trackKey(track),
      trackTitle: track.title,
      workId: track.workId,
      generatedAtMs: DateTime.now().millisecondsSinceEpoch,
      chapters: chapters,
      source: 'ai',
    );
    await save(chapterSet);
    return chapterSet;
  }

  /// Samples/caps long transcripts to stay well within LLM context limits while
  /// preserving start-to-end story progression.
  static String _buildCompactTranscript(List<LyricLine> lines) {
    const maxLines = 140;
    const maxChars = 9000;
    final selected = <LyricLine>[];
    if (lines.length <= maxLines) {
      selected.addAll(lines);
    } else {
      final step = lines.length / maxLines;
      for (var i = 0; i < maxLines; i++) {
        final idx = (i * step).floor().clamp(0, lines.length - 1);
        if (selected.isEmpty || selected.last != lines[idx]) {
          selected.add(lines[idx]);
        }
      }
      if (selected.last != lines.last) {
        selected.add(lines.last);
      }
    }

    final buffer = StringBuffer();
    for (final line in selected) {
      final ts = _formatTimestamp(line.startTime);
      final text = line.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      final row = '[$ts] $text\n';
      if (buffer.length + row.length > maxChars) break;
      buffer.write(row);
    }
    return buffer.toString();
  }

  static String _formatTimestamp(Duration d) {
    final total = d.inSeconds.clamp(0, 359999);
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  Future<String> _callLlm(String prompt, String text) async {
    if (_llmCaller != null) {
      return _llmCaller(prompt, text);
    }
    final prefs = await SharedPreferences.getInstance();
    final apiKey = (await LLMSettingsNotifier.loadApiKey(prefs)).trim();
    final status = await SubtitlePolishService().loadConfigStatus();
    if (!status.hasApiKey || apiKey.isEmpty) {
      throw StateError('请先在设置 → LLM 设置中配置 API Key');
    }
    final response = await LLMTranslator.postWithThinkingFallback(
      dio: _dio,
      endpoint: status.apiUrl,
      headers: LLMTranslator.buildHeaders(
        protocol: status.protocol,
        apiKey: apiKey,
      ),
      protocol: status.protocol,
      model: status.model,
      prompt: prompt,
      text: text,
      thinkingEffort: status.thinkingEffort == LLMThinkingEffort.high
          ? LLMThinkingEffort.low
          : status.thinkingEffort,
      options: Options(
        receiveTimeout: const Duration(seconds: 90),
        sendTimeout: const Duration(seconds: 30),
      ),
    );
    return LLMTranslator.extractTranslatedText(
          protocol: status.protocol,
          data: response.data,
        ) ??
        '';
  }
}
