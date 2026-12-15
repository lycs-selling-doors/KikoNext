import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../models/smart_sleep_settings.dart';

enum SmartSleepNativeEventType {
  snapshot('snapshot'),
  progress('progress'),
  motionReset('motion_reset'),
  screenOnReset('screen_on_reset'),
  interactionReset('interaction_reset'),
  sleepTriggered('sleep_triggered'),
  maxDurationTriggered('max_duration_triggered');

  final String wireName;
  const SmartSleepNativeEventType(this.wireName);

  static SmartSleepNativeEventType fromWireName(String? value) {
    for (final entry in values) {
      if (entry.wireName == value) return entry;
    }
    return SmartSleepNativeEventType.snapshot;
  }
}

class SmartSleepNativeEvent {
  final SmartSleepNativeEventType event;
  final String phase;
  final Duration stillElapsed;
  final Duration stillTarget;
  final Duration totalElapsed;
  final Duration maxDuration;
  final bool isScreenOn;
  final String sensorType;

  const SmartSleepNativeEvent({
    required this.event,
    required this.phase,
    required this.stillElapsed,
    required this.stillTarget,
    required this.totalElapsed,
    required this.maxDuration,
    required this.isScreenOn,
    this.sensorType = 'linear_acceleration',
  });

  factory SmartSleepNativeEvent.fromMap(Map<Object?, Object?> raw) {
    int readInt(String key) => (raw[key] as num?)?.toInt() ?? 0;
    return SmartSleepNativeEvent(
      event: SmartSleepNativeEventType.fromWireName(raw['event'] as String?),
      phase: raw['phase'] as String? ?? 'waiting_screen_off',
      stillElapsed: Duration(milliseconds: readInt('stillElapsedMs')),
      stillTarget: Duration(milliseconds: readInt('stillTargetMs')),
      totalElapsed: Duration(milliseconds: readInt('totalElapsedMs')),
      maxDuration: Duration(milliseconds: readInt('maxDurationMs')),
      isScreenOn: raw['isScreenOn'] as bool? ?? true,
      sensorType: raw['sensorType'] as String? ?? 'none',
    );
  }
}

abstract class SmartSleepBridge {
  Future<bool> isSupported();

  Future<SmartSleepNativeEvent?> start(
    SmartSleepSettings settings, {
    Duration? stillDurationOverride,
  });

  Future<SmartSleepNativeEvent?> updateConfig(
    SmartSleepSettings settings, {
    Duration? stillDurationOverride,
  });

  Future<SmartSleepNativeEvent?> notifyUserInteraction();

  Future<void> stop();

  Stream<SmartSleepNativeEvent> get events;
}

class MethodChannelSmartSleepBridge implements SmartSleepBridge {
  static const MethodChannel _methodChannel = MethodChannel(
    'com.kikonext.app/smart_sleep',
  );
  static const EventChannel _eventChannel = EventChannel(
    'com.kikonext.app/smart_sleep_events',
  );

  static final MethodChannelSmartSleepBridge instance =
      MethodChannelSmartSleepBridge._();

  MethodChannelSmartSleepBridge._();

  Stream<SmartSleepNativeEvent>? _eventStream;

  @override
  Future<bool> isSupported() async {
    if (!Platform.isAndroid) return false;
    try {
      final supported = await _methodChannel.invokeMethod<bool>('isSupported');
      return supported ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Map<String, Object> _configArgs(
    SmartSleepSettings settings, {
    Duration? stillDurationOverride,
  }) {
    final stillMs =
        (stillDurationOverride ?? settings.stillDuration).inMilliseconds;
    return {
      'stillDurationMs': stillMs,
      'sensitivity': settings.sensitivity.wireName,
      'requireScreenOff': settings.requireScreenOff,
      'maxDurationMs': settings.maxDuration.inMilliseconds,
    };
  }

  @override
  Future<SmartSleepNativeEvent?> start(
    SmartSleepSettings settings, {
    Duration? stillDurationOverride,
  }) async {
    if (!Platform.isAndroid) return null;
    final raw = await _methodChannel.invokeMethod<Map<Object?, Object?>>(
      'start',
      _configArgs(settings, stillDurationOverride: stillDurationOverride),
    );
    return raw == null ? null : SmartSleepNativeEvent.fromMap(raw);
  }

  @override
  Future<SmartSleepNativeEvent?> updateConfig(
    SmartSleepSettings settings, {
    Duration? stillDurationOverride,
  }) async {
    if (!Platform.isAndroid) return null;
    final raw = await _methodChannel.invokeMethod<Map<Object?, Object?>>(
      'updateConfig',
      _configArgs(settings, stillDurationOverride: stillDurationOverride),
    );
    return raw == null ? null : SmartSleepNativeEvent.fromMap(raw);
  }

  @override
  Future<SmartSleepNativeEvent?> notifyUserInteraction() async {
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _methodChannel.invokeMethod<Map<Object?, Object?>>(
        'notifyUserInteraction',
      );
      return raw == null ? null : SmartSleepNativeEvent.fromMap(raw);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> stop() async {
    if (!Platform.isAndroid) return;
    try {
      await _methodChannel.invokeMethod<void>('stop');
    } on PlatformException {
      // Best-effort teardown.
    } on MissingPluginException {
      // Ignore on unsupported/test environments.
    }
  }

  @override
  Stream<SmartSleepNativeEvent> get events {
    if (!Platform.isAndroid) {
      return const Stream<SmartSleepNativeEvent>.empty();
    }
    _eventStream ??= _eventChannel
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .map((event) => SmartSleepNativeEvent.fromMap(event as Map));
    return _eventStream!;
  }
}
