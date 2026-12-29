import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/preset_sort.dart';
import '../theme/app_colors.dart';
import 'glaze_bottom_sheet.dart';
import 'glaze_list_item.dart';
import 'hold_reorder_list.dart';
import 'list_controls.dart';
import 'menu_group.dart';
import '../theme/ui_scale.dart';

/// The preset dropdown shared by every screen that runs on a named preset.
///
/// [PresetSwitcher.show] opens a sheet of the saved presets, sorted or dragged
/// into place. The screen names the active one in a row of its own and opens
/// the sheet from there.
///
/// Everything a preset list needs lives in the sheet rather than on the screen.
/// Actions are never loose buttons: the list's own (new, import) sit in one
/// overflow menu in the header, next to the sort control, and a preset's own
/// (export, delete, whatever else the caller adds) sit in the overflow menu on
/// its row.

/// One row of an overflow menu, in the header or on a preset.
class PresetSwitcherAction {
  final IconData icon;
  final String label;
  final bool isDestructive;

  /// Whether the switcher itself closes before [onTap] runs. Creating a preset
  /// usually closes (the next step is editing it); importing usually does not,
  /// so the imported preset appears in the list that is already open.
  final bool closesSwitcher;
  final VoidCallback onTap;

  const PresetSwitcherAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isDestructive = false,
    this.closesSwitcher = false,
  });
}

/// One row of the switcher.
class PresetSwitcherEntry {
  final String id;
  final String label;
  final String? sublabel;
  final bool isActive;

  /// Whether the row is picked while the sheet is multi-selecting. Ignored when
  /// the sheet has no [PresetSwitcherSelection].
  final bool isSelected;

  /// Leading glyph, overriding the default radio/check treatment (used while
  /// selecting, so a picked row shows a check mark).
  final IconData? icon;

  /// A letter shown instead of [icon] when the row is not selecting.
  final String? mark;

  /// What alphabetical sorting compares. Defaults to [label].
  final String? sortName;

  /// When the preset was created, for "date added" sorting.
  final int createdAt;
  final List<PresetSwitcherAction> menu;

  /// Runs on tap. Whether the sheet closes first depends on [closeOnTap].
  final VoidCallback onSelect;

  /// A long press that does not reorder — multi-select, for a list that has
  /// one. Null while dragging is armed, where the drag listener owns it.
  final VoidCallback? onLongPress;

  /// Whether tapping closes the switcher. False while multi-selecting, where a
  /// tap toggles the row in place.
  final bool closeOnTap;

  const PresetSwitcherEntry({
    required this.id,
    required this.label,
    required this.onSelect,
    this.sublabel,
    this.isActive = false,
    this.isSelected = false,
    this.icon,
    this.mark,
    this.sortName,
    this.createdAt = 0,
    this.menu = const [],
    this.onLongPress,
    this.closeOnTap = true,
  });
}

/// Multi-select chrome for a switcher that has one. The header swaps the sort
/// and menu controls for [header] while [isActive] is true.
class PresetSwitcherSelection {
  final bool Function(WidgetRef ref) isActive;
  final Widget Function(BuildContext context, WidgetRef ref) header;

  const PresetSwitcherSelection({required this.isActive, required this.header});
}

/// The stored sort of the list being shown. Omit it for a list with no order of
/// its own — the switcher then shows the rows exactly as the builder returns
/// them, and no sort control.
class PresetSwitcherSort {
  final AsyncNotifierProvider<PresetSortNotifier, PresetSortState> sort;

  const PresetSwitcherSort({required this.sort});
}

/// Builds the rows on every rebuild of the open sheet, so creating, importing
/// or deleting a preset updates the list in place instead of closing it.
typedef PresetSwitcherEntriesBuilder =
    List<PresetSwitcherEntry> Function(BuildContext context, WidgetRef ref);

class PresetSwitcher {
  const PresetSwitcher._();

  static Future<void> show(
    BuildContext context, {
    required String title,
    required PresetSwitcherEntriesBuilder entriesBuilder,
    List<PresetSwitcherAction> menu = const [],
    PresetSwitcherSort? sort,
    PresetSwitcherSelection? selection,
    PresetSwitcherAction? addAction,
  }) async {
    await GlazeBottomSheet.show<void>(
      context,
      title: title,
      headerAction: _Header(
        menu: menu,
        sort: sort,
        selection: selection,
        addAction: addAction,
      ),
      // A plain child list of the shared row, not the sheet's own card list:
      // the API and External Blocks switchers must read exactly like the
      // prompt-preset list.
      child: PresetSwitcherList(
        entriesBuilder: entriesBuilder,
        sort: sort,
        selection: selection,
      ),
    );
  }

  /// Asks how the list of [sort] is ordered.
  static void pickSort(
    BuildContext context,
    WidgetRef ref,
    PresetSwitcherSort sort,
  ) => showPresetSortPicker(
    context,
    current: (ref.read(sort.sort).value ?? const PresetSortState()).mode,
    onSelect: (mode) => ref.read(sort.sort.notifier).setMode(mode),
  );

  /// An overflow menu, as its own sheet over the switcher.
  static void _showMenu(
    BuildContext context,
    String title,
    List<PresetSwitcherAction> actions,
  ) {
    GlazeBottomSheet.show<void>(
      context,
      title: title,
      items: [
        for (final action in actions)
          BottomSheetItem(
            label: action.label,
            icon: action.icon,
            isDestructive: action.isDestructive,
            onTap: () {
              // Pops the menu; a second pop closes the switcher under it when
              // the action asked for that.
              Navigator.of(context, rootNavigator: true).pop();
              if (action.closesSwitcher) {
                Navigator.of(context, rootNavigator: true).pop();
              }
              action.onTap();
            },
          ),
      ],
    );
  }
}

/// The rows of a switcher: in its sheet, or as a column beside the open item.
class PresetSwitcherList extends ConsumerWidget {
  const PresetSwitcherList({
    super.key,
    required this.entriesBuilder,
    this.sort,
    this.selection,
    this.inSheet = true,
  });

  final PresetSwitcherEntriesBuilder entriesBuilder;
  final PresetSwitcherSort? sort;
  final PresetSwitcherSelection? selection;

  /// Whether picking a row closes the sheet it is in.
  final bool inSheet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sort = this.sort;
    final entries = entriesBuilder(context, ref);
    final sortState = sort == null
        ? const PresetSortState()
        : ref.watch(sort.sort).value ?? const PresetSortState();
    final sorted = sort == null
        ? entries
        : sortPresetItems(
            entries,
            sortState,
            idOf: (e) => e.id,
            nameOf: (e) => e.sortName ?? e.label,
            createdAtOf: (e) => e.createdAt,
          );
    final reordering = sort != null && sortState.mode == PresetSortMode.manual;
    final selecting = selection?.isActive(ref) ?? false;

    Widget row(PresetSwitcherEntry entry) {
      return GlazeListItem(
        leading: _SwitcherLeading(entry: entry),
        title: entry.label,
        subtitle: entry.sublabel,
        subtitleLines: inSheet ? 2 : 1,
        isActive: entry.isActive,
        onTap: () {
          if (inSheet && entry.closeOnTap) {
            Navigator.of(context, rootNavigator: true).pop();
          }
          entry.onSelect();
        },
        onLongPress: reordering ? null : entry.onLongPress,
        // One overflow button, never a row of loose icons: a preset's
        // actions are all one tap away and none of them is a mis-tap's
        // reach from selecting the preset.
        trailing: entry.menu.isEmpty
            ? null
            : GlazeListMenuButton(
                tooltip: entry.label,
                onTap: () =>
                    PresetSwitcher._showMenu(context, entry.label, entry.menu),
              ),
      );
    }

    final Widget list = reordering
        ? CustomScrollView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            slivers: [
              HoldReorderSliver(
                itemCount: sorted.length,
                itemKey: (i) => ValueKey(sorted[i].id),
                enabled: !selecting,
                onReorder: (oldIndex, newIndex) =>
                    _onReorder(ref, sort, sorted, oldIndex, newIndex),
                onHold: (i) => sorted[i].onLongPress?.call(),
                itemBuilder: (_, i) => row(sorted[i]),
              ),
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final entry in sorted) row(entry)],
          );

    // Rows of the sheet itself, edge to edge, not cards inside it.
    return QuietMenuGroups(child: list);
  }

  static void _onReorder(
    WidgetRef ref,
    PresetSwitcherSort sort,
    List<PresetSwitcherEntry> shown,
    int oldIndex,
    int newIndex,
  ) {
    if (oldIndex == newIndex) return;
    final order = [for (final entry in shown) entry.id];
    order.insert(newIndex, order.removeAt(oldIndex));
    ref.read(sort.sort.notifier).setManualOrder(order);
  }
}

/// The 32 px leading tile of a switcher row: the entry's own glyph, a brand
/// letter when it has one, or the radio/check mark of the active state.
class _SwitcherLeading extends StatelessWidget {
  final PresetSwitcherEntry entry;

  const _SwitcherLeading({required this.entry});

  @override
  Widget build(BuildContext context) {
    final icon =
        entry.icon ??
        (entry.isActive
            ? Icons.radio_button_checked_rounded
            : Icons.radio_button_unchecked_rounded);
    final mark = entry.mark;
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: context.cs.primary.withValues(alpha: 0.12),
        borderRadius: context.glazeBorderRadius(8),
      ),
      alignment: Alignment.center,
      child: mark != null && !entry.isActive
          ? ExcludeSemantics(
              child: Text(
                mark,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: context.cs.primary,
                ),
              ),
            )
          : Icon(icon, size: 18, color: context.cs.primary),
    );
  }
}

/// Sort control, multi-select chrome and the list's own overflow menu, in the
/// switcher's header.
class _Header extends ConsumerWidget {
  const _Header({
    required this.menu,
    required this.sort,
    this.selection,
    this.addAction,
  });

  final List<PresetSwitcherAction> menu;
  final PresetSwitcherSort? sort;
  final PresetSwitcherSelection? selection;
  final PresetSwitcherAction? addAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Multi-select owns the header while it is on: the sort and add controls
    // would only compete with the bulk actions.
    final sel = selection;
    if (sel != null && sel.isActive(ref)) {
      return sel.header(context, ref);
    }

    final sortState = sort == null
        ? null
        : ref.watch(sort!.sort).value ?? const PresetSortState();
    final buttons = <Widget>[
      if (sortState != null)
        GlazeSortIconChip(
          tooltip: sortState.mode.label,
          onTap: () => PresetSwitcher.pickSort(context, ref, sort!),
        ),
      if (addAction != null) _actionIcon(context, addAction!),
      if (menu.isNotEmpty)
        IconButton(
          icon: Icon(Icons.more_vert_rounded, color: context.cs.primary),
          tooltip: 'preset_switcher_menu'.tr(),
          onPressed: () => PresetSwitcher._showMenu(
            context,
            'preset_switcher_menu'.tr(),
            menu,
          ),
        ),
    ];
    if (buttons.isEmpty) return const SizedBox.shrink();
    return Row(mainAxisSize: MainAxisSize.min, children: buttons);
  }

  Widget _actionIcon(BuildContext context, PresetSwitcherAction action) {
    return IconButton(
      icon: Icon(action.icon, color: context.cs.primary),
      tooltip: action.label,
      onPressed: () {
        if (action.closesSwitcher) {
          Navigator.of(context, rootNavigator: true).pop();
        }
        action.onTap();
      },
    );
  }
}
