// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/app_localizations.dart';
import '../../models/smart_sleep_settings.dart';
import '../../providers/audio_provider.dart';
import '../../providers/settings_provider.dart';

/// 定时关闭与智能入睡底部面板（替代旧版弹窗，与播放器其余工具面板保持一致）
class SleepTimerDialog extends ConsumerStatefulWidget {
  const SleepTimerDialog({super.key});

  static void show(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => const SleepTimerDialog(),
    );
  }

  @override
  ConsumerState<SleepTimerDialog> createState() => _SleepTimerDialogState();
}

class _SleepTimerDialogState extends ConsumerState<SleepTimerDialog> {
  SleepTimerMode _mode = SleepTimerMode.duration;
  bool _finishCurrentTrack = false;
  TimeOfDay _selectedTime = TimeOfDay.now();
  bool _startingSmartSleep = false;

  @override
  Widget build(BuildContext context) {
    final timerState = ref.watch(sleepTimerProvider);
    final smartSettings = ref.watch(smartSleepSettingsProvider);
    final smartSupported = ref.watch(smartSleepSupportedProvider);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.84;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    timerState.isSmartSleep
                        ? S.of(context).smartSleep
                        : S.of(context).sleepTimerTitle,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: S.of(context).close,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (timerState.isActive && timerState.isSmartSleep) ...[
              _buildSmartSleepActiveSection(context, timerState),
            ] else if (timerState.isActive) ...[
              _buildCountdownActiveSection(context, timerState),
            ] else ...[
              SegmentedButton<SleepTimerMode>(
                showSelectedIcon: false,
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                  ),
                  textStyle: WidgetStatePropertyAll(
                    Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                segments: [
                  ButtonSegment(
                    value: SleepTimerMode.duration,
                    label: Text(
                      S.of(context).duration,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment(
                    value: SleepTimerMode.until,
                    label: Text(
                      S.of(context).specifyTime,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment(
                    value: SleepTimerMode.smartSleep,
                    label: Text(
                      S.of(context).smartSleep,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                selected: {_mode},
                onSelectionChanged: (Set<SleepTimerMode> selected) {
                  setState(() {
                    _mode = selected.first;
                  });
                },
              ),
              const SizedBox(height: 20),
              if (_mode == SleepTimerMode.until) ...[
                _buildTimePickerSection(context, ref),
              ] else if (_mode == SleepTimerMode.smartSleep) ...[
                _buildSmartSleepConfigSection(
                  context,
                  smartSettings,
                  smartSupported.valueOrNull ?? true,
                ),
              ] else ...[
                Text(
                  S.of(context).selectTimerDuration,
                  style: Theme.of(context).textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                _buildTimeGrid(context, ref),
                const SizedBox(height: 8),
                Center(child: _buildWaitingForTrackEndSection(context, ref)),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCountdownActiveSection(
    BuildContext context,
    SleepTimerState timerState,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            children: [
              Icon(
                timerState.waitingForTrackEnd
                    ? Icons.hourglass_bottom
                    : Icons.timer,
                size: 44,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
              const SizedBox(height: 10),
              Text(
                timerState.waitingForTrackEnd
                    ? S.of(context).aboutToStop
                    : S.of(context).remainingTime,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                timerState.formattedTime,
                style: Theme.of(context).textTheme.displaySmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                  fontSize: timerState.waitingForTrackEnd ? 32 : null,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (timerState.finishCurrentTrack &&
                  !timerState.waitingForTrackEnd) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.surface.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.queue_music,
                        size: 14,
                        color: Theme.of(context).colorScheme.onPrimaryContainer,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        S.of(context).finishCurrentTrack,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(
                            context,
                          ).colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            _buildAdjustButton(
              context,
              ref,
              icon: Icons.add,
              label: '+${S.of(context).nMinutes(5)}',
              onTap: () {
                ref
                    .read(sleepTimerProvider.notifier)
                    .addTime(const Duration(minutes: 5));
              },
            ),
            _buildAdjustButton(
              context,
              ref,
              icon: Icons.add,
              label: '+${S.of(context).nMinutes(10)}',
              onTap: () {
                ref
                    .read(sleepTimerProvider.notifier)
                    .addTime(const Duration(minutes: 10));
              },
            ),
            _buildAdjustButton(
              context,
              ref,
              icon: Icons.cancel_outlined,
              label: S.of(context).cancelTimer,
              color: Theme.of(context).colorScheme.error,
              onTap: () {
                ref.read(sleepTimerProvider.notifier).cancelTimer();
                Navigator.of(context).pop();
              },
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSmartSleepActiveSection(
    BuildContext context,
    SleepTimerState timerState,
  ) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;
    final settings = timerState.smartSleepSettings;
    final phase = timerState.smartSleepPhase;

    final (IconData icon, String headline) = switch (phase) {
      SmartSleepPhase.fadingOut => (
        Icons.volume_down_rounded,
        s.smartSleepFadingOut,
      ),
      SmartSleepPhase.detectingStillness => (
        Icons.bedtime,
        s.smartSleepDetectingStillness,
      ),
      SmartSleepPhase.waitingScreenOff || SmartSleepPhase.idle => (
        Icons.nights_stay_rounded,
        s.smartSleepWaitingScreenOff,
      ),
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: cs.primaryContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            children: [
              Icon(icon, size: 42, color: cs.onPrimaryContainer),
              const SizedBox(height: 10),
              Text(
                headline,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: cs.onPrimaryContainer,
                ),
                textAlign: TextAlign.center,
              ),
              if (phase == SmartSleepPhase.fadingOut &&
                  timerState.fadeRemaining != null) ...[
                const SizedBox(height: 8),
                Text(
                  s.smartSleepSeconds(timerState.fadeRemaining!.inSeconds),
                  style: Theme.of(context).textTheme.displaySmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: cs.onPrimaryContainer,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ] else if (phase == SmartSleepPhase.detectingStillness) ...[
                const SizedBox(height: 10),
                Text(
                  s.smartSleepStillProgress(
                    timerState.formattedStillElapsed,
                    timerState.formattedStillTarget,
                  ),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: cs.onPrimaryContainer,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: timerState.stillnessProgress,
                    minHeight: 6,
                    backgroundColor: cs.onPrimaryContainer.withValues(
                      alpha: 0.16,
                    ),
                    color: cs.onPrimaryContainer,
                  ),
                ),
              ] else ...[
                const SizedBox(height: 6),
                Text(
                  '${s.smartSleepStillDuration}: ${s.nMinutes(settings.stillMinutes)}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: cs.onPrimaryContainer.withValues(alpha: 0.85),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                alignment: WrapAlignment.center,
                children: [
                  _buildStatusBadge(
                    context,
                    _sensitivityLabel(s, settings.sensitivity),
                  ),
                  _buildStatusBadge(
                    context,
                    settings.fadeOutSeconds > 0
                        ? '${s.smartSleepFadeOut} ${s.smartSleepSeconds(settings.fadeOutSeconds)}'
                        : s.smartSleepFadeOutOff,
                  ),
                  if (settings.maxDurationMinutes > 0)
                    _buildStatusBadge(
                      context,
                      '${s.smartSleepMaxDuration} ${s.nHours(settings.maxDurationMinutes ~/ 60)}',
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          s.smartSleepSensitivity,
          style: Theme.of(
            context,
          ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: SmartSleepSensitivity.values.map((tier) {
            return ChoiceChip(
              label: Text(_sensitivityLabel(s, tier)),
              selected: settings.sensitivity == tier,
              onSelected: (_) {
                final updated = settings.copyWith(sensitivity: tier);
                ref.read(smartSleepSettingsProvider.notifier).update(updated);
                ref
                    .read(sleepTimerProvider.notifier)
                    .updateSmartSleepSettings(updated);
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            if (phase == SmartSleepPhase.fadingOut)
              FilledButton.icon(
                onPressed: () {
                  ref.read(sleepTimerProvider.notifier).notifyUserInteraction();
                  Navigator.of(context).pop();
                },
                icon: const Icon(Icons.volume_up_rounded, size: 18),
                label: Text(s.smartSleepImAwake),
              )
            else
              _buildAdjustButton(
                context,
                ref,
                icon: Icons.refresh_rounded,
                label: s.smartSleepResetStillness,
                onTap: () {
                  ref.read(sleepTimerProvider.notifier).notifyUserInteraction();
                },
              ),
            _buildAdjustButton(
              context,
              ref,
              icon: Icons.cancel_outlined,
              label: s.smartSleepCancel,
              color: cs.error,
              onTap: () {
                ref.read(sleepTimerProvider.notifier).cancelTimer();
                Navigator.of(context).pop();
              },
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildStatusBadge(BuildContext context, String text) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: cs.surface.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: Theme.of(
          context,
        ).textTheme.labelSmall?.copyWith(color: cs.onPrimaryContainer),
      ),
    );
  }

  Widget _buildSmartSleepConfigSection(
    BuildContext context,
    SmartSleepSettings settings,
    bool isSupported,
  ) {
    final s = S.of(context);
    final cs = Theme.of(context).colorScheme;

    void save(SmartSleepSettings next) {
      ref.read(smartSleepSettingsProvider.notifier).update(next);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                isSupported ? Icons.nights_stay_rounded : Icons.info_outline,
                size: 20,
                color: isSupported ? cs.primary : cs.error,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isSupported
                      ? s.smartSleepDescription
                      : s.smartSleepUnsupported,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          s.smartSleepStillDuration,
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: SmartSleepSettings.stillMinutePresets.map((mins) {
            return ChoiceChip(
              label: Text(s.nMinutes(mins)),
              selected: settings.stillMinutes == mins,
              onSelected: (_) => save(settings.copyWith(stillMinutes: mins)),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        Text(
          s.smartSleepSensitivity,
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: SmartSleepSensitivity.values.map((tier) {
            return ChoiceChip(
              label: Text(_sensitivityLabel(s, tier)),
              selected: settings.sensitivity == tier,
              onSelected: (_) => save(settings.copyWith(sensitivity: tier)),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        Text(
          s.smartSleepFadeOut,
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: SmartSleepSettings.fadeOutSecondPresets.map((sec) {
            return ChoiceChip(
              label: Text(
                sec == 0 ? s.smartSleepFadeOutOff : s.smartSleepSeconds(sec),
              ),
              selected: settings.fadeOutSeconds == sec,
              onSelected: (_) => save(settings.copyWith(fadeOutSeconds: sec)),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        Text(
          s.smartSleepMaxDuration,
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: SmartSleepSettings.maxDurationMinutePresets.map((mins) {
            return ChoiceChip(
              label: Text(
                mins == 0
                    ? s.smartSleepMaxDurationOff
                    : s.nHours(mins ~/ 60),
              ),
              selected: settings.maxDurationMinutes == mins,
              onSelected: (_) =>
                  save(settings.copyWith(maxDurationMinutes: mins)),
            );
          }).toList(),
        ),
        const SizedBox(height: 8),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(s.smartSleepRequireScreenOff),
          subtitle: Text(s.smartSleepRequireScreenOffSubtitle),
          value: settings.requireScreenOff,
          onChanged: (v) => save(settings.copyWith(requireScreenOff: v)),
        ),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(s.smartSleepStopLiveSubtitle),
          subtitle: Text(s.smartSleepStopLiveSubtitleSubtitle),
          value: settings.stopLiveSubtitleOnSleep,
          onChanged: (v) => save(settings.copyWith(stopLiveSubtitleOnSleep: v)),
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: (!isSupported || _startingSmartSleep)
              ? null
              : () async {
                  setState(() => _startingSmartSleep = true);
                  final ok = await ref
                      .read(sleepTimerProvider.notifier)
                      .startSmartSleep(settings);
                  if (!context.mounted) return;
                  setState(() => _startingSmartSleep = false);
                  if (ok) {
                    // Close sheet immediately so the animated lunar sleep banner
                    // and cover aura bloom directly on the player screen.
                    Navigator.of(context).pop();
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(s.smartSleepStartFailed)),
                    );
                  }
                },
          icon: const Icon(Icons.nights_stay_rounded),
          label: Text(s.smartSleepStart),
        ),
      ],
    );
  }

  String _sensitivityLabel(S s, SmartSleepSensitivity sensitivity) {
    return switch (sensitivity) {
      SmartSleepSensitivity.relaxed => s.smartSleepSensitivityRelaxed,
      SmartSleepSensitivity.standard => s.smartSleepSensitivityStandard,
      SmartSleepSensitivity.sensitive => s.smartSleepSensitivitySensitive,
    };
  }

  Widget _buildWaitingForTrackEndSection(BuildContext context, WidgetRef ref) {
    return InkWell(
      onTap: () {
        setState(() {
          _finishCurrentTrack = !_finishCurrentTrack;
        });
      },
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: _finishCurrentTrack,
                onChanged: (value) {
                  setState(() {
                    _finishCurrentTrack = value ?? false;
                  });
                },
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              S.of(context).finishCurrentTrack,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTimePickerSection(BuildContext context, WidgetRef ref) {
    return Column(
      children: [
        Text(
          S.of(context).selectStopTime,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 16),
        InkWell(
          onTap: () async {
            final TimeOfDay? picked = await showTimePicker(
              context: context,
              initialTime: _selectedTime,
              builder: (context, child) {
                return MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    alwaysUse24HourFormat: true,
                  ),
                  child: child!,
                );
              },
            );
            if (picked != null) {
              setState(() {
                _selectedTime = picked;
              });
            }
          },
          borderRadius: BorderRadius.circular(14),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.access_time,
                  size: 44,
                  color: Theme.of(context).colorScheme.onSecondaryContainer,
                ),
                const SizedBox(height: 12),
                Text(
                  _selectedTime.format(context),
                  style: Theme.of(context).textTheme.displaySmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: Theme.of(context).colorScheme.onSecondaryContainer,
                    fontSize: 40,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: () {
            final now = DateTime.now();
            final targetTime = DateTime(
              now.year,
              now.month,
              now.day,
              _selectedTime.hour,
              _selectedTime.minute,
            );

            final finalTime = targetTime.isBefore(now)
                ? targetTime.add(const Duration(days: 1))
                : targetTime;

            ref.read(sleepTimerProvider.notifier).setTimerUntil(
              finalTime,
              finishCurrentTrack: _finishCurrentTrack,
            );
            Navigator.of(context).pop();
          },
          icon: const Icon(Icons.check),
          label: Text(S.of(context).confirm),
        ),
      ],
    );
  }

  Widget _buildTimeGrid(BuildContext context, WidgetRef ref) {
    final presetTimes = [
      (const Duration(minutes: 5), S.of(context).nMinutes(5), Icons.timer),
      (const Duration(minutes: 10), S.of(context).nMinutes(10), Icons.timer),
      (
        const Duration(minutes: 15),
        S.of(context).nMinutes(15),
        Icons.bedtime_outlined,
      ),
      (
        const Duration(minutes: 30),
        S.of(context).nMinutes(30),
        Icons.bedtime_outlined,
      ),
      (const Duration(hours: 1), S.of(context).nHours(1), Icons.bedtime),
      (const Duration(hours: 2), S.of(context).nHours(2), Icons.bedtime),
    ];

    return Wrap(
      spacing: 12,
      runSpacing: 12,
      alignment: WrapAlignment.center,
      children: presetTimes.map((preset) {
        final (duration, label, icon) = preset;
        return _buildTimeCard(
          context,
          ref,
          duration: duration,
          label: label,
          icon: icon,
        );
      }).toList(),
    );
  }

  Widget _buildTimeCard(
    BuildContext context,
    WidgetRef ref, {
    required Duration duration,
    required String label,
    required IconData icon,
  }) {
    return InkWell(
      onTap: () {
        ref.read(sleepTimerProvider.notifier).setTimer(
          duration,
          finishCurrentTrack: _finishCurrentTrack,
        );
        Navigator.of(context).pop();
      },
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: 104,
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 30,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAdjustButton(
    BuildContext context,
    WidgetRef ref, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? color,
  }) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 18),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        side: BorderSide(
          color: color ?? Theme.of(context).colorScheme.outline,
        ),
      ),
    );
  }
}
