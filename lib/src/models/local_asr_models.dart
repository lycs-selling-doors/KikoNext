List<int> _cpuIds(Object? value) =>
    (value as List?)?.whereType<int>().toList(growable: false) ?? const [];

class CpuCoreInfo {
  const CpuCoreInfo({
    required this.id,
    required this.cluster,
    required this.capacity,
    required this.maxFreqKhz,
    required this.allowed,
  });

  final int id;
  final String cluster;
  final int capacity;
  final int maxFreqKhz;
  final bool allowed;

  factory CpuCoreInfo.fromMap(Map<Object?, Object?> map) => CpuCoreInfo(
    id: (map['id'] as num?)?.toInt() ?? 0,
    cluster: map['cluster']?.toString() ?? '',
    capacity: (map['capacity'] as num?)?.toInt() ?? 0,
    maxFreqKhz: (map['maxFreqKhz'] as num?)?.toInt() ?? 0,
    allowed: map['allowed'] == true,
  );
}

class CpuTopologyInfo {
  const CpuTopologyInfo({
    this.cores = const [],
    this.littleCoreIds = const [],
    this.little2MaskHex,
    this.allowedCoreIds = const [],
    this.tasksetAvailable = false,
  });

  final List<CpuCoreInfo> cores;
  final List<int> littleCoreIds;
  final String? little2MaskHex;
  final List<int> allowedCoreIds;
  final bool tasksetAvailable;

  factory CpuTopologyInfo.fromMap(Map<Object?, Object?> map) => CpuTopologyInfo(
    cores:
        (map['cores'] as List?)
            ?.whereType<Map<Object?, Object?>>()
            .map(CpuCoreInfo.fromMap)
            .toList(growable: false) ??
        const [],
    littleCoreIds: _cpuIds(map['littleCoreIds']),
    little2MaskHex: map['little2MaskHex']?.toString(),
    allowedCoreIds: _cpuIds(map['allowedCoreIds']),
    tasksetAvailable: map['tasksetAvailable'] == true,
  );
}

class LocalAsrRuntimeInfo {
  const LocalAsrRuntimeInfo({
    required this.flavor,
    required this.cpuOnly,
    required this.runtimeLabel,
    required this.vadModelReady,
    required this.vadModelSha256,
    required this.supportedBackends,
    this.activeBackend,
    this.activeModelId,
    this.cpuTopology = const CpuTopologyInfo(),
    this.activeAffinityMask,
    required this.modelLoaded,
    required this.htpVerified,
    this.htpProbeMessage,
    this.supported = true,
  });

  final String flavor;
  final bool cpuOnly;
  final String runtimeLabel;
  final bool vadModelReady;
  final String vadModelSha256;
  final List<String> supportedBackends;
  final String? activeBackend;
  final String? activeModelId;
  final CpuTopologyInfo cpuTopology;
  final String? activeAffinityMask;
  final bool modelLoaded;
  final bool htpVerified;
  final String? htpProbeMessage;
  final bool supported;

  factory LocalAsrRuntimeInfo.unsupported() => const LocalAsrRuntimeInfo(
    flavor: 'unsupported',
    cpuOnly: true,
    runtimeLabel: 'Android only',
    vadModelReady: false,
    vadModelSha256: '',
    supportedBackends: [],
    modelLoaded: false,
    htpVerified: false,
    supported: false,
  );

  factory LocalAsrRuntimeInfo.fromMap(Map<Object?, Object?> map) {
    final rawBackends = map['supportedBackends'];
    final backends = rawBackends is List
        ? rawBackends.map((e) => e.toString()).toList(growable: false)
        : const <String>['CPU'];
    return LocalAsrRuntimeInfo(
      flavor: map['flavor']?.toString() ?? 'cpu',
      cpuOnly: map['cpuOnly'] == true,
      runtimeLabel: map['runtimeLabel']?.toString() ?? '',
      vadModelReady: map['vadModelReady'] == true,
      vadModelSha256: map['vadModelSha256']?.toString() ?? '',
      supportedBackends: backends,
      activeBackend: map['activeBackend']?.toString(),
      activeModelId: map['activeModelId']?.toString(),
      cpuTopology: CpuTopologyInfo.fromMap(
        (map['cpuTopology'] as Map<Object?, Object?>?) ?? const {},
      ),
      activeAffinityMask: map['activeAffinityMask']?.toString(),
      modelLoaded: map['modelLoaded'] == true,
      htpVerified: map['htpVerified'] == true,
      htpProbeMessage: map['htpProbeMessage']?.toString(),
      supported: true,
    );
  }
}

class LocalAsrFileInfo {
  const LocalAsrFileInfo({
    required this.name,
    required this.size,
    required this.sha256,
    required this.installed,
  });

  final String name;
  final int size;
  final String sha256;
  final bool installed;

  factory LocalAsrFileInfo.fromMap(Map<Object?, Object?> map) {
    return LocalAsrFileInfo(
      name: map['name']?.toString() ?? '',
      size: (map['size'] as num?)?.toInt() ?? 0,
      sha256: map['sha256']?.toString() ?? '',
      installed: map['installed'] == true,
    );
  }
}

LocalAsrFileInfo? _modelFile(Object? value) =>
    value is Map<Object?, Object?> ? LocalAsrFileInfo.fromMap(value) : null;

class LocalAsrModelEntry {
  const LocalAsrModelEntry({
    required this.id,
    required this.displayName,
    required this.format,
    required this.builtin,
    required this.installed,
    required this.mainFileName,
    required this.mainSize,
    this.mainSha256,
    this.mmprojFileName,
    required this.mmprojSize,
    this.mmprojSha256,
    this.tokensFileName,
    this.cmvnFileName,
    this.customPrompt,
    this.downloadBaseUrl,
    this.repoPath,
    required this.tensorMetadata,
    this.mainFile,
    this.mmprojFile,
    this.tokensFile,
    this.cmvnFile,
  });

  final String id;
  final String displayName;
  final String format;
  final bool builtin;
  final bool installed;
  final String mainFileName;
  final int mainSize;
  final String? mainSha256;
  final String? mmprojFileName;
  final int mmprojSize;
  final String? mmprojSha256;
  final String? tokensFileName;
  final String? cmvnFileName;
  final String? customPrompt;
  final String? downloadBaseUrl;
  final String? repoPath;
  final Map<Object?, Object?> tensorMetadata;
  final LocalAsrFileInfo? mainFile;
  final LocalAsrFileInfo? mmprojFile;
  final LocalAsrFileInfo? tokensFile;
  final LocalAsrFileInfo? cmvnFile;

  factory LocalAsrModelEntry.fromMap(Map<Object?, Object?> map) =>
      LocalAsrModelEntry(
        id: map['id']?.toString() ?? '',
        displayName: map['displayName']?.toString() ?? '',
        format: map['format']?.toString() ?? 'gguf',
        builtin: map['builtin'] == true,
        installed: map['installed'] == true,
        mainFileName: map['mainFileName']?.toString() ?? '',
        mainSize: (map['mainSize'] as num?)?.toInt() ?? -1,
        mainSha256: map['mainSha256']?.toString(),
        mmprojFileName: map['mmprojFileName']?.toString(),
        mmprojSize: (map['mmprojSize'] as num?)?.toInt() ?? -1,
        mmprojSha256: map['mmprojSha256']?.toString(),
        tokensFileName: map['tokensFileName']?.toString(),
        cmvnFileName: map['cmvnFileName']?.toString(),
        customPrompt: map['customPrompt']?.toString(),
        downloadBaseUrl: map['downloadBaseUrl']?.toString(),
        repoPath: map['repoPath']?.toString(),
        tensorMetadata:
            (map['tensorMetadata'] as Map<Object?, Object?>?) ?? const {},
        mainFile: _modelFile(map['mainFile']),
        mmprojFile: _modelFile(map['mmprojFile']),
        tokensFile: _modelFile(map['tokensFile']),
        cmvnFile: _modelFile(map['cmvnFile']),
      );
}

class LocalAsrModelStatus {
  static const nanoW8 = 'transcribe2-nano-galgame-w8';
  static const nanoW4 = 'transcribe2-nano-galgame-w4';
  bool get isNanoRelease => modelId == nanoW8 || modelId == nanoW4;

  const LocalAsrModelStatus({
    required this.modelId,
    required this.displayName,
    required this.installed,
    required this.downloading,
    required this.downloadProgress,
    required this.downloadedBytes,
    required this.totalBytes,
    this.currentFile,
    this.error,
    required this.mainFile,
    required this.mmprojFile,
    required this.mirrorMode,
    this.customBaseUrl,
    this.models = const [],
    this.vadCustomInstalled = false,
    this.format = 'gguf',
    this.tokensFile,
    this.cmvnFile,
  });

  final String modelId;
  final String displayName;
  final bool installed;
  final bool downloading;
  final double downloadProgress;
  final int downloadedBytes;
  final int totalBytes;
  final String? currentFile;
  final String? error;
  final LocalAsrFileInfo mainFile;
  final LocalAsrFileInfo mmprojFile;
  final String mirrorMode;
  final String? customBaseUrl;
  final List<LocalAsrModelEntry> models;
  final bool vadCustomInstalled;
  final String format;
  final LocalAsrFileInfo? tokensFile;
  final LocalAsrFileInfo? cmvnFile;
  String get activeModelId => modelId;

  factory LocalAsrModelStatus.empty() => const LocalAsrModelStatus(
    modelId: 'qwen3-asr-0.6b-ja-anime-galgame-q8_0',
    displayName: 'Qwen3-ASR-0.6B JA-Anime-Galgame (Q8_0)',
    installed: false,
    downloading: false,
    downloadProgress: 0,
    downloadedBytes: 0,
    totalBytes: 853837568,
    mainFile: LocalAsrFileInfo(
      name: 'Qwen3-ASR-0.6B-JA-Anime-Galgame.Q8_0.gguf',
      size: 639444224,
      sha256:
          'ee51bec821198866c6ccff88af6d949e2b15a97ede0690064aed41efe14bc1fd',
      installed: false,
    ),
    mmprojFile: LocalAsrFileInfo(
      name: 'Qwen3-ASR-0.6B-JA-Anime-Galgame.mmproj-Q8_0.gguf',
      size: 214393344,
      sha256:
          '5bd069c09f60f089377dd7efcdf940ad50509ae4c527b062aac7ce83b4d19d74',
      installed: false,
    ),
    mirrorMode: 'huggingface',
  );

  factory LocalAsrModelStatus.fromMap(Map<Object?, Object?> map) {
    final mainMap = map['mainFile'] as Map<Object?, Object?>?;
    final mmprojMap = map['mmprojFile'] as Map<Object?, Object?>?;
    return LocalAsrModelStatus(
      modelId:
          (map['activeModelId'] ?? map['modelId'])?.toString() ??
          'qwen3-asr-0.6b-ja-anime-galgame-q8_0',
      displayName:
          map['displayName']?.toString() ??
          'Qwen3-ASR-0.6B JA-Anime-Galgame (Q8_0)',
      installed: map['installed'] == true,
      downloading: map['downloading'] == true,
      downloadProgress: (map['downloadProgress'] as num?)?.toDouble() ?? 0.0,
      downloadedBytes: (map['downloadedBytes'] as num?)?.toInt() ?? 0,
      totalBytes: (map['totalBytes'] as num?)?.toInt() ?? 853837568,
      currentFile: map['currentFile']?.toString(),
      error: map['error']?.toString(),
      mainFile: mainMap != null
          ? LocalAsrFileInfo.fromMap(mainMap)
          : LocalAsrModelStatus.empty().mainFile,
      mmprojFile: mmprojMap != null
          ? LocalAsrFileInfo.fromMap(mmprojMap)
          : LocalAsrModelStatus.empty().mmprojFile,
      mirrorMode: map['mirrorMode']?.toString() ?? 'huggingface',
      customBaseUrl: map['customBaseUrl']?.toString(),
      models:
          (map['models'] as List?)
              ?.whereType<Map<Object?, Object?>>()
              .map(LocalAsrModelEntry.fromMap)
              .toList(growable: false) ??
          const [],
      vadCustomInstalled: map['vadCustomInstalled'] == true,
      format: map['format']?.toString() ?? 'gguf',
      tokensFile: _modelFile(map['tokensFile']),
      cmvnFile: _modelFile(map['cmvnFile']),
    );
  }
}

class LocalAsrSettings {
  const LocalAsrSettings({
    this.backendMode = 'auto',
    this.performancePreset = 'balanced',
    this.rtfWatchdogEnabled = true,
    this.rtfManualLimit,
    this.autoSaveToSubtitleLibrary = true,
    this.idleUnloadMinutes = 5,
    this.mirrorMode = 'huggingface',
    this.customBaseUrl,
    this.cpuAffinityMode = 'auto',
    this.customCpuCores = const [],
    this.customCpuMask,
    this.customThreads,
    this.batchSize = 512,
    this.ubatchSize,
    this.contextSize = 2048,
    this.maxTokens = 256,
    this.customNice,
    this.customBulkGapMillis,
    this.activeModelId = 'qwen3-asr-0.6b-ja-anime-galgame-q8_0',
    this.customVadPath,
  });

  final String backendMode;
  final String performancePreset;
  final bool rtfWatchdogEnabled;
  final double? rtfManualLimit;
  final bool autoSaveToSubtitleLibrary;
  final int idleUnloadMinutes;
  final String mirrorMode;
  final String? customBaseUrl;
  final String cpuAffinityMode;
  final List<int> customCpuCores;
  final String? customCpuMask;
  final int? customThreads;
  final int batchSize;
  final int? ubatchSize;
  final int contextSize;
  final int maxTokens;
  final int? customNice;
  final int? customBulkGapMillis;
  final String activeModelId;
  final String? customVadPath;

  factory LocalAsrSettings.fromMap(Map<Object?, Object?> map) {
    return LocalAsrSettings(
      backendMode: map['backendMode']?.toString() ?? 'auto',
      performancePreset: map['performancePreset']?.toString() ?? 'balanced',
      rtfWatchdogEnabled: map['rtfWatchdogEnabled'] != false,
      rtfManualLimit: (map['rtfManualLimit'] as num?)?.toDouble(),
      autoSaveToSubtitleLibrary: map['autoSaveToSubtitleLibrary'] != false,
      idleUnloadMinutes: (map['idleUnloadMinutes'] as num?)?.toInt() ?? 5,
      mirrorMode: map['mirrorMode']?.toString() ?? 'huggingface',
      customBaseUrl: map['customBaseUrl']?.toString(),
      cpuAffinityMode: map['cpuAffinityMode']?.toString() ?? 'auto',
      customCpuCores: _cpuIds(map['customCpuCores']),
      customCpuMask: map['customCpuMask']?.toString(),
      customThreads: (map['customThreads'] as num?)?.toInt(),
      batchSize: (map['batchSize'] as num?)?.toInt() ?? 512,
      ubatchSize: (map['ubatchSize'] as num?)?.toInt(),
      contextSize: (map['contextSize'] as num?)?.toInt() ?? 2048,
      maxTokens: (map['maxTokens'] as num?)?.toInt() ?? 256,
      customNice: (map['customNice'] as num?)?.toInt(),
      customBulkGapMillis: (map['customBulkGapMillis'] as num?)?.toInt(),
      activeModelId:
          map['activeModelId']?.toString() ??
          'qwen3-asr-0.6b-ja-anime-galgame-q8_0',
      customVadPath: map['customVadPath']?.toString(),
    );
  }

  Map<String, Object?> toMap() => {
    'backendMode': backendMode,
    'performancePreset': performancePreset,
    'rtfWatchdogEnabled': rtfWatchdogEnabled,
    'rtfManualLimit': rtfManualLimit,
    'autoSaveToSubtitleLibrary': autoSaveToSubtitleLibrary,
    'idleUnloadMinutes': idleUnloadMinutes,
    'mirrorMode': mirrorMode,
    'customBaseUrl': customBaseUrl,
    'cpuAffinityMode': cpuAffinityMode,
    'customCpuCores': customCpuCores,
    'customCpuMask': customCpuMask,
    'customThreads': customThreads,
    'batchSize': batchSize,
    'ubatchSize': ubatchSize,
    'contextSize': contextSize,
    'maxTokens': maxTokens,
    'customNice': customNice,
    'customBulkGapMillis': customBulkGapMillis,
    'activeModelId': activeModelId,
    'customVadPath': customVadPath,
  };

  LocalAsrSettings copyWith({
    String? backendMode,
    String? performancePreset,
    bool? rtfWatchdogEnabled,
    double? rtfManualLimit,
    bool clearRtfManualLimit = false,
    bool? autoSaveToSubtitleLibrary,
    int? idleUnloadMinutes,
    String? mirrorMode,
    String? customBaseUrl,
  }) {
    return LocalAsrSettings(
      backendMode: backendMode ?? this.backendMode,
      performancePreset: performancePreset ?? this.performancePreset,
      rtfWatchdogEnabled: rtfWatchdogEnabled ?? this.rtfWatchdogEnabled,
      rtfManualLimit: clearRtfManualLimit
          ? null
          : (rtfManualLimit ?? this.rtfManualLimit),
      autoSaveToSubtitleLibrary:
          autoSaveToSubtitleLibrary ?? this.autoSaveToSubtitleLibrary,
      idleUnloadMinutes: idleUnloadMinutes ?? this.idleUnloadMinutes,
      mirrorMode: mirrorMode ?? this.mirrorMode,
      customBaseUrl: customBaseUrl ?? this.customBaseUrl,
      cpuAffinityMode: cpuAffinityMode,
      customCpuCores: customCpuCores,
      customCpuMask: customCpuMask,
      customThreads: customThreads,
      batchSize: batchSize,
      ubatchSize: ubatchSize,
      contextSize: contextSize,
      maxTokens: maxTokens,
      customNice: customNice,
      customBulkGapMillis: customBulkGapMillis,
      activeModelId: activeModelId,
      customVadPath: customVadPath,
    );
  }
}

class LocalAsrSelfTestResult {
  const LocalAsrSelfTestResult({
    this.modelId,
    required this.ok,
    required this.backend,
    required this.offloadedLayers,
    required this.totalLayers,
    required this.loadMs,
    required this.message,
  });

  final bool ok;
  final String backend;
  final String? modelId;
  final int offloadedLayers;
  final int totalLayers;
  final int loadMs;
  final String message;

  factory LocalAsrSelfTestResult.fromMap(Map<Object?, Object?> map) {
    return LocalAsrSelfTestResult(
      modelId: map["modelId"]?.toString(),
      ok: map['ok'] == true,
      backend: map['backend']?.toString() ?? '',
      offloadedLayers: (map['offloadedLayers'] as num?)?.toInt() ?? 0,
      totalLayers: (map['totalLayers'] as num?)?.toInt() ?? 0,
      loadMs: (map['loadMs'] as num?)?.toInt() ?? 0,
      message: map['message']?.toString() ?? '',
    );
  }
}

class LocalAsrJob {
  const LocalAsrJob({
    required this.jobId,
    this.workId,
    required this.trackId,
    required this.trackTitle,
    required this.stage,
    required this.progress,
    required this.completedClips,
    required this.totalClips,
    this.latestRtf,
    this.avgRtf,
    this.backend,
    this.modelId,
    this.modelName,
    this.lrcPath,
    this.vttPath,
    this.error,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final String jobId;
  final String? workId;
  final String trackId;
  final String trackTitle;
  final String stage;
  final double progress;
  final int completedClips;
  final int totalClips;
  final double? latestRtf;
  final double? avgRtf;
  final String? backend;
  final String? modelId;
  final String? modelName;
  final String? lrcPath;
  final String? vttPath;
  final String? error;
  final int createdAtMs;
  final int updatedAtMs;

  bool get isRunning => isActive && stage != 'queued';

  bool get isActive =>
      stage == 'queued' ||
      stage == 'downloading_audio' ||
      stage == 'decoding_stereo' ||
      stage == 'vad_segmenting' ||
      stage == 'loading_model' ||
      stage == 'transcribing' ||
      stage == 'recovering' ||
      stage == 'writing_subtitles';

  bool get isCompleted => stage == 'completed';
  bool get isPaused => stage == 'paused';
  bool get isFailed => stage == 'failed';

  int get displayBucket {
    if (isRunning) return 0;
    if (stage == 'queued') return 1;
    if (isPaused) return 2;
    return 3;
  }

  /// Sorts ASR jobs for UI display:
  /// 0) currently processing jobs pinned at the very top,
  /// 1) queued jobs in FIFO order,
  /// 2) paused jobs newest-first,
  /// 3) completed/failed/cancelled jobs newest-first.
  static List<LocalAsrJob> sortForDisplay(Iterable<LocalAsrJob> jobs) {
    final list = jobs.toList(growable: false);
    list.sort((a, b) {
      final bucket = a.displayBucket.compareTo(b.displayBucket);
      if (bucket != 0) return bucket;
      if (a.displayBucket == 1) {
        return a.createdAtMs.compareTo(b.createdAtMs);
      }
      final updated = b.updatedAtMs.compareTo(a.updatedAtMs);
      if (updated != 0) return updated;
      return b.createdAtMs.compareTo(a.createdAtMs);
    });
    return list;
  }

  factory LocalAsrJob.fromMap(Map<Object?, Object?> map) {
    return LocalAsrJob(
      jobId: map['jobId']?.toString() ?? '',
      workId: map['workId']?.toString(),
      trackId: map['trackId']?.toString() ?? '',
      trackTitle: map['trackTitle']?.toString() ?? '',
      stage: map['stage']?.toString() ?? 'queued',
      progress: (map['progress'] as num?)?.toDouble() ?? 0.0,
      completedClips: (map['completedClips'] as num?)?.toInt() ?? 0,
      totalClips: (map['totalClips'] as num?)?.toInt() ?? 0,
      latestRtf: (map['latestRtf'] as num?)?.toDouble(),
      avgRtf: (map['avgRtf'] as num?)?.toDouble(),
      backend: map['backend']?.toString(),
      modelId: map['modelId']?.toString(),
      modelName: map['modelName']?.toString(),
      lrcPath: map['lrcPath']?.toString(),
      vttPath: map['vttPath']?.toString(),
      error: map['error']?.toString(),
      createdAtMs: (map['createdAtMs'] as num?)?.toInt() ?? 0,
      updatedAtMs: (map['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class LocalAsrSegmentEvent {
  const LocalAsrSegmentEvent({
    required this.jobId,
    required this.trackId,
    required this.startMs,
    required this.endMs,
    required this.text,
    required this.channel,
    required this.rtf,
  });

  final String jobId;
  final String trackId;
  final double startMs;
  final double endMs;
  final String text;
  final String channel;
  final double rtf;

  factory LocalAsrSegmentEvent.fromMap(Map<Object?, Object?> map) {
    return LocalAsrSegmentEvent(
      jobId: map['jobId']?.toString() ?? '',
      trackId: map['trackId']?.toString() ?? '',
      startMs: (map['startMs'] as num?)?.toDouble() ?? 0.0,
      endMs: (map['endMs'] as num?)?.toDouble() ?? 0.0,
      text: map['text']?.toString() ?? '',
      channel: map['channel']?.toString() ?? 'mid',
      rtf: (map['rtf'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class LocalAsrLogEntry {
  const LocalAsrLogEntry({
    required this.timestampMs,
    required this.level,
    required this.component,
    required this.message,
  });

  final int timestampMs;
  final String level;
  final String component;
  final String message;

  factory LocalAsrLogEntry.fromMap(Map<Object?, Object?> map) {
    return LocalAsrLogEntry(
      timestampMs: (map['timestampMs'] as num?)?.toInt() ?? 0,
      level: map['level']?.toString() ?? 'INFO',
      component: map['component']?.toString() ?? 'ASR',
      message: map['message']?.toString() ?? '',
    );
  }
}
