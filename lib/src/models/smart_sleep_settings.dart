enum SleepTimerMode { duration, until, smartSleep }

enum SmartSleepSensitivity {
  relaxed('relaxed'),
  standard('standard'),
  sensitive('sensitive');

  final String wireName;
  const SmartSleepSensitivity(this.wireName);

  static SmartSleepSensitivity fromWireName(String? value) {
    for (final entry in values) {
      if (entry.wireName == value) return entry;
    }
    return SmartSleepSensitivity.standard;
  }
}

enum SmartSleepPhase {
  idle('idle'),
  waitingScreenOff('waiting_screen_off'),
  detectingStillness('detecting_stillness'),
  fadingOut('fading_out');

  final String wireName;
  const SmartSleepPhase(this.wireName);

  static SmartSleepPhase fromWireName(String? value) {
    for (final entry in values) {
      if (entry.wireName == value) return entry;
    }
    return SmartSleepPhase.idle;
  }
}

class SmartSleepSettings {
  static const List<int> stillMinutePresets = [10, 15, 20, 30, 45];
  static const List<int> fadeOutSecondPresets = [0, 15, 20, 30];
  static const List<int> maxDurationMinutePresets = [0, 60, 120, 180];

  final int stillMinutes;
  final SmartSleepSensitivity sensitivity;
  final int fadeOutSeconds;
  final bool requireScreenOff;
  final int maxDurationMinutes;
  final bool stopLiveSubtitleOnSleep;

  const SmartSleepSettings({
    this.stillMinutes = 20,
    this.sensitivity = SmartSleepSensitivity.standard,
    this.fadeOutSeconds = 20,
    this.requireScreenOff = true,
    this.maxDurationMinutes = 120,
    this.stopLiveSubtitleOnSleep = true,
  });

  Duration get stillDuration => Duration(minutes: stillMinutes);
  Duration get fadeOutDuration => Duration(seconds: fadeOutSeconds);
  Duration get maxDuration => Duration(minutes: maxDurationMinutes);

  SmartSleepSettings copyWith({
    int? stillMinutes,
    SmartSleepSensitivity? sensitivity,
    int? fadeOutSeconds,
    bool? requireScreenOff,
    int? maxDurationMinutes,
    bool? stopLiveSubtitleOnSleep,
  }) {
    return SmartSleepSettings(
      stillMinutes: stillMinutes ?? this.stillMinutes,
      sensitivity: sensitivity ?? this.sensitivity,
      fadeOutSeconds: fadeOutSeconds ?? this.fadeOutSeconds,
      requireScreenOff: requireScreenOff ?? this.requireScreenOff,
      maxDurationMinutes: maxDurationMinutes ?? this.maxDurationMinutes,
      stopLiveSubtitleOnSleep:
          stopLiveSubtitleOnSleep ?? this.stopLiveSubtitleOnSleep,
    );
  }

  Map<String, dynamic> toJson() => {
    'stillMinutes': stillMinutes,
    'sensitivity': sensitivity.wireName,
    'fadeOutSeconds': fadeOutSeconds,
    'requireScreenOff': requireScreenOff,
    'maxDurationMinutes': maxDurationMinutes,
    'stopLiveSubtitleOnSleep': stopLiveSubtitleOnSleep,
  };

  factory SmartSleepSettings.fromJson(Map<String, dynamic> json) {
    final still = (json['stillMinutes'] as num?)?.toInt() ?? 20;
    final fade = (json['fadeOutSeconds'] as num?)?.toInt() ?? 20;
    final maxMin = (json['maxDurationMinutes'] as num?)?.toInt() ?? 120;
    return SmartSleepSettings(
      stillMinutes: still.clamp(1, 180),
      sensitivity: SmartSleepSensitivity.fromWireName(
        json['sensitivity'] as String?,
      ),
      fadeOutSeconds: fade.clamp(0, 120),
      requireScreenOff: json['requireScreenOff'] as bool? ?? true,
      maxDurationMinutes: maxMin.clamp(0, 720),
      stopLiveSubtitleOnSleep:
          json['stopLiveSubtitleOnSleep'] as bool? ?? true,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SmartSleepSettings &&
            other.stillMinutes == stillMinutes &&
            other.sensitivity == sensitivity &&
            other.fadeOutSeconds == fadeOutSeconds &&
            other.requireScreenOff == requireScreenOff &&
            other.maxDurationMinutes == maxDurationMinutes &&
            other.stopLiveSubtitleOnSleep == stopLiveSubtitleOnSleep;
  }

  @override
  int get hashCode => Object.hash(
    stillMinutes,
    sensitivity,
    fadeOutSeconds,
    requireScreenOff,
    maxDurationMinutes,
    stopLiveSubtitleOnSleep,
  );
}
