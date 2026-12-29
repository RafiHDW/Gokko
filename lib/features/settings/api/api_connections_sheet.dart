import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/api_config.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../../../shared/widgets/preset_switcher.dart';
import '../../onboarding/connect/ai_provider_preset.dart';
import '../../onboarding/widgets/onboarding_connect_step.dart'
    show aiProviderLabel;
import '../api_list_provider.dart';
import '../api_preset_selection_provider.dart';
import '../api_preset_sort.dart';
import 'api_connection_rows.dart';
import 'api_settings_form.dart';

/// The list of saved connections: switching, adding, sorting and deleting.
///
/// Every switch goes through [setActiveApiConfig], the selection chat reads,
/// and every open [ApiSettingsForm] follows it, saving what was typed to the
/// connection being left. [context] and [ref] belong to the screen it is on.
class ApiConnectionsSheet {
  ApiConnectionsSheet(this.context, this.ref, {this.column = false});

  final BuildContext context;
  final WidgetRef ref;

  /// The list stands beside the open connection instead of in a sheet. Its
  /// rows then look like the presets' next to it.
  final bool column;

  /// A bulk delete can outlive the sheet, and closing "the sheet" once it is
  /// gone would pop whatever took its place.
  bool _open = false;

  void _pop() => Navigator.of(context, rootNavigator: true).pop();

  /// The rows are built from the providers on every rebuild, so sorting,
  /// dragging, deleting and selecting update the open sheet in place.
  Future<void> show() async {
    _open = true;
    await PresetSwitcher.show(
      context,
      title: 'settings_api_configs_title'.tr(),
      sort: PresetSwitcherSort(sort: apiPresetSortProvider),
      addAction: PresetSwitcherAction(
        icon: Icons.add_circle_outline_rounded,
        label: 'settings_new_config_tooltip'.tr(),
        closesSwitcher: true,
        onTap: create,
      ),
      selection: selection,
      entriesBuilder: entries,
    );
    _open = false;
    if (!context.mounted) return;
    // The selection belongs to the open sheet.
    ref.read(apiPresetSelectionProvider.notifier).clear();
  }

  late final selection = PresetSwitcherSelection(
    isActive: (ref) => ref.watch(apiPresetSelectionProvider).active,
    header: (_, ref) =>
        _selectionActions(ref.watch(apiPresetSelectionProvider)),
  );

  /// Asks who to connect to, then makes that connection the active one. The
  /// form opens on it with everything but the key filled in.
  Future<void> create() => GlazeBottomSheet.show<void>(
    context,
    title: 'settings_new_config_title'.tr(),
    items: [
      for (final preset in AiProviderPreset.values)
        BottomSheetItem(
          icon: preset.icon,
          label: aiProviderLabel(preset),
          hint: preset.needsKey ? null : 'onboarding_provider_local_sub'.tr(),
          onTap: () => _create(
            aiProviderLabel(preset),
            (id, name) => preset.buildConfig(
              id: id,
              name: name,
              key: '',
              address: '',
              model: '',
            ),
          ),
        ),
      BottomSheetItem(
        icon: Icons.tune_rounded,
        label: 'onboarding_provider_other'.tr(),
        hint: 'onboarding_provider_other_sub'.tr(),
        onTap: () => _create(
          'settings_new_config_title'.tr(),
          (id, name) =>
              ApiConfig(id: id, name: name, mode: 'chat', stream: true),
        ),
      ),
    ],
  );

  Future<void> _create(
    String label,
    ApiConfig Function(String id, String name) build,
  ) async {
    _pop();
    final taken = {
      for (final config in ref.read(apiListProvider).value ?? <ApiConfig>[])
        config.name,
    };
    var name = label;
    for (var n = 2; taken.contains(name); n++) {
      name = '$label $n';
    }
    final config = build(
      DateTime.now().millisecondsSinceEpoch.toString(),
      name,
    );
    await ref.read(apiListProvider.notifier).put(config);
    if (!context.mounted) return;
    await ref.read(apiListProvider.future);
    if (!context.mounted) return;
    await setActiveApiConfig(ref, config.id);
  }

  List<PresetSwitcherEntry> entries(BuildContext _, WidgetRef ref) {
    final list = ref.watch(apiListProvider).value ?? const <ApiConfig>[];
    final selection = ref.watch(apiPresetSelectionProvider);
    final activeId = ref.watch(activeApiConfigProvider)?.id;
    return [
      for (final config in list)
        _entry(
          config,
          isActive: config.id == activeId,
          selection: selection,
          // Chat always keeps one connection.
          canDelete: list.length > 1,
        ),
    ];
  }

  PresetSwitcherEntry _entry(
    ApiConfig config, {
    required bool isActive,
    required ApiPresetSelectionState selection,
    required bool canDelete,
  }) {
    final isSelected = selection.contains(config.id);
    final picker = ref.read(apiPresetSelectionProvider.notifier);
    return PresetSwitcherEntry(
      id: config.id,
      label: apiConfigLabel(config),
      sublabel: config.endpoint.isNotEmpty
          ? config.endpoint
                .replaceAll(RegExp(r'https?://'), '')
                .split('/')
                .first
          : null,
      isActive: selection.active ? isSelected : isActive,
      isSelected: isSelected,
      // While selecting, the radio button gives way to a check mark: the row
      // now answers "is it picked", not "is it the connection in use".
      icon: selection.active
          ? (isSelected
                ? Icons.check_circle_rounded
                : Icons.radio_button_unchecked_rounded)
          : column
          ? (isActive ? Icons.check_rounded : Icons.cloud_outlined)
          : null,
      mark: selection.active || column ? null : _markFor(config),
      closeOnTap: !selection.active,
      onLongPress: () => picker.start(config.id),
      menu: [
        // Bulk delete owns the header while selecting; per-row deletes would
        // only compete with it.
        if (canDelete && !selection.active)
          PresetSwitcherAction(
            icon: Icons.delete_outline_rounded,
            label: 'action_delete'.tr(),
            isDestructive: true,
            onTap: () => _confirmDelete(
              {config.id},
              title: 'api_delete_title'.tr(),
              description: 'api_delete_one_confirm'.tr(
                args: [apiConfigLabel(config)],
              ),
            ),
          ),
      ],
      onSelect: () {
        if (selection.active) {
          picker.toggle(config.id);
          return;
        }
        setActiveApiConfig(ref, config.id);
      },
    );
  }

  /// The first letter of the provider's own name: `api.deepseek.com` is a D.
  /// Its icon would have to come from the internet, and whoever serves it would
  /// learn which providers are in use. None for a server on this network.
  String? _markFor(ApiConfig config) {
    final host = Uri.tryParse(config.endpoint)?.host ?? '';
    final labels = host.split('.');
    if (labels.length < 2 || InternetAddress.tryParse(host) != null) {
      return null;
    }
    final name = labels[labels.length - 2];
    return name.isEmpty ? null : name[0].toUpperCase();
  }

  Widget _selectionActions(ApiPresetSelectionState selection) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        '${selection.count} ${'selected_count'.tr()}',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: context.cs.onSurfaceVariant,
        ),
      ),
      IconButton(
        icon: Icon(Icons.delete_outline_rounded, color: context.cs.error),
        tooltip: 'action_delete'.tr(),
        onPressed: deleteSelected,
      ),
      IconButton(
        icon: Icon(Icons.close_rounded, color: context.cs.onSurfaceVariant),
        tooltip: 'btn_cancel'.tr(),
        onPressed: () => ref.read(apiPresetSelectionProvider.notifier).clear(),
      ),
    ],
  );

  void deleteSelected() {
    final selection = ref.read(apiPresetSelectionProvider);
    _confirmDelete(
      selection.ids,
      title: 'action_delete'.tr(),
      description: 'api_delete_many_confirm'.plural(selection.count),
    );
  }

  void _confirmDelete(
    Set<String> ids, {
    required String title,
    required String description,
  }) {
    if (ids.isEmpty) return;
    GlazeBottomSheet.show<void>(
      context,
      title: title,
      bigInfo: BottomSheetBigInfo(
        icon: Icons.delete_outline,
        description: description,
      ),
      items: [
        BottomSheetItem(
          label: 'btn_delete'.tr(),
          isDestructive: true,
          centered: true,
          onTap: () async {
            _pop();
            ref.read(apiPresetSelectionProvider.notifier).clear();
            await _delete(ids);
            if (!context.mounted) return;
            final remaining = await ref.read(apiListProvider.future);
            // An empty sheet would be a header and nothing else.
            if (remaining.isEmpty && context.mounted && _open) _pop();
          },
        ),
        BottomSheetItem(label: 'btn_cancel'.tr(), centered: true, onTap: _pop),
      ],
    );
  }

  Future<void> _delete(Set<String> ids) async {
    final activeId = ref.read(activeApiConfigProvider)?.id;
    // A save must not write a deleted row back.
    await ApiSettingsForm.dropAllEditsOf(ids);
    for (final id in ids) {
      // Each delete awaits the database; stop if the screen went away.
      if (!context.mounted) return;
      await ref.read(apiListProvider.notifier).remove(id);
    }
    // Clearing the active id falls back to the first connection left.
    if (context.mounted && ids.contains(activeId)) {
      await setActiveApiConfig(ref, null);
    }
  }
}
