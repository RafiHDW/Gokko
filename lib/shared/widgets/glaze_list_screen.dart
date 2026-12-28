import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shell/desktop/desktop_layout_provider.dart';
import '../shell/nav_height_provider.dart';
import '../state/preset_sort.dart';
import '../theme/app_colors.dart';
import 'glaze_fab.dart';
import 'glaze_list_item.dart';
import 'hold_reorder_list.dart';
import 'list_controls.dart';
import 'menu_group.dart';
import 'scroll_storage_boundary.dart';
import 'selection_bar.dart';
import 'sheet_view.dart';

/// The multi-selection a [GlazeListScreen] shows a bar for.
class GlazeListSelection {
  final int count;
  final VoidCallback onCancel;
  final VoidCallback onMore;
  final VoidCallback? onSelectAll;

  /// Deletes the picked items, from a button of its own on the bar.
  final VoidCallback? onDelete;
  final bool allSelected;

  const GlazeListSelection({
    required this.count,
    required this.onCancel,
    required this.onMore,
    this.onSelectAll,
    this.onDelete,
    this.allSelected = false,
  });
}

/// The list screen the Presets list set the pattern for, shared by the Regex,
/// Lorebooks and Personas tools: a [SheetView] whose list can step into
/// folders, filter, sort, reorder and multi-select, and whose editor opens in
/// the list's place inside the same sheet.
///
/// * [controls] is pinned under the header, so filters and the sort stay in
///   reach at any scroll offset.
/// * While [selection] is set the selection bar takes over: in the header on
///   desktop (in the controls' place), floating over the list on phones.
/// * The add action is a floating button on phones; on desktop it moves into
///   the header (the sidebar panel's app bar, or the window's title bar), so
///   nothing floats over the list there.
/// * While [editing], the list's chrome steps aside: [editorHeaderBottom],
///   [editorActions] and [editorFab] are the editor's own.
///
/// The back chain is the caller's [onBack] — editor, selection, folder, sheet —
/// and [canPop] must say whether any of those inner levels is open.
class GlazeListScreen extends ConsumerWidget {
  final bool startExpanded;
  final String? title;
  final Widget? titleWidget;
  final bool showBack;
  final bool canPop;
  final VoidCallback? onBack;
  final int? shellBranchIndex;

  /// Header actions of the list, placed before the desktop add action.
  final List<SheetViewAction> actions;
  final Widget? controls;
  final GlazeListSelection? selection;

  final String addLabel;
  final VoidCallback? onAdd;

  /// Wraps the add action wherever it is drawn (a guide anchor).
  final Widget Function(Widget child)? decorateAdd;

  final bool editing;
  final List<SheetViewAction> editorActions;
  final Widget? editorHeaderBottom;
  final Widget? editorFab;

  /// Editor overlay in the bounded body (adapted from hydall/Glaze #902).
  /// Align it above system insets. It replaces the list selection overlay.
  final Widget? editorFloating;

  /// Lets a draft editor apply its close policy to a downward fling too.
  /// Back and desktop close still use the host's normal pop policy.
  final Future<bool> Function()? confirmDismiss;

  /// A step back inside the editor, for a desktop window's title bar.
  final VoidCallback? innerBack;

  final Widget body;

  const GlazeListScreen({
    super.key,
    this.startExpanded = false,
    this.title,
    this.titleWidget,
    this.showBack = true,
    this.canPop = true,
    this.onBack,
    this.shellBranchIndex,
    this.actions = const [],
    this.controls,
    this.selection,
    required this.addLabel,
    this.onAdd,
    this.decorateAdd,
    this.editing = false,
    this.editorActions = const [],
    this.editorHeaderBottom,
    this.editorFab,
    this.editorFloating,
    this.confirmDismiss,
    this.innerBack,
    required this.body,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final desktop = isDesktopLayout(context);
    final selection = editing ? null : this.selection;
    // A phone's selection bar floats where the add button would; on desktop
    // the add action stays in the header beside it.
    final add = !editing && onAdd != null && (desktop || selection == null);

    final Widget? headerBottom;
    if (editing) {
      headerBottom = editorHeaderBottom;
    } else if (selection != null && desktop) {
      headerBottom = GlazeSelectionBar(
        compact: true,
        count: selection.count,
        onCancel: selection.onCancel,
        onMore: selection.onMore,
        onSelectAll: selection.onSelectAll,
        onDelete: selection.onDelete,
        allSelected: selection.allSelected,
      );
    } else {
      headerBottom = controls;
    }

    Widget? floating;
    if (selection != null && !desktop) {
      // Above whichever chrome sits at the bottom: the shell nav bar when the
      // screen is a route, the safe-area inset in a sheet.
      final navHeight = ref.watch(navHeightProvider);
      final inset = MediaQuery.paddingOf(context).bottom;
      floating = Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            (navHeight > inset ? navHeight : inset) + 16,
          ),
          child: GlazeSelectionBar(
            count: selection.count,
            onCancel: selection.onCancel,
            onMore: selection.onMore,
            onSelectAll: selection.onSelectAll,
            onDelete: selection.onDelete,
            allSelected: selection.allSelected,
          ),
        ),
      );
    }

    return SheetView(
      startExpanded: startExpanded,
      showRouteBackground: false,
      flatHeader: true,
      shellBranchIndex: shellBranchIndex,
      title: title,
      titleWidget: titleWidget,
      showBack: showBack,
      canPop: canPop,
      onBack: onBack,
      innerBack: innerBack,
      actions: editing
          ? editorActions
          : [
              ...actions,
              if (add && desktop)
                SheetViewAction(
                  icon:
                      decorateAdd?.call(const Icon(Icons.add)) ??
                      const Icon(Icons.add),
                  label: addLabel,
                  onPressed: onAdd!,
                ),
            ],
      headerBottom: headerBottom,
      floating: editing ? editorFloating : floating,
      confirmDismiss: confirmDismiss,
      // Rows, not cards: the list and the editor opened in its place both read
      // like the settings screens.
      body: QuietMenuGroups(child: body),
      floatingActionButton: editing
          ? editorFab
          : add && !desktop
          ? _decorated(
              GlazeFab(label: addLabel, tooltip: addLabel, onTap: onAdd!),
            )
          : null,
    );
  }

  Widget _decorated(Widget child) => decorateAdd?.call(child) ?? child;
}

/// The sort of a [GlazeListScreen], for the lists that offer one.
class GlazeListSort {
  final PresetSortMode mode;
  final ValueChanged<PresetSortMode> onSelect;

  /// The rows move by a [GlazeDragHandle], not by a hold.
  final bool dragHandle;

  const GlazeListSort({
    required this.mode,
    required this.onSelect,
    this.dragHandle = false,
  });
}

/// A list's heading row: [leading] on the left (a label, a hint), then the
/// filter button, and the sort button when the list has a [sort].
class GlazeListControls extends StatelessWidget {
  final Widget? leading;
  final int? filterCount;
  final VoidCallback? onFilter;
  final GlazeListSort? sort;

  const GlazeListControls({
    super.key,
    this.leading,
    this.filterCount,
    this.onFilter,
    this.sort,
  });

  @override
  Widget build(BuildContext context) {
    final sort = this.sort;
    return Row(
      children: [
        if (leading != null) Expanded(child: leading!) else const Spacer(),
        if (onFilter != null)
          GlazeFilterIconButton(count: filterCount ?? 0, onTap: onFilter!),
        if (sort != null)
          GlazeSortIconChip(
            tooltip: sort.mode.label,
            onTap: () => showPresetSortPicker(
              context,
              current: sort.mode,
              onSelect: sort.onSelect,
              dragHandle: sort.dragHandle,
            ),
          ),
      ],
    );
  }
}

/// The scrolling body of a [GlazeListScreen]: [header] rows (a lead, folder
/// rows, hints, an empty state) over the list's rows.
///
/// Each [levelKey] is one level of the list — the top, or one folder — and
/// stepping between levels cross-fades the whole list instead of cutting.
///
/// With [onReorder] set the rows can be dragged: by a long press when
/// [dragByLongPress], where letting go without moving runs [onHold] instead
/// (see [HoldReorderSliver]), or by the [GlazeDragHandle] the row draws itself.
class GlazeListBody extends StatelessWidget {
  final Object levelKey;
  final List<Widget> header;
  final int itemCount;
  final String Function(int index) itemKey;
  final Widget Function(BuildContext context, int index) itemBuilder;
  final void Function(int oldIndex, int newIndex)? onReorder;
  final bool dragByLongPress;

  /// With [dragByLongPress]: the row at this index was held, not dragged.
  final ValueChanged<int>? onHold;

  /// With [dragByLongPress]: false while the rows are being picked.
  final bool dragEnabled;
  final ScrollController? controller;

  /// Centred in the room under the [header] while there are no rows.
  final Widget? empty;

  /// Space under each row.
  final double rowGap;

  /// Side padding of the [header] rows. Zero for headers whose blocks bring
  /// their own margin (a menu group).
  final double headerPadding;

  const GlazeListBody({
    super.key,
    required this.levelKey,
    this.header = const [],
    this.itemCount = 0,
    required this.itemKey,
    required this.itemBuilder,
    this.onReorder,
    this.dragByLongPress = false,
    this.onHold,
    this.dragEnabled = true,
    this.controller,
    this.empty,
    this.rowGap = 0,
    this.headerPadding = 16,
  });

  @override
  Widget build(BuildContext context) {
    final empty = itemCount == 0 ? this.empty : null;
    final flat = menuRowsFlat(context);
    // Flat, a list that opens on a row (or on groups that bring their own
    // spacing) starts right under the header, as the preset list does; one
    // that opens on text keeps a little air above it.
    final opensOnRow = header.isEmpty
        ? itemCount > 0
        : header.first is GlazeFullBleed || headerPadding == 0;
    final top =
        MediaQuery.paddingOf(context).top + (flat ? (opensOnRow ? 0 : 12) : 8);
    // Room for the floating add button (and the selection bar) at the end.
    final bottom =
        MediaQuery.paddingOf(context).bottom + (empty != null ? 0 : 96);
    // Flat, the rows run edge to edge, and so do the header's
    // rows (folders, a card of their own); the rest of the header keeps the
    // gutter its text lines up with.
    final gutter = flat ? 0.0 : 16.0;
    Widget inset(Widget w) => w is GlazeFullBleed
        ? w
        : Padding(
            padding: EdgeInsets.symmetric(horizontal: headerPadding),
            child: w,
          );

    Widget row(BuildContext context, int i) => Padding(
      padding: EdgeInsets.only(bottom: flat ? 0 : rowGap),
      child: ScrollStorageBoundary(child: itemBuilder(context, i)),
    );

    final keyIndex = <String, int>{
      for (var i = 0; i < itemCount; i++) itemKey(i): i,
    };
    final reorder = onReorder;
    final Widget rows = empty != null
        ? SliverFillRemaining(hasScrollBody: false, child: empty)
        : reorder != null && dragByLongPress
        ? HoldReorderSliver(
            itemCount: itemCount,
            itemKey: (i) => ValueKey(itemKey(i)),
            onReorder: reorder,
            onHold: onHold,
            enabled: dragEnabled,
            itemBuilder: row,
          )
        : reorder != null
        ? HandleReorderSliver(
            itemCount: itemCount,
            itemKey: (i) => ValueKey(itemKey(i)),
            onReorder: reorder,
            itemBuilder: row,
          )
        : SliverList.builder(
            itemCount: itemCount,
            itemBuilder: (context, i) =>
                KeyedSubtree(key: ValueKey(itemKey(i)), child: row(context, i)),
            // Rows are matched by key, not position, so a row that goes away
            // does not rebuild every row under it from scratch.
            findChildIndexCallback: (key) =>
                key is ValueKey<String> ? keyIndex[key.value] : null,
          );

    final list = CustomScrollView(
      key: PageStorageKey('glaze_list_$levelKey'),
      controller: controller,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            flat ? 0 : headerPadding,
            top,
            flat ? 0 : headerPadding,
            0,
          ),
          sliver: SliverList.list(
            children: [
              for (final w in header)
                ScrollStorageBoundary(child: flat ? inset(w) : w),
            ],
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(gutter, 0, gutter, bottom),
          sliver: rows,
        ),
      ],
    );
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      // Both lists are laid out at full size while they overlap, and a tap
      // during the fade belongs to the one arriving on top.
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.expand,
        children: [
          for (final child in previous) IgnorePointer(child: child),
          ?current,
        ],
      ),
      child: KeyedSubtree(key: ValueKey(levelKey), child: list),
    );
  }
}

/// A folder as a row of a [GlazeListBody] — the same card a row is, with a
/// chevron — so folders and rows read as one list.
class GlazeFolderRow extends StatelessWidget implements GlazeFullBleed {
  final IconData icon;
  final String name;
  final String subtitle;
  final VoidCallback? onTap;
  final VoidCallback? onMenu;

  const GlazeFolderRow({
    super.key,
    this.icon = Icons.folder_rounded,
    required this.name,
    required this.subtitle,
    this.onTap,
    this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    return GlazeListItem(
      leading: GlazeListIcon(icon: icon),
      title: name,
      subtitle: subtitle,
      onTap: onTap,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onMenu != null) GlazeListMenuButton(onTap: onMenu!),
          Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: context.cs.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

/// The trailing check of a row while the list is multi-selecting.
class GlazeSelectionCheck extends StatelessWidget {
  final bool selected;

  const GlazeSelectionCheck({super.key, required this.selected});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(5),
      child: Icon(
        selected
            ? Icons.check_circle_rounded
            : Icons.radio_button_unchecked_rounded,
        size: 22,
        color: selected
            ? context.cs.primary
            : context.cs.onSurfaceVariant.withValues(alpha: 0.5),
      ),
    );
  }
}

/// The centred note a [GlazeListBody] shows where its rows would be. Also the
/// empty state of any screen whose subject is missing — calm text, never an
/// error card. Pass [icon] for a larger, full-screen empty state.
class GlazeListEmptyNote extends StatelessWidget {
  final String label;
  final IconData? icon;

  const GlazeListEmptyNote({super.key, required this.label, this.icon});

  @override
  Widget build(BuildContext context) {
    final muted = context.cs.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 48, color: muted.withValues(alpha: 0.6)),
              const SizedBox(height: 12),
            ],
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: icon == null ? 13 : 15, color: muted),
            ),
          ],
        ),
      ),
    );
  }
}
