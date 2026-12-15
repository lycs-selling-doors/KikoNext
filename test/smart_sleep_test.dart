import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:kikoeru_flutter/l10n/app_localizations.dart';
import 'package:kikoeru_flutter/src/models/audio_track.dart';
import 'package:kikoeru_flutter/src/models/smart_sleep_settings.dart';
import 'package:kikoeru_flutter/src/providers/audio_provider.dart';
import 'package:kikoeru_flutter/src/services/audio_player_service.dart';
import 'package:kikoeru_flutter/src/services/smart_sleep_service.dart';
import 'package:kikoeru_flutter/src/utils/kiko_next_palette.dart';
import 'package:kikoeru_flutter/src/widgets/player/sleep_timer_dialog.dart';
import 'package:kikoeru_flutter/src/widgets/player/smart_sleep_ambient.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _track = AudioTrack(id: 't1', title: 'Track 1', url: 'file:///t1.mp3');

class _FakeAudioService implements AudioPlayerService {
  final tracks = StreamController<AudioTrack?>.broadcast(sync: true);
  final ends = StreamController<void>.broadcast(sync: true);
  int pauseCount = 0;
  final List<double> fadeMultipliers = [];
  Completer<void>? pauseCompleter;

  @override
  AudioTrack? currentTrack = _track;

  @override
  bool playing = true;

  @override
  PlayerState get playerState => PlayerState(playing, ProcessingState.ready);

  @override
  Stream<AudioTrack?> get currentTrackStream => tracks.stream;

  @override
  Stream<void> get trackEndStream => ends.stream;

  @override
  Future<void> setSleepFadeMultiplier(double multiplier) async {
    fadeMultipliers.add(multiplier);
  }

  @override
  Future<void> pause() async {
    pauseCount++;
    playing = false;
    if (pauseCompleter != null) {
      await pauseCompleter!.future;
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSmartSleepBridge implements SmartSleepBridge {
  final controller = StreamController<SmartSleepNativeEvent>.broadcast(
    sync: true,
  );
  bool supported = true;
  int startCalls = 0;
  int stopCalls = 0;
  int interactionCalls = 0;
  SmartSleepSettings? lastSettings;
  SmartSleepNativeEvent? initialEvent;

  @override
  Stream<SmartSleepNativeEvent> get events => controller.stream;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<SmartSleepNativeEvent?> start(
    SmartSleepSettings settings, {
    Duration? stillDurationOverride,
  }) async {
    startCalls++;
    lastSettings = settings;
    if (!supported) return null;
    final target = stillDurationOverride ?? settings.stillDuration;
    return initialEvent ??
        SmartSleepNativeEvent(
          event: SmartSleepNativeEventType.snapshot,
          phase: settings.requireScreenOff
              ? 'waiting_screen_off'
              : 'detecting_stillness',
          stillElapsed: Duration.zero,
          stillTarget: target,
          totalElapsed: Duration.zero,
          maxDuration: settings.maxDuration,
          isScreenOn: settings.requireScreenOff,
        );
  }

  @override
  Future<SmartSleepNativeEvent?> updateConfig(
    SmartSleepSettings settings, {
    Duration? stillDurationOverride,
  }) async {
    lastSettings = settings;
    final target = stillDurationOverride ?? settings.stillDuration;
    return SmartSleepNativeEvent(
      event: SmartSleepNativeEventType.snapshot,
      phase: settings.requireScreenOff
          ? 'waiting_screen_off'
          : 'detecting_stillness',
      stillElapsed: Duration.zero,
      stillTarget: target,
      totalElapsed: Duration.zero,
      maxDuration: settings.maxDuration,
      isScreenOn: settings.requireScreenOff,
    );
  }

  @override
  Future<SmartSleepNativeEvent?> notifyUserInteraction() async {
    interactionCalls++;
    final settings = lastSettings ?? const SmartSleepSettings();
    return SmartSleepNativeEvent(
      event: SmartSleepNativeEventType.interactionReset,
      phase: settings.requireScreenOff
          ? 'waiting_screen_off'
          : 'detecting_stillness',
      stillElapsed: Duration.zero,
      stillTarget: settings.stillDuration,
      totalElapsed: Duration.zero,
      maxDuration: settings.maxDuration,
      isScreenOn: settings.requireScreenOff,
    );
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }
}

class _FakeVolumePlayer extends Fake implements AudioPlayer {
  final states = StreamController<PlayerState>.broadcast();
  final List<double> volumes = [];
  int plays = 0;

  @override
  bool playing = false;
  @override
  ProcessingState processingState = ProcessingState.ready;
  @override
  PlayerState get playerState => PlayerState(playing, processingState);
  @override
  Stream<PlayerState> get playerStateStream => states.stream;
  @override
  Stream<Duration> get positionStream => const Stream.empty();
  @override
  Stream<Duration?> get durationStream => const Stream.empty();

  @override
  Future<void> setVolume(double volume) async {
    volumes.add(volume);
  }

  @override
  Future<void> play() async {
    plays++;
    playing = true;
  }

  @override
  Future<void> dispose() => states.close();
}

class _TestVolumeAudioService extends AudioPlayerService {
  _TestVolumeAudioService(super.player) : super.forTesting();

  @override
  Future<void> persistPlaybackPosition() async {}
  @override
  Future<void> persistPlaybackSession() async {}
}

void main() {
  test('SmartSleepSettings JSON round-trip and bounds clamping', () {
    const original = SmartSleepSettings(
      stillMinutes: 30,
      sensitivity: SmartSleepSensitivity.relaxed,
      fadeOutSeconds: 15,
      requireScreenOff: false,
      maxDurationMinutes: 180,
      stopLiveSubtitleOnSleep: false,
    );
    expect(SmartSleepSettings.fromJson(original.toJson()), original);

    final clamped = SmartSleepSettings.fromJson({
      'stillMinutes': 999,
      'sensitivity': 'unknown',
      'fadeOutSeconds': -5,
      'maxDurationMinutes': -10,
    });
    expect(clamped.stillMinutes, 180);
    expect(clamped.sensitivity, SmartSleepSensitivity.standard);
    expect(clamped.fadeOutSeconds, 0);
    expect(clamped.maxDurationMinutes, 0);
  });

  testWidgets(
    'smart sleep fades out smoothly, pauses, stops live subtitle, and restores volume after pause',
    (tester) async {
      final audio = _FakeAudioService();
      final bridge = _FakeSmartSleepBridge();
      var liveSubStopCount = 0;

      final controller = SleepTimerController(
        audio,
        pause: audio.pause,
        now: tester.binding.clock.now,
        smartSleepBridge: bridge,
        onSleepStopSideEffects: () => liveSubStopCount++,
      );
      addTearDown(() async {
        controller.dispose();
        await audio.tracks.close();
        await audio.ends.close();
        await bridge.controller.close();
      });

      const settings = SmartSleepSettings(
        stillMinutes: 10,
        fadeOutSeconds: 4,
        requireScreenOff: true,
        stopLiveSubtitleOnSleep: true,
      );
      final started = await controller.startSmartSleep(settings);
      expect(started, isTrue);
      expect(controller.state.isSmartSleep, isTrue);
      expect(
        controller.state.smartSleepPhase,
        SmartSleepPhase.waitingScreenOff,
      );
      expect(controller.state.remainingTime, isNull);

      // Native reports screen turned off -> detecting stillness.
      bridge.controller.add(
        const SmartSleepNativeEvent(
          event: SmartSleepNativeEventType.progress,
          phase: 'detecting_stillness',
          stillElapsed: Duration(minutes: 2),
          stillTarget: Duration(minutes: 10),
          totalElapsed: Duration(minutes: 3),
          maxDuration: Duration(hours: 2),
          isScreenOn: false,
        ),
      );
      expect(
        controller.state.smartSleepPhase,
        SmartSleepPhase.detectingStillness,
      );
      expect(controller.state.remainingTime, const Duration(minutes: 8));

      // Trigger sleep -> enters 4s fade-out.
      audio.pauseCompleter = Completer<void>();
      bridge.controller.add(
        const SmartSleepNativeEvent(
          event: SmartSleepNativeEventType.sleepTriggered,
          phase: 'triggered',
          stillElapsed: Duration(minutes: 10),
          stillTarget: Duration(minutes: 10),
          totalElapsed: Duration(minutes: 11),
          maxDuration: Duration(hours: 2),
          isScreenOn: false,
        ),
      );
      expect(controller.state.isFadingOut, isTrue);

      await tester.pump(const Duration(seconds: 2));
      expect(audio.pauseCount, 0);
      expect(audio.fadeMultipliers, isNotEmpty);
      expect(audio.fadeMultipliers.last, greaterThan(0.5));
      expect(audio.fadeMultipliers.last, lessThan(0.9));

      // Complete 4s fade-out -> pauses while volume is 0.0, stops live subtitle,
      // and does NOT snap volume back to 1.0 until pause() finishes.
      await tester.pump(const Duration(seconds: 2));
      expect(audio.pauseCount, 1);
      expect(liveSubStopCount, 1);
      expect(bridge.stopCalls, 1);
      expect(controller.state.isActive, isFalse);
      expect(audio.fadeMultipliers.last, 0.0);

      audio.pauseCompleter!.complete();
      await tester.pump();
      expect(audio.fadeMultipliers.last, 1.0);
    },
  );

  testWidgets(
    'motion or screen-on during fade-out cancels pause and immediately restores volume',
    (tester) async {
      final audio = _FakeAudioService();
      final bridge = _FakeSmartSleepBridge();
      var liveSubStopCount = 0;

      final controller = SleepTimerController(
        audio,
        pause: audio.pause,
        now: tester.binding.clock.now,
        smartSleepBridge: bridge,
        onSleepStopSideEffects: () => liveSubStopCount++,
      );
      addTearDown(() async {
        controller.dispose();
        await audio.tracks.close();
        await audio.ends.close();
        await bridge.controller.close();
      });

      await controller.startSmartSleep(
        const SmartSleepSettings(
          stillMinutes: 10,
          fadeOutSeconds: 10,
          requireScreenOff: true,
        ),
      );

      bridge.controller.add(
        const SmartSleepNativeEvent(
          event: SmartSleepNativeEventType.sleepTriggered,
          phase: 'triggered',
          stillElapsed: Duration(minutes: 10),
          stillTarget: Duration(minutes: 10),
          totalElapsed: Duration(minutes: 10),
          maxDuration: Duration(hours: 2),
          isScreenOn: false,
        ),
      );
      await tester.pump(const Duration(seconds: 3));
      expect(controller.state.isFadingOut, isTrue);
      expect(audio.fadeMultipliers.last, lessThan(1.0));

      // User picks up phone during fade-out!
      bridge.controller.add(
        const SmartSleepNativeEvent(
          event: SmartSleepNativeEventType.motionReset,
          phase: 'detecting_stillness',
          stillElapsed: Duration.zero,
          stillTarget: Duration(minutes: 10),
          totalElapsed: Duration(minutes: 10, seconds: 3),
          maxDuration: Duration(hours: 2),
          isScreenOn: false,
        ),
      );
      expect(controller.state.isFadingOut, isFalse);
      expect(
        controller.state.smartSleepPhase,
        SmartSleepPhase.detectingStillness,
      );
      expect(audio.fadeMultipliers.last, 1.0);

      // Wait well past original fade window: playback must NOT pause.
      await tester.pump(const Duration(seconds: 15));
      expect(audio.pauseCount, 0);
      expect(liveSubStopCount, 0);

      // Screen turns on -> transitions to waitingScreenOff and clears remainingTime.
      bridge.controller.add(
        const SmartSleepNativeEvent(
          event: SmartSleepNativeEventType.screenOnReset,
          phase: 'waiting_screen_off',
          stillElapsed: Duration.zero,
          stillTarget: Duration(minutes: 10),
          totalElapsed: Duration(minutes: 10, seconds: 18),
          maxDuration: Duration(hours: 2),
          isScreenOn: true,
        ),
      );
      expect(
        controller.state.smartSleepPhase,
        SmartSleepPhase.waitingScreenOff,
      );
      expect(controller.state.remainingTime, isNull);
    },
  );

  testWidgets('mutual exclusion between Smart Sleep and normal countdown timer', (
    tester,
  ) async {
    final audio = _FakeAudioService();
    final bridge = _FakeSmartSleepBridge();

    final controller = SleepTimerController(
      audio,
      pause: audio.pause,
      now: tester.binding.clock.now,
      smartSleepBridge: bridge,
    );
    addTearDown(() async {
      controller.dispose();
      await audio.tracks.close();
      await audio.ends.close();
      await bridge.controller.close();
    });

    await controller.startSmartSleep(const SmartSleepSettings());
    expect(controller.state.isSmartSleep, isTrue);

    // Switching to normal timer stops native smart sleep listener.
    controller.setTimer(const Duration(seconds: 5));
    expect(controller.state.isSmartSleep, isFalse);
    expect(controller.state.isActive, isTrue);
    expect(bridge.stopCalls, 1);

    // Switching back to smart sleep cancels the 5s countdown.
    await controller.startSmartSleep(const SmartSleepSettings());
    await tester.pump(const Duration(seconds: 10));
    expect(audio.pauseCount, 0);
    expect(controller.state.isSmartSleep, isTrue);
  });

  testWidgets(
    'SleepTimerDialog bottom sheet enables Smart Sleep, auto-dismisses, and animates inline banner',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final audio = _FakeAudioService();
      final bridge = _FakeSmartSleepBridge();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            smartSleepSupportedProvider.overrideWith((ref) async => true),
            sleepTimerProvider.overrideWith(
              (ref) => SleepTimerController(
                audio,
                pause: audio.pause,
                smartSleepBridge: bridge,
              ),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('zh'),
            theme: ThemeData.dark().copyWith(
              extensions: const [KikoNextPalette.dark],
            ),
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    SmartSleepStatusBanner(
                      onTap: () => SleepTimerDialog.show(context),
                    ),
                    ElevatedButton(
                      onPressed: () => SleepTimerDialog.show(context),
                      child: const Text('open'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      // Banner is hidden before Smart Sleep starts.
      expect(find.text('等待熄屏后开始检测'), findsNothing);

      // Open bottom sheet (NOT an AlertDialog).
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      // Switch to Smart Sleep tab and enable.
      await tester.tap(find.text('智能入睡'));
      await tester.pumpAndSettle();
      expect(find.text('开启智能入睡'), findsOneWidget);

      await tester.ensureVisible(find.text('开启智能入睡'));
      await tester.tap(find.text('开启智能入睡'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Sheet auto-dismissed and inline animated banner appeared on the player!
      expect(bridge.startCalls, 1);
      expect(find.text('开启智能入睡'), findsNothing);
      expect(find.text('等待熄屏后开始检测'), findsOneWidget);

      // Dismiss directly via inline banner close button.
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(bridge.stopCalls, 1);
      expect(find.text('等待熄屏后开始检测'), findsNothing);

      await audio.tracks.close();
      await audio.ends.close();
      await bridge.controller.close();
    },
  );

  test(
    'AudioPlayerService sleep fade multiplier preserves user volume and auto-restores on play',
    () async {
      final player = _FakeVolumePlayer();
      final service = _TestVolumeAudioService(player);

      await service.setVolume(0.8);
      expect(player.volumes.last, closeTo(0.8, 1e-6));

      await service.setSleepFadeMultiplier(0.5);
      expect(player.volumes.last, closeTo(0.4, 1e-6));

      await service.setSleepFadeMultiplier(0.0);
      expect(player.volumes.last, closeTo(0.0, 1e-6));

      // Resuming playback while faded must automatically restore exact user volume (0.8).
      await service.play();
      expect(player.plays, 1);
      expect(player.volumes.last, closeTo(0.8, 1e-6));

      await service.dispose();
    },
  );
}
