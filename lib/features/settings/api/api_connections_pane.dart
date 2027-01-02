import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_action_button.dart';
import '../../../shared/widgets/preset_switcher.dart';
import '../../../shared/widgets/sheet_view.dart';
import '../../../shared/widgets/swipe_tab_switcher.dart';
import '../../character_list/widgets/library_message.dart';
import '../api_list_provider.dart';
import '../api_preset_selection_provider.dart';
import '../api_preset_sort.dart';
import '../widgets/settings_content.dart';
import 'api_connections_sheet.dart';

/// Setup's Connection and Agents tabs as the list column of the desktop layout.
/// The saved connections are the list the phone opens as a sheet; the one in
/// use stands open beside it.
class ApiConnectionsPane extends ConsumerStatefulWidget {
  const ApiConnectionsPane({
    super.key,
    required this.showAgents,
    required this.onShowAgents,
  });

  final bool showAgents;
  final ValueChanged<bool> onShowAgents;

  @override
  ConsumerState<ApiConnectionsPane> createState() => _ApiConnectionsPaneState();
}

class _ApiConnectionsPaneState extends ConsumerState<ApiConnectionsPane> {
  late final _connections = ApiConnectionsSheet(context, ref, column: true);

  static final _sort = PresetSwitcherSort(sort: apiPresetSortProvider);

  @override
  Widget build(BuildContext context) {
    final selection = ref.watch(apiPresetSelectionProvider);
    final has = ref.watch(hasConnectionsProvider);
    final selecting = selection.active && !widget.showAgents;
    final colour = context.cs.onSurface;
    return SheetView(
      startExpanded: true,
      showRouteBackground: false,
      title: selecting ? '${selection.count} ${'selected_count'.tr()}' : null,
      showBack: false,
      actions: [
        if (selecting) ...[
          SheetViewAction(
            icon: const Icon(Icons.delete_outline_rounded),
            color: context.cs.error,
            tooltip: 'action_delete'.tr(),
            onPressed: _connections.deleteSelected,
          ),
          SheetViewAction(
            icon: const Icon(Icons.close_rounded),
            color: colour,
            tooltip: 'btn_cancel'.tr(),
            onPressed: ref.read(apiPresetSelectionProvider.notifier).clear,
          ),
        ] else if (has && !widget.showAgents) ...[
          SheetViewAction(
            icon: const Icon(Icons.swap_vert_rounded),
            color: colour,
            tooltip: 'sort_by'.tr(),
            onPressed: () => PresetSwitcher.pickSort(context, ref, _sort),
          ),
          SheetViewAction(
            icon: const Icon(Icons.add_rounded),
            label: 'btn_add'.tr(),
            tooltip: 'settings_new_config_tooltip'.tr(),
            onPressed: _connections.create,
          ),
        ],
      ],
      body: SwipeTabSwitcher(
        index: widget.showAgents ? 1 : 0,
        length: 2,
        onChanged: (tab) => widget.onShowAgents(tab == 1),
        child: SettingsContent(
          child: Builder(
            builder: (context) => widget.showAgents
                ? _hint(context)
                : has
                ? _list(context)
                : _empty(),
          ),
        ),
      ),
    );
  }

  Widget _list(BuildContext context) => SingleChildScrollView(
    key: const PageStorageKey('connections'),
    padding: EdgeInsets.only(
      top: MediaQuery.paddingOf(context).top,
      bottom: MediaQuery.paddingOf(context).bottom + 16,
    ),
    child: PresetSwitcherList(
      sort: _sort,
      selection: _connections.selection,
      entriesBuilder: _connections.entries,
      inSheet: false,
    ),
  );

  /// The agents stand beside it; there is nothing to pick between.
  Widget _hint(BuildContext context) => Align(
    alignment: AlignmentDirectional.topStart,
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        MediaQuery.paddingOf(context).top + 16,
        16,
        16,
      ),
      child: Text(
        'studio_slots_hint'.tr(),
        style: TextStyle(
          fontSize: 13,
          height: 1.45,
          color: context.cs.onSurfaceVariant,
        ),
      ),
    ),
  );

  Widget _empty() => LibraryMessage(
    icon: Icons.cloud_outlined,
    title: 'settings_no_api_configs'.tr(),
    hint: 'settings_no_api_configs_hint'.tr(),
    action: GlazeActionButton(
      icon: Icons.add_rounded,
      label: 'settings_add_api_config'.tr(),
      tone: GlazeActionTone.primary,
      onTap: _connections.create,
    ),
  );
}
