import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/local_translate_models.dart';
import '../services/local_translate_service.dart';

class LocalTranslateState {
  const LocalTranslateState({
    required this.status,
    this.logs = const [],
    this.isLoading = true,
    this.isBusy = false,
    this.isRunningSelfTest = false,
    this.lastSelfTest,
    this.errorMessage,
  });

  final LocalTranslateStatus status;
  final List<LocalTranslateLogEntry> logs;
  final bool isLoading;
  final bool isBusy;
  final bool isRunningSelfTest;
  final LocalTranslateSelfTestResult? lastSelfTest;
  final String? errorMessage;

  factory LocalTranslateState.initial() =>
      LocalTranslateState(status: LocalTranslateStatus.unsupported());

  LocalTranslateState copyWith({
    LocalTranslateStatus? status,
    List<LocalTranslateLogEntry>? logs,
    bool? isLoading,
    bool? isBusy,
    bool? isRunningSelfTest,
    LocalTranslateSelfTestResult? lastSelfTest,
    bool clearSelfTest = false,
    String? errorMessage,
    bool clearError = false,
  }) => LocalTranslateState(
    status: status ?? this.status,
    logs: logs ?? this.logs,
    isLoading: isLoading ?? this.isLoading,
    isBusy: isBusy ?? this.isBusy,
    isRunningSelfTest: isRunningSelfTest ?? this.isRunningSelfTest,
    lastSelfTest: clearSelfTest ? null : (lastSelfTest ?? this.lastSelfTest),
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
  );
}

class LocalTranslateNotifier extends StateNotifier<LocalTranslateState> {
  LocalTranslateNotifier({LocalTranslateService? service})
    : _service = service ?? LocalTranslateService.instance,
      super(LocalTranslateState.initial()) {
    _listen();
    unawaited(refreshAll());
  }

  final LocalTranslateService _service;
  StreamSubscription<Map<Object?, Object?>>? _sub;

  void _listen() {
    if (!_service.isSupported) return;
    _sub = _service.events.listen((event) {
      if (!mounted) return;
      final type = event['type']?.toString();
      if (type == 'status_update') {
        final raw = event['status'];
        if (raw is Map<Object?, Object?>) {
          state = state.copyWith(
            status: LocalTranslateStatus.fromMap(raw),
            isLoading: false,
          );
        }
      } else if (type == 'log') {
        final raw = event['entry'];
        if (raw is Map<Object?, Object?>) {
          final entry = LocalTranslateLogEntry.fromMap(raw);
          final next = [...state.logs, entry];
          state = state.copyWith(
            logs: next.length > 300 ? next.sublist(next.length - 300) : next,
          );
        }
      }
    });
  }

  Future<void> refreshAll() async {
    try {
      final status = await _service.getStatus();
      final logs = status.runtime.supported
          ? await _service.getLogs(limit: 200)
          : const <LocalTranslateLogEntry>[];
      if (!mounted) return;
      state = state.copyWith(
        status: status,
        logs: logs,
        isLoading: false,
        clearError: true,
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(isLoading: false, errorMessage: '$e');
    }
  }

  Future<void> selectModel(String modelId) async {
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final status = await _service.selectModel(modelId);
      if (!mounted) return;
      state = state.copyWith(
        status: status,
        isBusy: false,
        clearSelfTest: true,
      );
    } on PlatformException catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        isBusy: false,
        errorMessage: e.message ?? '切换模型失败',
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(isBusy: false, errorMessage: '$e');
    }
  }

  Future<bool> startModelDownload({
    String? modelId,
    String? mirrorMode,
    String? customBaseUrl,
  }) async {
    state = state.copyWith(clearError: true);
    try {
      final status = await _service.startModelDownload(
        modelId: modelId,
        mirrorMode: mirrorMode,
        customBaseUrl: customBaseUrl,
      );
      if (!mounted) return false;
      state = state.copyWith(status: status, clearSelfTest: true);
      return true;
    } on PlatformException catch (e) {
      if (!mounted) return false;
      state = state.copyWith(errorMessage: e.message ?? '启动模型下载失败');
      return false;
    } catch (e) {
      if (!mounted) return false;
      state = state.copyWith(errorMessage: '$e');
      return false;
    }
  }

  Future<void> cancelModelDownload() async {
    try {
      final status = await _service.cancelModelDownload();
      if (!mounted) return;
      state = state.copyWith(status: status);
    } on PlatformException catch (e) {
      if (!mounted) return;
      state = state.copyWith(errorMessage: e.message ?? '取消下载失败');
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(errorMessage: '$e');
    }
  }

  Future<bool> importModel({String? modelId}) async {
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final status = await _service.importModel(modelId: modelId);
      if (!mounted) return false;
      state = state.copyWith(
        status: status,
        isBusy: false,
        clearSelfTest: true,
      );
      return true;
    } on PlatformException catch (e) {
      if (!mounted) return false;
      if (e.code == 'CANCELLED') {
        state = state.copyWith(isBusy: false);
        return false;
      }
      state = state.copyWith(
        isBusy: false,
        errorMessage: e.message ?? '导入 GGUF 模型失败',
      );
      return false;
    } catch (e) {
      if (!mounted) return false;
      state = state.copyWith(isBusy: false, errorMessage: '$e');
      return false;
    }
  }

  Future<void> deleteModel(String modelId) async {
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final status = await _service.deleteModel(modelId);
      if (!mounted) return;
      state = state.copyWith(
        status: status,
        isBusy: false,
        clearSelfTest: true,
      );
    } on PlatformException catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        isBusy: false,
        errorMessage: e.message ?? '移除模型失败',
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(isBusy: false, errorMessage: '$e');
    }
  }

  Future<void> updateSettings(LocalTranslateSettings next) async {
    state = state.copyWith(clearError: true);
    try {
      final status = await _service.updateSettings(next);
      if (!mounted) return;
      state = state.copyWith(status: status);
    } on PlatformException catch (e) {
      if (!mounted) return;
      state = state.copyWith(errorMessage: e.message ?? '更新设置失败');
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(errorMessage: '$e');
    }
  }

  Future<LocalTranslateSelfTestResult?> runSelfTest() async {
    state = state.copyWith(isRunningSelfTest: true, clearError: true);
    try {
      final result = await _service.runSelfTest();
      final status = await _service.getStatus();
      if (!mounted) return result;
      state = state.copyWith(
        status: status,
        isRunningSelfTest: false,
        lastSelfTest: result,
      );
      return result;
    } on PlatformException catch (e) {
      if (!mounted) return null;
      state = state.copyWith(
        isRunningSelfTest: false,
        errorMessage: e.message ?? '端侧自检失败',
      );
      return null;
    } catch (e) {
      if (!mounted) return null;
      state = state.copyWith(isRunningSelfTest: false, errorMessage: '$e');
      return null;
    }
  }

  Future<void> unloadRuntime() async {
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      await _service.unloadRuntime();
      final status = await _service.getStatus();
      if (!mounted) return;
      state = state.copyWith(status: status, isBusy: false);
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(isBusy: false, errorMessage: '$e');
    }
  }

  Future<void> clearLogs() async {
    await _service.clearLogs();
    if (!mounted) return;
    state = state.copyWith(logs: const []);
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }
}

final localTranslateProvider =
    StateNotifierProvider<LocalTranslateNotifier, LocalTranslateState>(
      (ref) => LocalTranslateNotifier(),
    );
