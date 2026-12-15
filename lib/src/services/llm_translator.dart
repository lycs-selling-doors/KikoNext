import 'dart:math';
import 'dart:ui';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/llm_api_protocol.dart';
import '../providers/settings_provider.dart';
import 'log_service.dart';
import 'script_attachment.dart';
import 'translation_service.dart';

class LLMTranslator {
  LLMTranslator({Dio? dio}) : _dio = dio ?? Dio();

  final Dio _dio;

  Future<String> translate(
    String text, {
    String? sourceLang,
    Locale? locale,
    String? sourceLanguageName,
    String? targetLanguageName,
  }) async {
    if (text.isEmpty) return text;

    try {
      final prefs = await SharedPreferences.getInstance();
      final savedApiUrl =
          prefs.getString(LLMSettingsNotifier.apiUrlPreferenceKey) ??
          const LLMSettings().apiUrl;
      final apiProtocol = LLMApiProtocol.fromPreference(
        prefs.getString(LLMSettingsNotifier.apiProtocolPreferenceKey),
        apiUrl: savedApiUrl,
      );
      if (!isAllowedLlmEndpoint(Uri.tryParse(savedApiUrl))) {
        throw const FormatException('Invalid or insecure LLM endpoint');
      }
      final apiUrl = apiProtocol.resolveEndpoint(savedApiUrl);
      final apiKey = await LLMSettingsNotifier.loadApiKey(prefs);
      final model =
          prefs.getString(LLMSettingsNotifier.modelPreferenceKey) ??
          const LLMSettings().model;
      final savedPrompt = prefs.getString(
        LLMSettingsNotifier.promptPreferenceKey,
      );
      final useDefaultPrompt =
          savedPrompt == null ||
          savedPrompt.isEmpty ||
          TranslationService.isGeneratedDefaultLLMPrompt(savedPrompt);
      final prompt = useDefaultPrompt
          ? TranslationService.getDefaultLLMPrompt(
              locale ?? const Locale('zh'),
              sourceLanguageName: sourceLanguageName,
              targetLanguageName: targetLanguageName,
            )
          : savedPrompt;

      if (apiKey.isEmpty) {
        return 'Error: API Key is missing. Please configure LLM settings.';
      }

      final response = await postWithThinkingFallback(
        dio: _dio,
        endpoint: apiUrl,
        headers: buildHeaders(protocol: apiProtocol, apiKey: apiKey),
        protocol: apiProtocol,
        model: model,
        prompt: prompt,
        text: text,
        thinkingEffort: LLMThinkingEffort.fromPreference(
          prefs.getString(LLMSettingsNotifier.thinkingEffortPreferenceKey),
        ),
        options: Options(responseType: ResponseType.json),
      );

      if (response.statusCode == 200) {
        return extractTranslatedText(
              protocol: apiProtocol,
              data: response.data,
            ) ??
            text;
      }
      return text;
    } catch (e) {
      logOutput('LLM translation error: $e');
      if (e is DioException) {
        if (e.response != null) {
          logOutput('Response data: ${e.response?.data}');
          return 'Error: ${e.response?.statusCode} - ${e.response?.statusMessage}';
        }
      }
      return text;
    }
  }

  Future<List<String>> fetchAvailableModels({
    required LLMApiProtocol protocol,
    required String baseUrl,
    required String apiKey,
  }) async {
    final response = await _dio.get(
      protocol.resolveModelsEndpoint(baseUrl),
      options: Options(
        headers: buildHeaders(protocol: protocol, apiKey: apiKey.trim()),
        receiveTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 15),
      ),
    );
    final data = response.data;
    if (data is! Map) return [];

    final ids = <String>{};
    final entries = data['data'];
    if (entries is List) {
      for (final item in entries) {
        final id = item is Map ? item['id'] : null;
        if (id is String && id.trim().isNotEmpty) ids.add(id.trim());
      }
    }
    final models = data['models'];
    if (ids.isEmpty && models is List) {
      for (final item in models) {
        if (item is! Map) continue;
        for (final field in ['id', 'name']) {
          final value = item[field];
          if (value is! String) continue;
          final id = value.trim().replaceFirst(RegExp(r'^models/'), '').trim();
          if (id.isEmpty) continue;
          ids.add(id);
          break;
        }
      }
    }
    return ids.toList()..sort();
  }

  static Future<Response<dynamic>> postWithThinkingFallback({
    required Dio dio,
    required String endpoint,
    required Map<String, String> headers,
    required LLMApiProtocol protocol,
    required String model,
    required String prompt,
    required String text,
    required LLMThinkingEffort thinkingEffort,
    Options? options,
    int? maxTokens,
    List<ScriptAttachment> attachments = const [],
  }) async {
    final requestOptions = (options ?? Options()).copyWith(
      headers: {...?options?.headers, ...headers},
    );

    Future<Response<dynamic>> post(
      LLMThinkingEffort effort, {
      required String effectivePrompt,
      required List<ScriptAttachment> effectiveAttachments,
    }) {
      return dio.post(
        endpoint,
        options: requestOptions,
        data: buildRequestData(
          protocol: protocol,
          model: model,
          prompt: effectivePrompt,
          text: text,
          thinkingEffort: effort,
          maxTokens: maxTokens,
          attachments: effectiveAttachments,
        ),
      );
    }

    Future<Response<dynamic>> postWithEffort(
      String effectivePrompt,
      List<ScriptAttachment> effectiveAttachments,
    ) async {
      try {
        return await post(
          thinkingEffort,
          effectivePrompt: effectivePrompt,
          effectiveAttachments: effectiveAttachments,
        );
      } on DioException catch (error) {
        if (error.response?.statusCode != 400 ||
            thinkingEffort == LLMThinkingEffort.auto) {
          rethrow;
        }
        return post(
          LLMThinkingEffort.auto,
          effectivePrompt: effectivePrompt,
          effectiveAttachments: effectiveAttachments,
        );
      }
    }

    try {
      return await postWithEffort(prompt, attachments);
    } on DioException catch (error) {
      final binary = attachments.where((a) => a.hasBinaryBytes).toList();
      if (error.response?.statusCode == 400 &&
          binary.isNotEmpty &&
          binary.every((a) => a.hasText)) {
        final fallbackPrompt = [
          prompt,
          for (final a in binary)
            '参考台本原文件（${a.fileName}，仅作校对与翻译参考，请勿输出台本原文）：\n${a.textContent}',
        ].join('\n\n');
        return postWithEffort(fallbackPrompt, const []);
      }
      rethrow;
    }
  }

  static Map<String, dynamic> buildRequestData({
    required LLMApiProtocol protocol,
    required String model,
    required String prompt,
    required String text,
    LLMThinkingEffort thinkingEffort = LLMThinkingEffort.auto,
    int? maxTokens,
    List<ScriptAttachment> attachments = const [],
  }) {
    final budget = switch (thinkingEffort) {
      LLMThinkingEffort.low => 1024,
      LLMThinkingEffort.medium => 4096,
      LLMThinkingEffort.high => 10000,
      LLMThinkingEffort.auto || LLMThinkingEffort.none => null,
    };
    final binary = attachments.where((a) => a.hasBinaryBytes).toList();
    switch (protocol) {
      case LLMApiProtocol.chatCompletions:
        final Object userContent = binary.isEmpty
            ? text
            : [
                for (final a in binary)
                  if (a.mimeType.startsWith('image/'))
                    {
                      'type': 'image_url',
                      'image_url': {'url': a.dataUri},
                    }
                  else
                    {
                      'type': 'file',
                      'file': {
                        'filename': a.fileName,
                        'file_data': a.dataUri,
                      },
                    },
                {'type': 'text', 'text': text},
              ];
        return {
          'model': model,
          'messages': [
            {'role': 'system', 'content': prompt},
            {'role': 'user', 'content': userContent},
          ],
          if (budget == null) 'temperature': 0.3,
          if (thinkingEffort != LLMThinkingEffort.auto)
            'reasoning_effort': thinkingEffort.preferenceValue,
        };
      case LLMApiProtocol.responses:
        final Object input = binary.isEmpty
            ? text
            : [
                {
                  'role': 'user',
                  'content': [
                    for (final a in binary)
                      if (a.mimeType.startsWith('image/'))
                        {'type': 'input_image', 'image_url': a.dataUri}
                      else
                        {
                          'type': 'input_file',
                          'filename': a.fileName,
                          'file_data': a.dataUri,
                        },
                    {'type': 'input_text', 'text': text},
                  ],
                },
              ];
        return {
          'model': model,
          'instructions': prompt,
          'input': input,
          if (thinkingEffort != LLMThinkingEffort.auto)
            'reasoning': {'effort': thinkingEffort.preferenceValue},
        };
      case LLMApiProtocol.anthropic:
        final Object userContent = binary.isEmpty
            ? text
            : [
                for (final a in binary)
                  if (a.mimeType.startsWith('image/'))
                    {
                      'type': 'image',
                      'source': {
                        'type': 'base64',
                        'media_type': a.mimeType,
                        'data': a.base64Data,
                      },
                    }
                  else
                    {
                      'type': 'document',
                      'source': {
                        'type': 'base64',
                        'media_type': a.mimeType,
                        'data': a.base64Data,
                      },
                      'title': a.fileName,
                    },
                {'type': 'text', 'text': text},
              ];
        return {
          'model': model,
          'max_tokens': budget == null
              ? maxTokens ?? 4096
              : max(maxTokens ?? 8192, budget + 4096),
          'system': prompt,
          'messages': [
            {'role': 'user', 'content': userContent},
          ],
          if (budget == null) 'temperature': 0.3,
          if (budget != null)
            'thinking': {'type': 'enabled', 'budget_tokens': budget}
          else if (thinkingEffort == LLMThinkingEffort.none)
            'thinking': {'type': 'disabled'},
        };
    }
  }

  static Map<String, String> buildHeaders({
    required LLMApiProtocol protocol,
    required String apiKey,
  }) {
    switch (protocol) {
      case LLMApiProtocol.anthropic:
        return {
          if (apiKey.isNotEmpty) 'x-api-key': apiKey,
          'anthropic-version': '2023-06-01',
          'Content-Type': 'application/json',
        };
      case LLMApiProtocol.chatCompletions:
      case LLMApiProtocol.responses:
        return {
          if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
          'Content-Type': 'application/json',
        };
    }
  }

  static String? extractTranslatedText({
    required LLMApiProtocol protocol,
    required dynamic data,
  }) {
    if (data is! Map) return null;

    switch (protocol) {
      case LLMApiProtocol.chatCompletions:
        final choices = data['choices'];
        if (choices is! List || choices.isEmpty) return null;
        final choice = choices.first;
        final message = choice is Map ? choice['message'] : null;
        final content = message is Map ? message['content'] : null;
        if (content is String) return _nonEmptyTrimmed(content);
        if (content is List) {
          return _joinTextBlocks(content);
        }
        return null;
      case LLMApiProtocol.responses:
        final outputText = data['output_text'];
        if (outputText is String) return _nonEmptyTrimmed(outputText);

        final output = data['output'];
        if (output is! List) return null;
        final textBlocks = <dynamic>[];
        for (final item in output) {
          if (item is! Map || item['type'] != 'message') continue;
          final content = item['content'];
          if (content is List) textBlocks.addAll(content);
        }
        return _joinTextBlocks(textBlocks);
      case LLMApiProtocol.anthropic:
        return _joinTextBlocks(
          data['content'] is List
              ? data['content'] as List<dynamic>
              : const <dynamic>[],
        );
    }
  }

  static String? _joinTextBlocks(List<dynamic> blocks) {
    final parts = <String>[];
    for (final block in blocks) {
      if (block is! Map) continue;
      final text = block['text'];
      if (text is String && text.trim().isNotEmpty) {
        parts.add(text.trim());
      }
    }
    return parts.isEmpty ? null : parts.join('\n');
  }

  static String? _nonEmptyTrimmed(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
