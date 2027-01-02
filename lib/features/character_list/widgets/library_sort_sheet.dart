import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../../../shared/widgets/menu_group.dart';
import '../character_sort.dart';

/// Opens the sort and filter sheet. It stays open and applies each change at
/// once, so the library behind it shows the result.
///
/// [hideFoldered] is null where that switch has nothing to do.
void showLibrarySortSheet(
  BuildContext context, {
  required LibraryView view,
  required ValueChanged<LibraryView> onChanged,
  bool showFavoritesFilter = true,
  bool? hideFoldered,
  ValueChanged<bool>? onHideFolderedChanged,
}) {
  GlazeBottomSheet.show<void>(
    context,
    title: 'library_sort_filter'.tr(),
    child: QuietMenuGroups(
      child: _LibrarySortSheet(
        initial: view,
        onChanged: onChanged,
        showFavoritesFilter: showFavoritesFilter,
        hideFoldered: hideFoldered,
        onHideFolderedChanged: onHideFolderedChanged,
      ),
    ),
  );
}

class _LibrarySortSheet extends StatefulWidget {
  final LibraryView initial;
  final ValueChanged<LibraryView> onChanged;
  final bool showFavoritesFilter;
  final bool? hideFoldered;
  final ValueChanged<bool>? onHideFolderedChanged;

  const _LibrarySortSheet({
    required this.initial,
    required this.onChanged,
    required this.showFavoritesFilter,
    required this.hideFoldered,
    required this.onHideFolderedChanged,
  });

  @override
  State<_LibrarySortSheet> createState() => _LibrarySortSheetState();
}

class _LibrarySortSheetState extends State<_LibrarySortSheet> {
  late LibraryView _view = widget.initial;
  late bool? _hideFoldered = widget.hideFoldered;

  void _apply(LibraryView view) {
    setState(() => _view = view);
    widget.onChanged(view);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MenuGroup(
          header: 'sort_by'.tr(),
          items: [for (final type in SortType.values) _sortRow(type)],
        ),
        if (widget.showFavoritesFilter || _hideFoldered != null)
          MenuGroup(
            items: [
              if (widget.showFavoritesFilter)
                MenuSwitchItem(
                  label: 'library_favorites_only'.tr(),
                  value: _view.favOnly,
                  onChanged: (on) => _apply(_view.copyWith(favOnly: on)),
                ),
              if (_hideFoldered case final hide?)
                MenuSwitchItem(
                  label: 'library_hide_foldered'.tr(),
                  description: 'library_hide_foldered_desc'.tr(),
                  value: hide,
                  onChanged: (on) {
                    setState(() => _hideFoldered = on);
                    widget.onHideFolderedChanged?.call(on);
                  },
                ),
            ],
          ),
      ],
    );
  }

  Widget _sortRow(SortType type) {
    final active = type == _view.sortBy;
    final ascending = _view.sortDir == SortDir.asc;
    return Semantics(
      selected: active,
      child: MenuItem(
        label: type.label,
        value: active
            ? (ascending ? 'sort_ascending' : 'sort_descending').tr()
            : null,
        trailing: active
            ? Padding(
                padding: const EdgeInsetsDirectional.only(start: 8),
                child: Icon(
                  ascending
                      ? Icons.arrow_upward_rounded
                      : Icons.arrow_downward_rounded,
                  size: 20,
                  color: context.cs.primary,
                ),
              )
            : null,
        onTap: () => _apply(_view.toggled(type)),
      ),
    );
  }
}
