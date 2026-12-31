// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/llm_api_protocol.dart';
import '../services/deepseek_live.dart';
import '../services/subtitle_polish_service.dart';
import '../utils/kiko_next_palette.dart';

String subtitleLanguageLabel(SubtitlePolishMode mode) => switch (mode) {
  SubtitlePolishMode.polishJa => '日语',
  SubtitlePolishMode.bilingualZh => '日中双语',
  SubtitlePolishMode.naturalZh => '中文',
};

String thinkingEffortShortLabel(LLMThinkingEffort effort) => switch (effort) {
  LLMThinkingEffort.auto => '自动',
  LLMThinkingEffort.none => '关闭',
  LLMThinkingEffort.low => '低',
  LLMThinkingEffort.medium => '中',
  LLMThinkingEffort.high => '高',
};

/// Single-row LLM model badge (without API protocol clutter) + configure button.
class CompactLlmStatusRow extends StatelessWidget {
  const CompactLlmStatusRow({
    super.key,
    required this.modelName,
    required this.actionLabel,
    this.onAction,
    this.icon = Icons.auto_awesome_outlined,
  });

  final String? modelName;
  final String actionLabel;
  final VoidCallback? onAction;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final trimmed = modelName?.trim() ?? '';
    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.border),
            ),
            child: Row(
              children: [
                Icon(icon, size: 15, color: p.accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    trimmed.isEmpty ? '未配置模型' : trimmed,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: trimmed.isEmpty ? p.muted : p.text,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: p.text,
            side: BorderSide(color: p.border),
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed: onAction,
          child: Text(actionLabel, style: const TextStyle(fontSize: 12.5)),
        ),
      ],
    );
  }
}

/// Compact single-row dropdown selector for subtitle output language.
class SubtitleLanguageDropdown extends StatelessWidget {
  const SubtitleLanguageDropdown({
    super.key,
    required this.value,
    required this.onChanged,
    this.availableModes = SubtitlePolishMode.values,
    this.label = '输出语言',
    this.enabled = true,
  });

  final SubtitlePolishMode value;
  final ValueChanged<SubtitlePolishMode> onChanged;
  final List<SubtitlePolishMode> availableModes;
  final String label;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final effectiveValue = availableModes.contains(value)
        ? value
        : availableModes.first;
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: p.text,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.border),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<SubtitlePolishMode>(
              value: effectiveValue,
              isDense: true,
              dropdownColor: p.surface,
              borderRadius: BorderRadius.circular(10),
              icon: Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 18,
                color: p.muted,
              ),
              style: TextStyle(
                color: p.text,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
              items: [
                for (final mode in availableModes)
                  DropdownMenuItem<SubtitlePolishMode>(
                    value: mode,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(subtitleLanguageLabel(mode)),
                    ),
                  ),
              ],
              onChanged: enabled
                  ? (next) {
                      if (next != null) onChanged(next);
                    }
                  : null,
            ),
          ),
        ),
      ],
    );
  }
}

/// Compact discrete slider for [LLMThinkingEffort] (自动 / 关闭 / 低 / 中 / 高).
class ThinkingEffortSlider extends StatelessWidget {
  const ThinkingEffortSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.label = '思考强度',
    this.enabled = true,
  });

  final LLMThinkingEffort value;
  final ValueChanged<LLMThinkingEffort> onChanged;
  final String label;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return _DiscreteLabelSlider<LLMThinkingEffort>(
      label: label,
      values: LLMThinkingEffort.values,
      value: value,
      labelOf: thinkingEffortShortLabel,
      enabled: enabled,
      onChanged: onChanged,
    );
  }
}

/// Compact discrete slider for [LiveEffort] (关闭 / 低 / 高 / 最高).
class LiveEffortSlider extends StatelessWidget {
  const LiveEffortSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.label = '思考强度',
    this.enabled = true,
  });

  final LiveEffort value;
  final ValueChanged<LiveEffort> onChanged;
  final String label;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return _DiscreteLabelSlider<LiveEffort>(
      label: label,
      values: LiveEffort.values,
      value: value,
      labelOf: (e) => e.label,
      enabled: enabled,
      onChanged: onChanged,
    );
  }
}

class _DiscreteLabelSlider<T> extends StatelessWidget {
  const _DiscreteLabelSlider({
    required this.label,
    required this.values,
    required this.value,
    required this.labelOf,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final List<T> values;
  final T value;
  final String Function(T) labelOf;
  final bool enabled;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final index = values.indexOf(value).clamp(0, values.length - 1);
    final activeText = labelOf(values[index]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text(
              label,
              style: TextStyle(
                color: p.text,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const Spacer(),
            Text(
              activeText,
              style: TextStyle(
                color: enabled ? p.accent : p.muted,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            activeTrackColor: p.accent,
            inactiveTrackColor: p.border,
            thumbColor: p.accent,
            overlayColor: p.accent.withValues(alpha: 0.14),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            tickMarkShape: const RoundSliderTickMarkShape(tickMarkRadius: 2),
            activeTickMarkColor: p.accent.withValues(alpha: 0.5),
            inactiveTickMarkColor: p.muted.withValues(alpha: 0.45),
          ),
          child: Slider(
            value: index.toDouble(),
            min: 0,
            max: (values.length - 1).toDouble(),
            divisions: values.length - 1,
            label: activeText,
            onChanged: enabled
                ? (raw) {
                    final nextIdx = raw.round().clamp(0, values.length - 1);
                    if (nextIdx != index) onChanged(values[nextIdx]);
                  }
                : null,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (var i = 0; i < values.length; i++)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: enabled && i != index
                      ? () => onChanged(values[i])
                      : null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 2,
                      vertical: 1,
                    ),
                    child: Text(
                      labelOf(values[i]),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: i == index
                            ? FontWeight.w700
                            : FontWeight.w400,
                        color: i == index ? p.accent : p.muted,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Compact 2-way segmented pill switcher for engine selection.
class CompactSegmentRow<T> extends StatelessWidget {
  const CompactSegmentRow({
    super.key,
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onChanged,
    this.enabled = true,
  });

  final List<T> values;
  final T selected;
  final String Function(T) labelOf;
  final ValueChanged<T> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.border),
      ),
      child: Row(
        children: [
          for (final item in values)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: enabled && item != selected
                    ? () => onChanged(item)
                    : null,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 7,
                  ),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: item == selected ? p.accent : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    labelOf(item),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: item == selected ? Colors.white : p.muted,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
