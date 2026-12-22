import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../core/models/preset.dart';
import '../../core/state/active_selection_provider.dart';
import '../../core/state/character_provider.dart';
import '../../core/state/chat_session_ops_provider.dart';
import '../../shared/widgets/used_by_sheet.dart';
import '../character_list/widgets/character_picker_sheet.dart';
import '../chat_history/chat_picker_sheet.dart';
import '../../shared/widgets/glaze_spinner.dart';
import '../../shared/widgets/glaze_toast.dart';
import 'preset_list_provider.dart';
import '../../shared/widgets/glaze_sheet.dart';

class PresetConnectionsSheet extends ConsumerStatefulWidget {
  final String presetId;
  const PresetConnectionsSheet({super.key, required this.presetId});

  @override
  ConsumerState<PresetConnectionsSheet> createState() =>
      _PresetConnectionsSheetState();
}

class _PresetConnectionsSheetState
    extends ConsumerState<PresetConnectionsSheet> {
  @override
  Widget build(BuildContext context) {
    final presetsAsync = ref.watch(presetListProvider);
    final connections = ref.watch(presetConnectionsProvider);

    final charIds = connections.character.entries
        .where((e) => e.value == widget.presetId)
        .map((e) => e.key)
        .toList();
    final chatIds = connections.chat.entries
        .where((e) => e.value == widget.presetId)
        .map((e) => e.key)
        .toList();

    return presetsAsync.when(
      loading: () => const Center(child: GlazeSpinner()),
      error: (error, stack) => Center(child: Text("${'title_error'.tr()}: $error")),
      data: (presets) {
        final preset = presets.where((p) => p.id == widget.presetId).firstOrNull
            ?? Preset(id: widget.presetId, name: 'tab_presets'.tr());

        return UsedBySheet(
          name: preset.name,
          characters: [
            for (final id in charIds)
              UsedByItem(
                id: id,
                label: _charName(id),
                onRemove: () => setPresetConnection(ref, 'character', id, null),
              ),
          ],
          onAddCharacter: _addCharacterConnection,
          chats: [
            for (final id in chatIds)
              UsedByItem(
                id: id,
                label: _chatLabel(id),
                onRemove: () => setPresetConnection(ref, 'chat', id, null),
              ),
          ],
          onAddChat: _addChatConnection,
        );
      },
    );
  }

  Future<String> _charName(String id) async {
    final chars = await ref.read(charactersProvider.future);
    final c = chars.where((c) => c.id == id).firstOrNull;
    return c?.name ?? id;
  }

  Future<String> _chatLabel(String sessionId) async {
    final sessions = await ref.read(chatSessionOpsProvider.future);
    final s = sessions.where((s) => s.sessionId == sessionId).firstOrNull;
    if (s == null) return sessionId;
    final chars = await ref.read(charactersProvider.future);
    final char = chars.where((c) => c.id == s.characterId).firstOrNull;
    return '${char?.name ?? s.characterId} #${s.sessionIndex}';
  }

  void _addCharacterConnection() async {
    final chars = await ref.read(charactersProvider.future);
    if (!mounted) return;
    final connections = ref.read(presetConnectionsProvider);
    final existingIds = connections.character.entries
        .where((e) => e.value == widget.presetId)
        .map((e) => e.key)
        .toSet();

    final available = chars.where((c) => !existingIds.contains(c.id)).toList();
    if (available.isEmpty) {
      GlazeToast.show(
        context,
        "${'header_characters'.tr()}: ${'preset_selected'.tr()}",
      );
      return;
    }

    final selected = await showCharacterPicker(
      context,
      title: 'lbc_add_character'.tr(),
      excludedIds: existingIds,
      target: CharacterPickTarget.variation,
    );

    if (selected != null) {
      await setPresetConnection(ref, 'character', selected.id, widget.presetId);
    }
  }

  void _addChatConnection() async {
    final sessions = await ref.read(chatSessionOpsProvider.future);
    if (!mounted) return;
    final connections = ref.read(presetConnectionsProvider);
    final existingIds = connections.chat.entries
        .where((e) => e.value == widget.presetId)
        .map((e) => e.key)
        .toSet();

    final available = sessions.where((s) => !existingIds.contains(s.sessionId)).toList();
    if (available.isEmpty) {
      GlazeToast.show(context, 'no_sessions'.tr());
      return;
    }

    final selected = await showChatPicker(
      context,
      title: 'lbc_add_chat'.tr(),
      excludedSessionIds: existingIds,
    );

    if (selected != null) {
      await setPresetConnection(ref, 'chat', selected.sessionId, widget.presetId);
    }
  }
}

void showPresetConnections(BuildContext context, String presetId) {
  showGlazeSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => PresetConnectionsSheet(presetId: presetId),
  );
}
