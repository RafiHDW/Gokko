import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../shared/widgets/glaze_action_button.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/api_config.dart';
import '../../../core/models/preset.dart';
import '../../../core/state/active_selection_provider.dart';
import '../../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../../shared/shell/desktop/sidebar_sheet_provider.dart';
import '../../../shared/widgets/glaze_sheet.dart';
import '../../../shared/widgets/preset_switcher.dart';
import '../../presets/preset_list_provider.dart';
import '../../presets/preset_list_screen.dart';
import '../../settings/api_list_provider.dart';
import '../../settings/api_settings_screen.dart';
import '../services/drawer_item_launcher.dart';
import 'chat_model_sheet.dart';

/// Opens a 1-tap switcher sheet for writing presets from chat.
Future<void> showChatPresetSwitcher(
  BuildContext context,
  WidgetRef ref, {
  required String charId,
  required String? sessionId,
}) async {
  final presets = ref.read(presetListProvider).value ?? const <Preset>[];
  if (presets.isEmpty) {
    await DrawerItemLauncher(ref: ref, charId: charId).open(context, 'presets');
    return;
  }

  await PresetSwitcher.show(
    context,
    title: 'tab_presets'.tr(),
    addAction: PresetSwitcherAction(
      icon: Icons.tune_rounded,
      label: 'tab_presets'.tr(),
      closesSwitcher: true,
      onTap: () => _openPresetManager(context, ref, charId),
    ),
    entriesBuilder: (_, sheetRef) {
      final list = sheetRef.watch(presetListProvider).value ?? const <Preset>[];
      final effective = sheetRef.watch(
        effectivePresetForChatProvider((charId: charId, sessionId: sessionId)),
      );
      final connections = sheetRef.watch(presetConnectionsProvider);
      final chatBound = sessionId != null ? connections.chat[sessionId] : null;
      final charBound = connections.character[charId];

      return [
        for (final preset in list)
          PresetSwitcherEntry(
            id: preset.id,
            label: preset.name.isNotEmpty ? preset.name : 'unnamed_entry'.tr(),
            sublabel: _presetSublabel(
              preset,
              isChatBound: chatBound == preset.id,
              isCharBound: charBound == preset.id,
            ),
            isActive: effective?.id == preset.id,
            onSelect: () => _applyPresetSelection(
              sheetRef,
              presetId: preset.id,
              charId: charId,
              sessionId: sessionId,
              connections: connections,
            ),
          ),
      ];
    },
  );
}

String? _presetSublabel(
  Preset preset, {
  required bool isChatBound,
  required bool isCharBound,
}) {
  if (isChatBound) return 'tab_dialogs'.tr();
  if (isCharBound) return 'header_characters'.tr();
  final enabledBlocks = preset.blocks.where((b) => b.enabled).length;
  if (enabledBlocks > 0) return 'preset_blocks_n'.plural(enabledBlocks);
  return null;
}

void _applyPresetSelection(
  WidgetRef ref, {
  required String presetId,
  required String charId,
  required String? sessionId,
  required PresetConnections connections,
}) {
  if (sessionId != null &&
      (connections.chat.containsKey(sessionId) ||
          connections.character.containsKey(charId))) {
    unawaited(setPresetConnection(ref, 'chat', sessionId, presetId));
    return;
  }
  unawaited(setActivePreset(ref, presetId));
}

void _openPresetManager(BuildContext context, WidgetRef ref, String charId) {
  if (isDesktopLayout(context)) {
    togglePanelInRightSidebar(
      ref,
      SidebarPanel(
        id: 'presets',
        builder: (_) => PresetListScreen(startExpanded: true, charId: charId),
      ),
    );
    return;
  }
  unawaited(
    showGlazePage<void>(
      context: context,
      builder: (_) => PresetListScreen(charId: charId),
    ),
  );
}

/// Opens the model sheet, or the API screen while there is no connection.
Future<void> showChatModelPicker(
  BuildContext context,
  WidgetRef ref, {
  required String charId,
}) async {
  final configs = ref.read(apiListProvider).value ?? const <ApiConfig>[];
  if (configs.isEmpty) {
    await DrawerItemLauncher(ref: ref, charId: charId).open(context, 'api');
    return;
  }
  await showChatModelSheet(
    context,
    onEditConnection: () {
      if (context.mounted) openConnectionSettings(context, ref);
    },
  );
}

/// Opens the connection form over the chat, or beside it on desktop.
void openConnectionSettings(BuildContext context, WidgetRef ref) {
  if (isDesktopLayout(context)) {
    togglePanelInRightSidebar(
      ref,
      SidebarPanel(
        id: 'api',
        builder: (_) => const ApiSettingsScreen(startExpanded: true),
      ),
    );
    return;
  }
  unawaited(
    showGlazePage<void>(
      context: context,
      builder: (_) => const ApiSettingsScreen(),
    ),
  );
}

/// Compact header pill for quick Preset/API switching on desktop.
class ChatHeaderSwitchPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback onTap;
  final bool iconOnly;
  final bool inTitleBar;

  /// Sized and coloured like the other icons of the flat header bar.
  final bool flat;

  const ChatHeaderSwitchPill({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
    this.iconOnly = false,
    this.inTitleBar = false,
    this.flat = false,
  });

  @override
  Widget build(BuildContext context) {
    if (iconOnly || inTitleBar) {
      return IconButton(
        icon: Icon(icon, size: flat ? 22 : 17),
        color: flat ? Theme.of(context).colorScheme.onSurface : null,
        tooltip: tooltip,
        onPressed: onTap,
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tightFor(
          width: flat
              ? 40
              : iconOnly
              ? 36
              : 32,
          height: iconOnly ? 40 : 30,
        ),
      );
    }
    return Tooltip(
      message: tooltip,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 140),
        child: GlazeActionButton(icon: icon, label: label, onTap: onTap),
      ),
    );
  }
}
