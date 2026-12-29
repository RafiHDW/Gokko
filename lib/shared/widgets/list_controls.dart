import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../state/preset_sort.dart';
import '../theme/app_colors.dart';
import 'glass_surface.dart';
import 'glaze_bottom_sheet.dart';
import 'glaze_toast.dart';

/// The glyph of every button that opens a sort picker: up and down arrows,
/// which can't be read as a menu the way stacked bars can.
const IconData kGlazeSortIcon = Icons.swap_vert_rounded;

/// One row of a [showGlazePickerSheet] list.
class GlazePickerItem {
  final String label;
  final bool isActive;
  final dynamic value;

  /// Leading glyph, if any.
  final IconData? icon;

  /// Arbitrary leading widget, used instead of [icon] when the option carries
  /// a branded mark (e.g. a source's SVG logo) rather than a font glyph.
  final Widget? iconWidget;

  /// Secondary line under [label], explaining what the option does.
  final String? hint;

  const GlazePickerItem({
    required this.label,
    required this.isActive,
    required this.value,
    this.icon,
    this.iconWidget,
    this.hint,
  });
}

/// Single-choice picker opened by a [GlazeDropdownChip]: each row carries its
/// own glyph and a radio mark, so it reads as "one of these". With a
/// [searchHint] a list too long to look through gets a search field.
void showGlazePickerSheet(
  BuildContext context, {
  required String title,
  required List<GlazePickerItem> items,
  required ValueChanged<dynamic> onSelect,
  Widget? headerAction,
  String? searchHint,
}) {
  final searchable = searchHint != null && items.length > 12;
  GlazeBottomSheet.show<void>(
    context,
    title: title,
    searchable: searchable,
    searchHint: searchHint,
    headerAction: headerAction,
    items: items.map((item) {
      void select() {
        Navigator.of(context, rootNavigator: true).pop();
        onSelect(item.value);
      }

      return BottomSheetItem(
        icon: item.icon,
        iconWidget: item.iconWidget,
        iconColor: item.isActive
            ? context.cs.primary
            : context.cs.onSurfaceVariant,
        label: item.label,
        hint: item.hint,
        actions: [
          BottomSheetAction(
            icon: item.isActive
                ? Icons.radio_button_checked_rounded
                : Icons.radio_button_off_rounded,
            label: item.isActive ? 'preset_selected'.tr() : item.label,
            color: item.isActive
                ? context.cs.primary
                : context.cs.onSurfaceVariant,
            onTap: select,
          ),
        ],
        onTap: select,
      );
    }).toList(),
  );
}

/// Glass pill that opens a picker sheet — the dropdown trigger of a list's
/// control row (catalog provider/sort, presets type).
class GlazeDropdownChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  /// Optional leading glyph — e.g. the active option's brand mark, mirroring
  /// how [GlazeSortIconChip] carries the active sort mode's icon.
  final Widget? leading;

  const GlazeDropdownChip({
    super.key,
    required this.label,
    required this.onTap,
    this.leading,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    return Semantics(
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          borderRadius: radius,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Center(
              widthFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 32),
                child: GlassSurface(
                  borderRadius: radius,
                  tint: context.cs.surface,
                  border: Border.all(
                    color: context.cs.primary.withValues(alpha: 0.18),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 5,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (leading != null) ...[
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: Center(child: leading),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: context.cs.primary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: context.cs.primary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Button opening a picker sheet with the sort modes, its tooltip naming the
/// active one. Always [kGlazeSortIcon]. Shared by every sorted list.
class GlazeSortIconChip extends StatelessWidget {
  final String tooltip;
  final VoidCallback onTap;

  const GlazeSortIconChip({
    super.key,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onTap,
    color: context.cs.onSurfaceVariant,
    icon: const Icon(kGlazeSortIcon, size: 22),
  );
}

/// Glass button for a single action next to a chip — the permissions shield
/// beside the External Blocks preset pill, for one.
///
/// Same 32pt glass as [GlazeDropdownChip], with
/// no state to show and no chevron: it acts rather than opens a choice. Give it
/// a [label] unless the icon is unmistakable on its own.
class GlazeActionChip extends StatelessWidget {
  final IconData icon;
  final String? label;
  final String tooltip;
  final VoidCallback onTap;

  const GlazeActionChip({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.label,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        excludeFromSemantics: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            mouseCursor: SystemMouseCursors.click,
            borderRadius: radius,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              child: Center(
                widthFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 32),
                  child: GlassSurface(
                    borderRadius: radius,
                    tint: context.cs.surface,
                    border: Border.all(
                      color: context.cs.primary.withValues(alpha: 0.18),
                    ),
                    child: Padding(
                      // A bare icon keeps the circle; a labelled one gets room for the
                      // text without crowding the glyph.
                      padding: EdgeInsets.symmetric(
                        horizontal: label == null ? 7 : 12,
                        vertical: 5,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, size: 18, color: context.cs.primary),
                          if (label != null) ...[
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                label!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: context.cs.primary,
                                  fontWeight: FontWeight.w500,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens the sort-mode picker shared by every preset list.
///
/// Each list keeps its own stored [PresetSortMode]; [onSelect] is handed the
/// picked mode. Picking [PresetSortMode.manual] also says how its rows move:
/// by their grip with [dragHandle], by a hold otherwise.
void showPresetSortPicker(
  BuildContext context, {
  required PresetSortMode current,
  required ValueChanged<PresetSortMode> onSelect,
  bool dragHandle = false,
}) {
  showGlazePickerSheet(
    context,
    title: 'sort_by'.tr(),
    items: [
      for (final mode in PresetSortMode.values)
        GlazePickerItem(
          label: mode.label,
          icon: mode.icon,
          hint: mode.hint,
          isActive: mode == current,
          value: mode,
        ),
    ],
    onSelect: (v) {
      final mode = v as PresetSortMode;
      if (mode == current) return;
      onSelect(mode);
      if (mode == PresetSortMode.manual && context.mounted) {
        GlazeToast.show(
          context,
          (dragHandle ? 'preset_drag_handle_hint' : 'preset_drag_hint').tr(),
        );
      }
    },
  );
}

/// Button that opens a filter sheet, badged with how many filters are currently
/// applied.
class GlazeFilterIconButton extends StatelessWidget {
  final int count;
  final VoidCallback onTap;

  const GlazeFilterIconButton({
    super.key,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final label = 'catalog_filters'.tr();
    return IconButton(
      tooltip: count > 0 ? '$label ($count)' : label,
      onPressed: onTap,
      color: count > 0 ? context.cs.primary : context.cs.onSurfaceVariant,
      icon: Badge(
        isLabelVisible: count > 0,
        backgroundColor: context.cs.primary,
        label: Text('$count', style: TextStyle(color: context.cs.onPrimary)),
        child: const Icon(Icons.filter_alt_outlined, size: 22),
      ),
    );
  }
}
