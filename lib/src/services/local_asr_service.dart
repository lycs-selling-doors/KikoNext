import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../models/local_asr_models.dart';
import 'subtitle_library_service.dart';

class LocalAsrService {
  LocalAsrService._();

  static final LocalAsrService instance = LocalAsrService._();

  static const MethodChannel _methodChannel = MethodChannel(
    'com.kikonext.app/local_asr',
  );
  static const EventChannel _eventChannel = EventChannel(
    'com.kikonext.app/local_asr_events',
  );

  Stream<Map<Object?, Object?>>? _rawEventStream;

  bool get isSupported => Platform.isAndroid;

  Stream<Map<Object?, Object?>> get events {
    if (!isSupported) {
      return const Stream.empty();
    }
    _rawEventStream ??= _eventChannel
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .cast<Map<Object?, Object?>>();
    return _rawEventStream!;
  }

  Future<LocalAsrRuntimeInfo> getRuntimeInfo() async {
    if (!isSupported) return LocalAsrRuntimeInfo.unsupported();
    try {
      final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
        'getRuntimeInfo',
      );
      if (result == null) return LocalAsrRuntimeInfo.unsupported();
      return LocalAsrRuntimeInfo.fromMap(result);
    } on MissingPluginException {
      return LocalAsrRuntimeInfo.unsupported();
    }
  }

  Future<LocalAsrModelStatus> getModelStatus() async {
    if (!isSupported) return LocalAsrModelStatus.empty();
    final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'getModelStatus',
    );
    return result == null
        ? LocalAsrModelStatus.empty()
        : LocalAsrModelStatus.fromMap(result);
  }

  Future<LocalAsrModelStatus> startModelDownload({
    String? mirrorMode,
    String? customBaseUrl,
  }) async {
    final result = await _methodChannel
        .invokeMapMethod<Object?, Object?>('startModelDownload', {
          if (mirrorMode != null) 'mirrorMode': mirrorMode,
          if (customBaseUrl != null) 'customBaseUrl': customBaseUrl,
        });
    return result == null
        ? LocalAsrModelStatus.empty()
        : LocalAsrModelStatus.fromMap(result);
  }

  Future<bool> cancelModelDownload() async {
    if (!isSupported) return false;
    final res = await _methodChannel.invokeMethod<bool>('cancelModelDownload');
    return res ?? false;
  }

  Future<LocalAsrModelStatus> importModelFile({required String kind}) async {
    final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'importModelFile',
      {'kind': kind},
    );
    return result == null
        ? LocalAsrModelStatus.empty()
        : LocalAsrModelStatus.fromMap(result);
  }

  Future<LocalAsrModelStatus> deleteModel() async {
    final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'deleteModel',
    );
    return result == null
        ? LocalAsrModelStatus.empty()
        : LocalAsrModelStatus.fromMap(result);
  }

  Future<LocalAsrModelStatus> _modelCommand(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
      method,
      arguments,
    );
    if (result == null) return getModelStatus();
    return LocalAsrModelStatus.fromMap(result);
  }

  Future<LocalAsrModelStatus> selectModel(String modelId) =>
      _modelCommand('selectModel', {'modelId': modelId});

  Future<LocalAsrModelEntry> createCustomModel({
    required String displayName,
    required String format,
    String? customPrompt,
  }) async {
    final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'createCustomModel',
      {
        'displayName': displayName,
        'format': format,
        'customPrompt': customPrompt,
      },
    );
    if (result == null) throw StateError('createCustomModel returned null');
    return LocalAsrModelEntry.fromMap(result);
  }

  Future<LocalAsrModelStatus> importCustomModelFile({
    required String modelId,
    required String kind,
  }) => _modelCommand('importCustomModelFile', {
    'modelId': modelId,
    'kind': kind,
  });

  Future<LocalAsrModelStatus> deleteCustomModel(String modelId) =>
      _modelCommand('deleteCustomModel', {'modelId': modelId});

  Future<LocalAsrModelStatus> importCustomVadModel() =>
      _modelCommand('importCustomVadModel');

  Future<LocalAsrModelStatus> resetVadModel() => _modelCommand('resetVadModel');

  Future<LocalAsrSettings> getSettings() async {
    if (!isSupported) return const LocalAsrSettings();
    final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'getSettings',
    );
    return result == null
        ? const LocalAsrSettings()
        : LocalAsrSettings.fromMap(result);
  }

  Future<LocalAsrSettings> updateSettings(
    LocalAsrSettings settings, {
    Map<String, Object?>? changes,
  }) async {
    if (!isSupported) return settings;
    final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'updateSettings',
      changes ?? settings.toMap(),
    );
    return result == null ? settings : LocalAsrSettings.fromMap(result);
  }

  Future<LocalAsrSelfTestResult> runHardwareSelfTest() async {
    final result = await _methodChannel.invokeMapMethod<Object?, Object?>(
      'runHardwareSelfTest',
    );
    if (result == null) {
      return const LocalAsrSelfTestResult(
        ok: false,
        backend: '',
        offloadedLayers: 0,
        totalLayers: 0,
        loadMs: 0,
        message: 'Empty response',
      );
    }
    return LocalAsrSelfTestResult.fromMap(result);
  }

  Future<LocalAsrJob> enqueueTranscription({
    required String jobId,
    String? workId,
    required String trackId,
    required String trackTitle,
    required String sourceType,
    required String sourcePathOrUrl,
    Map<String, String>? headers,
    required String outputDir,
    required String outputBaseName,
    String? outputBaseNameOverride,
    int? previewMs,
  }) async {
    final result = await _methodChannel
        .invokeMapMethod<Object?, Object?>('enqueueTranscription', {
          'jobId': jobId,
          if (previewMs != null) 'previewMs': previewMs,
          'workId': workId,
          'trackId': trackId,
          'trackTitle': trackTitle,
          'sourceType': sourceType,
          'sourcePathOrUrl': sourcePathOrUrl,
          'headers': headers,
          'outputDir': outputDir,
          'outputBaseName': outputBaseNameOverride ?? outputBaseName,
        });
    if (result == null) {
      throw StateError('enqueueTranscription returned null');
    }
    return LocalAsrJob.fromMap(result);
  }

  Future<bool> pauseJob(String jobId) async {
    if (!isSupported) return false;
    return (await _methodChannel.invokeMethod<bool>('pauseJob', {
          'jobId': jobId,
        })) ??
        false;
  }

  Future<bool> resumeJob(String jobId) async {
    if (!isSupported) return false;
    return (await _methodChannel.invokeMethod<bool>('resumeJob', {
          'jobId': jobId,
        })) ??
        false;
  }

  Future<void> endPreview(String jobId) async {
    if (!isSupported) return;
    await _methodChannel.invokeMethod<bool>('endPreview', {'jobId': jobId});
  }

  Future<bool> cancelJob(String jobId) async {
    if (!isSupported) return false;
    return (await _methodChannel.invokeMethod<bool>('cancelJob', {
          'jobId': jobId,
        })) ??
        false;
  }

  Future<int> _bulkJobCommand(String method) async {
    if (!isSupported) return 0;
    return await _methodChannel.invokeMethod<int>(method) ?? 0;
  }

  Future<int> pauseAllJobs() => _bulkJobCommand('pauseAllJobs');
  Future<int> resumeAllJobs() => _bulkJobCommand('resumeAllJobs');
  Future<int> cancelPendingJobs() => _bulkJobCommand('cancelPendingJobs');

  Future<List<LocalAsrJob>> getJobs() async {
    if (!isSupported) return const [];
    final raw = await _methodChannel.invokeListMethod<Object?>('getJobs');
    if (raw == null) return const [];
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(LocalAsrJob.fromMap)
        .toList(growable: false);
  }

  Future<List<LocalAsrJob>> clearFinishedJobs() async {
    if (!isSupported) return const [];
    final raw = await _methodChannel.invokeListMethod<Object?>(
      'clearFinishedJobs',
    );
    if (raw == null) return const [];
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(LocalAsrJob.fromMap)
        .toList(growable: false);
  }

  Future<bool> unloadRuntime() async {
    if (!isSupported) return false;
    return (await _methodChannel.invokeMethod<bool>('unloadRuntime')) ?? false;
  }

  Future<List<LocalAsrLogEntry>> getLogs({int limit = 200}) async {
    if (!isSupported) return const [];
    final raw = await _methodChannel.invokeListMethod<Object?>('getLogs', {
      'limit': limit,
    });
    if (raw == null) return const [];
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(LocalAsrLogEntry.fromMap)
        .toList(growable: false);
  }

  Future<bool> clearLogs() async {
    if (!isSupported) return false;
    return (await _methodChannel.invokeMethod<bool>('clearLogs')) ?? false;
  }

  static Future<({String outputDir, String outputBaseName})>
  resolveSubtitleOutputTarget({int? workId, required String trackTitle}) async {
    final libraryDir =
        await SubtitleLibraryService.getSubtitleLibraryDirectory();
    final targetDir = workId != null
        ? Directory(
            p.join(
              libraryDir.path,
              SubtitleLibraryService.parsedFolderName,
              formatWorkFolderId(workId),
            ),
          )
        : Directory(
            p.join(libraryDir.path, SubtitleLibraryService.savedFolderName),
          );
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }
    return (
      outputDir: targetDir.path,
      outputBaseName: sanitizeOutputBaseName(trackTitle),
    );
  }

  static String formatWorkFolderId(int workId) {
    final raw = workId.toString();
    final padded = raw.length >= 6 ? raw : raw.padLeft(6, '0');
    return 'RJ$padded';
  }

  static String sanitizeOutputBaseName(String trackTitle) {
    final trimmed = trackTitle.trim();
    final dotIndex = trimmed.lastIndexOf('.');
    var stem = dotIndex > 0 ? trimmed.substring(0, dotIndex) : trimmed;
    stem = stem.replaceAll(RegExp(r'[\\/:*?"<>|\x00]'), '_').trim();
    return stem.isEmpty ? 'kikonext_subtitle' : stem;
  }
}
