import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../models/local_translate_models.dart';

class LocalTranslateService {
  LocalTranslateService._();

  static final LocalTranslateService instance = LocalTranslateService._();

  static const MethodChannel _methodChannel = MethodChannel(
    'com.kikonext.app/local_translate',
  );
  static const EventChannel _eventChannel = EventChannel(
    'com.kikonext.app/local_translate_events',
  );

  Stream<Map<Object?, Object?>>? _rawEventStream;

  bool get isSupported => Platform.isAndroid;

  Stream<Map<Object?, Object?>> get events {
    if (!isSupported) return const Stream.empty();
    _rawEventStream ??= _eventChannel
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .cast<Map<Object?, Object?>>();
    return _rawEventStream!;
  }

  Future<LocalTranslateStatus> getStatus() async {
    if (!isSupported) return LocalTranslateStatus.unsupported();
    try {
      final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
        'getStatus',
      );
      if (result == null) return LocalTranslateStatus.unsupported();
      return LocalTranslateStatus.fromMap(result);
    } on MissingPluginException {
      return LocalTranslateStatus.unsupported();
    }
  }

  Future<LocalTranslateStatus> selectModel(String modelId) async {
    final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'selectModel',
      {'modelId': modelId},
    );
    if (result == null) return getStatus();
    return LocalTranslateStatus.fromMap(result);
  }

  Future<LocalTranslateStatus> startModelDownload({
    String? modelId,
    String? mirrorMode,
    String? customBaseUrl,
  }) async {
    final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'startModelDownload',
      {
        if (modelId != null) 'modelId': modelId,
        if (mirrorMode != null) 'mirrorMode': mirrorMode,
        if (customBaseUrl != null) 'customBaseUrl': customBaseUrl,
      },
    );
    if (result == null) return getStatus();
    return LocalTranslateStatus.fromMap(result);
  }

  Future<LocalTranslateStatus> cancelModelDownload() async {
    final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'cancelModelDownload',
    );
    if (result == null) return getStatus();
    return LocalTranslateStatus.fromMap(result);
  }

  Future<LocalTranslateStatus> importModel({String? modelId}) async {
    final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'importModel',
      {if (modelId != null) 'modelId': modelId},
    );
    if (result == null) return getStatus();
    return LocalTranslateStatus.fromMap(result);
  }

  Future<LocalTranslateStatus> deleteModel(String modelId) async {
    final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'deleteModel',
      {'modelId': modelId},
    );
    if (result == null) return getStatus();
    return LocalTranslateStatus.fromMap(result);
  }

  Future<LocalTranslateStatus> updateSettings(
    LocalTranslateSettings settings,
  ) async {
    final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'updateSettings',
      settings.toMap(),
    );
    if (result == null) return getStatus();
    return LocalTranslateStatus.fromMap(result);
  }

  Future<LocalTranslateResult> translate(
    String text, {
    String? prevContext,
    bool? useGlossary,
  }) async {
    if (!isSupported) {
      throw UnsupportedError('本地 PLaMo 翻译仅支持 Android 设备');
    }
    final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'translate',
      {
        'text': text,
        if (prevContext != null && prevContext.trim().isNotEmpty)
          'prevContext': prevContext.trim(),
        if (useGlossary != null) 'useGlossary': useGlossary,
      },
    );
    if (result == null) {
      throw StateError('本地翻译未返回结果');
    }
    return LocalTranslateResult.fromMap(result);
  }

  Future<void> cancelActiveTranslation() async {
    if (!isSupported) return;
    try {
      await _methodChannel.invokeMethod<bool>('cancelActiveTranslation');
    } on MissingPluginException {
      // Ignore on unsupported hosts/tests.
    }
  }

  Future<List<PlamoGlossaryTerm>> matchGlossary(String text) async {
    if (!isSupported) return const [];
    final raw = await _methodChannel.invokeListMethod<Object?>(
      'matchGlossary',
      {'text': text},
    );
    if (raw == null) return const [];
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(PlamoGlossaryTerm.fromMap)
        .toList(growable: false);
  }

  Future<List<PlamoGlossaryTerm>> getGlossaryTerms({
    String? query,
    int limit = 600,
  }) async {
    if (!isSupported) return const [];
    final raw = await _methodChannel.invokeListMethod<Object?>(
      'getGlossaryTerms',
      {if (query != null) 'query': query, 'limit': limit},
    );
    if (raw == null) return const [];
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(PlamoGlossaryTerm.fromMap)
        .toList(growable: false);
  }

  Future<LocalTranslateSelfTestResult> runSelfTest() async {
    final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'runSelfTest',
    );
    if (result == null) {
      throw StateError('本地翻译自检未返回结果');
    }
    return LocalTranslateSelfTestResult.fromMap(result);
  }

  Future<void> unloadRuntime() async {
    if (!isSupported) return;
    await _methodChannel.invokeMethod<bool>('unloadRuntime');
  }

  Future<List<LocalTranslateLogEntry>> getLogs({int limit = 200}) async {
    if (!isSupported) return const [];
    final raw = await _methodChannel.invokeListMethod<Object?>('getLogs', {
      'limit': limit,
    });
    if (raw == null) return const [];
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(LocalTranslateLogEntry.fromMap)
        .toList(growable: false);
  }

  Future<void> clearLogs() async {
    if (!isSupported) return;
    await _methodChannel.invokeMethod<bool>('clearLogs');
  }
}
