import 'package:flutter/material.dart';

import '../utils/kiko_next_palette.dart';

/// Unified Acoustic Studio bottom sheet helper used across menus, pickers,
/// player drawers, and tools so all sheets share the same radius, surface,
/// drag handle, and dismissibility behavior.
Future<T?> showStudioBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool isDismissible = true,
  bool enableDrag = true,
  bool showDragHandle = true,
}) {
  final p = context.kikoPalette;
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: p.surface,
    elevation: 0,
    isScrollControlled: isScrollControlled,
    useSafeArea: true,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    showDragHandle: showDragHandle,
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (sheetCtx) => DecoratedBox(
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.line, width: 0.7)),
      ),
      child: builder(sheetCtx),
    ),
  );
}

/// Consistent header row for Acoustic Studio bottom sheets.
class StudioSheetHeader extends StatelessWidget {
  const StudioSheetHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.showClose = true,
    this.onClose,
    this.padding = const EdgeInsets.fromLTRB(20, 2, 12, 12),
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final bool showClose;
  final VoidCallback? onClose;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    return Padding(
      padding: padding,
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 10)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.text,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.muted, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) trailing!,
          if (showClose)
            IconButton(
              tooltip: '关闭',
              visualDensity: VisualDensity.compact,
              onPressed: onClose ?? () => Navigator.of(context).maybePop(),
              icon: Icon(Icons.close_rounded, color: p.muted, size: 20),
            ),
        ],
      ),
    );
  }
}

/// Compact rounded Bento tile for quick toggles/actions inside player sheets.
class StudioBentoTile extends StatelessWidget {
  const StudioBentoTile({
    super.key,
    required this.icon,
    required this.label,
    this.value,
    this.active = false,
    this.enabled = true,
    this.onTap,
    this.accentColor,
  });

  final IconData icon;
  final String label;
  final String? value;
  final bool active;
  final bool enabled;
  final VoidCallback? onTap;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final tint = accentColor ?? p.accent;
    final bg = active ? tint.withValues(alpha: 0.14) : p.surface2;
    final border = active ? tint.withValues(alpha: 0.45) : p.border;
    final fg = !enabled ? p.dim : (active ? tint : p.text);

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border, width: 1),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: active
                      ? tint.withValues(alpha: 0.20)
                      : p.surface3.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: fg),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: !enabled ? p.dim : p.text,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (value != null && value!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        value!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: active ? tint : p.muted,
                          fontSize: 11.5,
                          fontWeight: active
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Option descriptor for [showStudioOptionSheet] and [StudioSelectField].
class StudioOptionItem<T> {
  const StudioOptionItem({
    required this.value,
    required this.title,
    this.subtitle,
    this.icon,
  });

  final T value;
  final String title;
  final String? subtitle;
  final IconData? icon;
}

/// Sleek bottom-sheet single-choice picker replacing cramped native dropdowns.
Future<T?> showStudioOptionSheet<T>({
  required BuildContext context,
  required String title,
  String? subtitle,
  required T? currentValue,
  required List<StudioOptionItem<T>> options,
}) {
  return showStudioBottomSheet<T>(
    context: context,
    builder: (sheetCtx) {
      final p = sheetCtx.kikoPalette;
      return SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.72,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              StudioSheetHeader(title: title, subtitle: subtitle),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                  itemCount: options.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, index) {
                    final item = options[index];
                    final selected = item.value == currentValue;
                    return Material(
                      color: selected
                          ? p.accent.withValues(alpha: 0.12)
                          : p.surface2,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => Navigator.of(sheetCtx).pop(item.value),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: selected ? p.accent : p.border,
                              width: 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              if (item.icon != null) ...[
                                Icon(
                                  item.icon,
                                  size: 19,
                                  color: selected ? p.accent : p.muted,
                                ),
                                const SizedBox(width: 12),
                              ],
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      item.title,
                                      style: TextStyle(
                                        color: p.text,
                                        fontSize: 14,
                                        fontWeight: selected
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                      ),
                                    ),
                                    if (item.subtitle != null &&
                                        item.subtitle!.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        item.subtitle!,
                                        style: TextStyle(
                                          color: p.muted,
                                          fontSize: 12,
                                          height: 1.35,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              Icon(
                                selected
                                    ? Icons.check_circle_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                size: 20,
                                color: selected ? p.accent : p.dim,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Tappable form field that opens [showStudioOptionSheet] instead of a clipped
/// native Material dropdown menu.
class StudioSelectField<T> extends StatelessWidget {
  const StudioSelectField({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.sheetSubtitle,
    this.enabled = true,
  });

  final String label;
  final T value;
  final List<StudioOptionItem<T>> options;
  final ValueChanged<T> onChanged;
  final String? sheetSubtitle;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final current = options.where((o) => o.value == value).firstOrNull;
    return Material(
      color: p.surface2,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: enabled
            ? () async {
                final picked = await showStudioOptionSheet<T>(
                  context: context,
                  title: label,
                  subtitle: sheetSubtitle,
                  currentValue: value,
                  options: options,
                );
                if (picked != null && picked != value) {
                  onChanged(picked);
                }
              }
            : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.border, width: 1),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        color: p.muted,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      current?.title ?? '',
                      style: TextStyle(
                        color: enabled ? p.text : p.dim,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (current?.subtitle != null &&
                        current!.subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        current.subtitle!,
                        style: TextStyle(color: p.muted, fontSize: 11.5),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.unfold_more_rounded, color: p.muted, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

/// Consistent icon + label row for PopupMenuItem across the app.
class StudioMenuRow extends StatelessWidget {
  const StudioMenuRow({
    super.key,
    required this.icon,
    required this.label,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final color = danger ? p.red : p.text;
    return Row(
      children: [
        Icon(icon, size: 18, color: danger ? p.red : p.muted),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}
