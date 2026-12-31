class PlamoGlossaryTerm {
  const PlamoGlossaryTerm({required this.ja, required this.zh});

  final String ja;
  final String zh;

  factory PlamoGlossaryTerm.fromMap(Map<Object?, Object?> map) =>
      PlamoGlossaryTerm(
        ja: map['ja']?.toString() ?? '',
        zh: map['zh']?.toString() ?? '',
      );
}

class LocalTranslateModelEntry {
  static const String model08bId = 'plamo3-0.8b-asmr-v2';
  static const String model2bId = 'plamo3-2b-asmr-v2';

  const LocalTranslateModelEntry({
    required this.id,
    required this.displayName,
    required this.subtitle,
    required this.fileName,
    this.repoPath = '',
    required this.expectedSize,
    required this.expectedSha256,
    required this.recommended,
    required this.installed,
    required this.verified,
    required this.actualSize,
    this.partialBytes = 0,
  });

  final String id;
  final String displayName;
  final String subtitle;
  final String fileName;
  final String repoPath;
  final int expectedSize;
  final String expectedSha256;
  final bool recommended;
  final bool installed;
  final bool verified;
  final int actualSize;
  final int partialBytes;

  factory LocalTranslateModelEntry.fromMap(Map<Object?, Object?> map) =>
      LocalTranslateModelEntry(
        id: map['id']?.toString() ?? '',
        displayName: map['displayName']?.toString() ?? '',
        subtitle: map['subtitle']?.toString() ?? '',
        fileName: map['fileName']?.toString() ?? '',
        repoPath: map['repoPath']?.toString() ?? '',
        expectedSize: (map['expectedSize'] as num?)?.toInt() ?? 0,
        expectedSha256: map['expectedSha256']?.toString() ?? '',
        recommended: map['recommended'] == true,
        installed: map['installed'] == true,
        verified: map['verified'] == true,
        actualSize: (map['actualSize'] as num?)?.toInt() ?? 0,
        partialBytes: (map['partialBytes'] as num?)?.toInt() ?? 0,
      );
}

class LocalTranslateRuntimeInfo {
  const LocalTranslateRuntimeInfo({
    required this.flavor,
    this.cpuOnly = true,
    required this.runtimeLabel,
    this.supportedBackends = const ['CPU'],
    this.activeBackend,
    this.offloadedLayers = 0,
    this.totalLayers = 0,
    this.htpVerified = false,
    this.htpProbeMessage,
    required this.modelLoaded,
    this.loadedModelId,
    required this.loadMs,
    required this.availableProcessors,
    this.supported = true,
  });

  final String flavor;
  final bool cpuOnly;
  final String runtimeLabel;
  final List<String> supportedBackends;
  final String? activeBackend;
  final int offloadedLayers;
  final int totalLayers;
  final bool htpVerified;
  final String? htpProbeMessage;
  final bool modelLoaded;
  final String? loadedModelId;
  final int loadMs;
  final int availableProcessors;
  final bool supported;

  factory LocalTranslateRuntimeInfo.unsupported() =>
      const LocalTranslateRuntimeInfo(
        flavor: 'unsupported',
        cpuOnly: true,
        runtimeLabel: '仅支持 Android',
        supportedBackends: [],
        modelLoaded: false,
        loadMs: 0,
        availableProcessors: 4,
        supported: false,
      );

  factory LocalTranslateRuntimeInfo.fromMap(Map<Object?, Object?> map) {
    final rawBackends = map['supportedBackends'];
    final backends = rawBackends is List
        ? rawBackends.map((e) => e.toString()).toList(growable: false)
        : const <String>['CPU'];
    return LocalTranslateRuntimeInfo(
      flavor: map['flavor']?.toString() ?? 'cpu',
      cpuOnly: map['cpuOnly'] == true,
      runtimeLabel: map['runtimeLabel']?.toString() ?? 'llama.cpp · CPU',
      supportedBackends: backends,
      activeBackend: map['activeBackend']?.toString(),
      offloadedLayers: (map['offloadedLayers'] as num?)?.toInt() ?? 0,
      totalLayers: (map['totalLayers'] as num?)?.toInt() ?? 0,
      htpVerified: map['htpVerified'] == true,
      htpProbeMessage: map['htpProbeMessage']?.toString(),
      modelLoaded: map['modelLoaded'] == true,
      loadedModelId: map['loadedModelId']?.toString(),
      loadMs: (map['loadMs'] as num?)?.toInt() ?? 0,
      availableProcessors: (map['availableProcessors'] as num?)?.toInt() ?? 4,
      supported: true,
    );
  }
}

class LocalTranslateGlossaryInfo {
  const LocalTranslateGlossaryInfo({
    required this.ready,
    required this.version,
    required this.count,
    required this.maxTermsPerSentence,
    required this.sha256,
  });

  final bool ready;
  final String version;
  final int count;
  final int maxTermsPerSentence;
  final String sha256;

  factory LocalTranslateGlossaryInfo.empty() =>
      const LocalTranslateGlossaryInfo(
        ready: false,
        version: '',
        count: 0,
        maxTermsPerSentence: 3,
        sha256: '',
      );

  factory LocalTranslateGlossaryInfo.fromMap(Map<Object?, Object?> map) =>
      LocalTranslateGlossaryInfo(
        ready: map['ready'] == true,
        version: map['version']?.toString() ?? '',
        count: (map['count'] as num?)?.toInt() ?? 0,
        maxTermsPerSentence: (map['maxTermsPerSentence'] as num?)?.toInt() ?? 3,
        sha256: map['sha256']?.toString() ?? '',
      );
}

class LocalTranslateSettings {
  const LocalTranslateSettings({
    this.activeModelId = LocalTranslateModelEntry.model08bId,
    this.backendMode = 'auto',
    this.glossaryEnabled = true,
    this.useContext = true,
    this.threads = 4,
    this.idleUnloadMinutes = 5,
    this.mirrorMode = 'hf_mirror',
    this.customBaseUrl,
  });

  final String activeModelId;
  final String backendMode;
  final bool glossaryEnabled;
  final bool useContext;
  final int threads;
  final int idleUnloadMinutes;
  final String mirrorMode;
  final String? customBaseUrl;

  factory LocalTranslateSettings.fromMap(Map<Object?, Object?> map) =>
      LocalTranslateSettings(
        activeModelId:
            map['activeModelId']?.toString() ??
            LocalTranslateModelEntry.model08bId,
        backendMode: map['backendMode']?.toString() ?? 'auto',
        glossaryEnabled: map['glossaryEnabled'] != false,
        useContext: map['useContext'] != false,
        threads: (map['threads'] as num?)?.toInt() ?? 4,
        idleUnloadMinutes: (map['idleUnloadMinutes'] as num?)?.toInt() ?? 5,
        mirrorMode: map['mirrorMode']?.toString() ?? 'hf_mirror',
        customBaseUrl: map['customBaseUrl']?.toString(),
      );

  LocalTranslateSettings copyWith({
    String? activeModelId,
    String? backendMode,
    bool? glossaryEnabled,
    bool? useContext,
    int? threads,
    int? idleUnloadMinutes,
    String? mirrorMode,
    String? customBaseUrl,
    bool clearCustomBaseUrl = false,
  }) => LocalTranslateSettings(
    activeModelId: activeModelId ?? this.activeModelId,
    backendMode: backendMode ?? this.backendMode,
    glossaryEnabled: glossaryEnabled ?? this.glossaryEnabled,
    useContext: useContext ?? this.useContext,
    threads: threads ?? this.threads,
    idleUnloadMinutes: idleUnloadMinutes ?? this.idleUnloadMinutes,
    mirrorMode: mirrorMode ?? this.mirrorMode,
    customBaseUrl: clearCustomBaseUrl
        ? null
        : (customBaseUrl ?? this.customBaseUrl),
  );

  Map<String, Object?> toMap() => {
    'activeModelId': activeModelId,
    'backendMode': backendMode,
    'glossaryEnabled': glossaryEnabled,
    'useContext': useContext,
    'threads': threads,
    'idleUnloadMinutes': idleUnloadMinutes,
    'mirrorMode': mirrorMode,
    'customBaseUrl': customBaseUrl,
  };
}

class LocalTranslateStatus {
  const LocalTranslateStatus({
    required this.activeModelId,
    required this.activeDisplayName,
    required this.installed,
    required this.verified,
    required this.anyInstalled,
    required this.importing,
    this.downloading = false,
    this.downloadingModelId,
    this.downloadProgress = 0.0,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.downloadError,
    this.downloadErrorModelId,
    this.mirrorMode = 'hf_mirror',
    this.customBaseUrl,
    required this.models,
    required this.runtime,
    required this.settings,
    required this.glossary,
  });

  final String activeModelId;
  final String activeDisplayName;
  final bool installed;
  final bool verified;
  final bool anyInstalled;
  final bool importing;
  final bool downloading;
  final String? downloadingModelId;
  final double downloadProgress;
  final int downloadedBytes;
  final int totalBytes;
  final String? downloadError;
  final String? downloadErrorModelId;
  final String mirrorMode;
  final String? customBaseUrl;
  final List<LocalTranslateModelEntry> models;
  final LocalTranslateRuntimeInfo runtime;
  final LocalTranslateSettings settings;
  final LocalTranslateGlossaryInfo glossary;

  factory LocalTranslateStatus.unsupported() => LocalTranslateStatus(
    activeModelId: LocalTranslateModelEntry.model08bId,
    activeDisplayName: 'PLaMo 3 0.8B · ASMR V2 (Full SFT)',
    installed: false,
    verified: false,
    anyInstalled: false,
    importing: false,
    models: const [],
    runtime: LocalTranslateRuntimeInfo.unsupported(),
    settings: const LocalTranslateSettings(),
    glossary: LocalTranslateGlossaryInfo.empty(),
  );

  factory LocalTranslateStatus.fromMap(Map<Object?, Object?> map) {
    final modelsMap =
        (map['models'] as Map<Object?, Object?>?) ?? const <Object?, Object?>{};
    final runtimeMap =
        (map['runtime'] as Map<Object?, Object?>?) ??
        const <Object?, Object?>{};
    final settingsMap =
        (map['settings'] as Map<Object?, Object?>?) ??
        const <Object?, Object?>{};
    final glossaryMap =
        (map['glossary'] as Map<Object?, Object?>?) ??
        const <Object?, Object?>{};

    final entries =
        (modelsMap['models'] as List?)
            ?.whereType<Map<Object?, Object?>>()
            .map(LocalTranslateModelEntry.fromMap)
            .toList(growable: false) ??
        const <LocalTranslateModelEntry>[];

    return LocalTranslateStatus(
      activeModelId:
          modelsMap['activeModelId']?.toString() ??
          LocalTranslateModelEntry.model08bId,
      activeDisplayName:
          modelsMap['activeDisplayName']?.toString() ??
          'PLaMo 3 0.8B · ASMR V2 (Full SFT)',
      installed: modelsMap['installed'] == true,
      verified: modelsMap['verified'] == true,
      anyInstalled: modelsMap['anyInstalled'] == true,
      importing: modelsMap['importing'] == true,
      downloading: modelsMap['downloading'] == true,
      downloadingModelId: modelsMap['downloadingModelId']?.toString(),
      downloadProgress:
          (modelsMap['downloadProgress'] as num?)?.toDouble() ?? 0.0,
      downloadedBytes: (modelsMap['downloadedBytes'] as num?)?.toInt() ?? 0,
      totalBytes: (modelsMap['totalBytes'] as num?)?.toInt() ?? 0,
      downloadError: modelsMap['downloadError']?.toString(),
      downloadErrorModelId: modelsMap['downloadErrorModelId']?.toString(),
      mirrorMode:
          modelsMap['mirrorMode']?.toString() ??
          settingsMap['mirrorMode']?.toString() ??
          'hf_mirror',
      customBaseUrl:
          modelsMap['customBaseUrl']?.toString() ??
          settingsMap['customBaseUrl']?.toString(),
      models: entries,
      runtime: LocalTranslateRuntimeInfo.fromMap(runtimeMap),
      settings: LocalTranslateSettings.fromMap(settingsMap),
      glossary: LocalTranslateGlossaryInfo.fromMap(glossaryMap),
    );
  }
}

class LocalTranslateResult {
  const LocalTranslateResult({
    required this.text,
    required this.matchedTerms,
    required this.latencyMs,
    required this.modelId,
  });

  final String text;
  final List<PlamoGlossaryTerm> matchedTerms;
  final int latencyMs;
  final String modelId;

  factory LocalTranslateResult.fromMap(Map<Object?, Object?> map) =>
      LocalTranslateResult(
        text: map['text']?.toString() ?? '',
        matchedTerms:
            (map['matchedTerms'] as List?)
                ?.whereType<Map<Object?, Object?>>()
                .map(PlamoGlossaryTerm.fromMap)
                .toList(growable: false) ??
            const [],
        latencyMs: (map['latencyMs'] as num?)?.toInt() ?? 0,
        modelId: map['modelId']?.toString() ?? '',
      );
}

class LocalTranslateSelfTestResult {
  const LocalTranslateSelfTestResult({
    required this.ok,
    required this.modelId,
    this.backend = 'CPU',
    this.offloadedLayers = 0,
    this.totalLayers = 0,
    required this.loadMs,
    required this.inferMs,
    required this.sampleInput,
    required this.sampleOutput,
    required this.matchedTerms,
    required this.message,
  });

  final bool ok;
  final String modelId;
  final String backend;
  final int offloadedLayers;
  final int totalLayers;
  final int loadMs;
  final int inferMs;
  final String sampleInput;
  final String sampleOutput;
  final List<PlamoGlossaryTerm> matchedTerms;
  final String message;

  factory LocalTranslateSelfTestResult.fromMap(Map<Object?, Object?> map) =>
      LocalTranslateSelfTestResult(
        ok: map['ok'] == true,
        modelId: map['modelId']?.toString() ?? '',
        backend: map['backend']?.toString() ?? 'CPU',
        offloadedLayers: (map['offloadedLayers'] as num?)?.toInt() ?? 0,
        totalLayers: (map['totalLayers'] as num?)?.toInt() ?? 0,
        loadMs: (map['loadMs'] as num?)?.toInt() ?? 0,
        inferMs: (map['inferMs'] as num?)?.toInt() ?? 0,
        sampleInput: map['sampleInput']?.toString() ?? '',
        sampleOutput: map['sampleOutput']?.toString() ?? '',
        matchedTerms:
            (map['matchedTerms'] as List?)
                ?.whereType<Map<Object?, Object?>>()
                .map(PlamoGlossaryTerm.fromMap)
                .toList(growable: false) ??
            const [],
        message: map['message']?.toString() ?? '',
      );
}

class LocalTranslateLogEntry {
  const LocalTranslateLogEntry({
    required this.timestampMs,
    required this.level,
    required this.component,
    required this.message,
  });

  final int timestampMs;
  final String level;
  final String component;
  final String message;

  factory LocalTranslateLogEntry.fromMap(Map<Object?, Object?> map) =>
      LocalTranslateLogEntry(
        timestampMs: (map['timestampMs'] as num?)?.toInt() ?? 0,
        level: map['level']?.toString() ?? 'INFO',
        component: map['component']?.toString() ?? 'PLaMo',
        message: map['message']?.toString() ?? '',
      );
}
