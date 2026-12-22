import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/character.dart';
import '../../../core/models/lorebook.dart';
import '../../../core/state/character_provider.dart';
import '../../../core/state/chat_session_ops_provider.dart';
import '../../../core/state/lorebook_provider.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/connection_sheet_widgets.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../character_list/widgets/character_picker_sheet.dart';
import '../chat_history/chat_picker_sheet.dart';
import '../../../shared/widgets/glaze_toast.dart';
import '../../../shared/widgets/help_tip.dart';

class LorebookConnectionsSheet extends ConsumerStatefulWidget {
  final String lorebookId;
  const LorebookConnectionsSheet({super.key, required this.lorebookId});

  @override
  ConsumerState<LorebookConnectionsSheet> createState() =>
      _LorebookConnectionsSheetState();
}

class _LorebookConnectionsSheetState
    extends ConsumerState<LorebookConnectionsSheet> {
  @override
  Widget build(BuildContext context) {
    final lorebooks = ref.watch(lorebooksProvider).value ?? [];
    final lb = lorebooks.where((l) => l.id == widget.lorebookId).firstOrNull;
    if (lb == null) return const SizedBox.shrink();

    final activations = ref.watch(lorebookActivationsProvider);
    final chars = ref.watch(charactersProvider).value ?? const <Character>[];
    final characterTargetIds = activations.character.entries
        .where((e) => e.value.contains(lb.id))
        .map((e) => e.key)
        .toSet();
    if (lb.activationScope == 'character' &&
        lb.activationTargetId?.isNotEmpty == true) {
      final persistedTarget = lb.activationTargetId!;
      if (_isCharacterGroupId(chars, persistedTarget)) {
        characterTargetIds.removeWhere(
          (id) => _characterGroupId(chars, id) == persistedTarget,
        );
      }
      characterTargetIds.add(persistedTarget);
    }
    final chatIds = activations.chat.entries
        .where((e) => e.value.contains(lb.id))
        .map((e) => e.key)
        .toList();

    final globalColor = context.semanticSuccess;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        '${'header_connections'.tr()}: ${lb.name}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const HelpTip(term: 'connections'),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'lorebook_scope_label'.tr(),
                style: TextStyle(color: context.cs.onSurfaceVariant),
              ),
              ConnectionScopeChip(
                label: 'level_global'.tr(),
                selected: lb.enabled,
                color: globalColor,
              ),
              ConnectionScopeChip(
                label: 'level_character'.tr(),
                selected: characterTargetIds.isNotEmpty,
                color: context.cs.primary,
              ),
              ConnectionScopeChip(
                label: 'level_chat'.tr(),
                selected: chatIds.isNotEmpty,
                color: context.cs.tertiary,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        ConnectionSection(
          icon: Icons.public,
          title: 'label_global'.tr(),
          child: ConnectionToggleRow(
            label: 'label_global_enabled'.tr(),
            value: lb.enabled,
            onChanged: (v) =>
                ref.read(lorebooksProvider.notifier).setEnabled(lb.id, v),
          ),
        ),

        ConnectionSection(
          icon: Icons.person,
          title: 'lbc_section_characters'.tr(),
          onAdd: () => _addCharacterConnection(lb),
          child: characterTargetIds.isEmpty
              ? ConnectionEmptyHint('no_char_connections'.tr())
              : Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: characterTargetIds
                      .map(
                        (id) => ConnectionChip(
                          id: id,
                          futureLabel: _charName(id),
                          onRemove: () => _setCharacterActivation(
                            lb.id,
                            id,
                            enabled: false,
                          ),
                        ),
                      )
                      .toList(),
                ),
        ),

        ConnectionSection(
          icon: Icons.chat,
          title: 'lbc_section_chats'.tr(),
          onAdd: () => _addChatConnection(lb),
          child: chatIds.isEmpty
              ? ConnectionEmptyHint('no_chat_connections'.tr())
              : Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: chatIds
                      .map(
                        (id) => ConnectionChip(
                          id: id,
                          futureLabel: _chatLabel(id),
                          onRemove: () => _toggleActivation(lb.id, 'chat', id),
                        ),
                      )
                      .toList(),
                ),
        ),

        const SizedBox(height: 24),
      ],
    );
  }

  Future<String> _charName(String id) async {
    final chars = await ref.read(charactersProvider.future);
    final direct = chars.where((c) => c.id == id).firstOrNull;
    if (direct != null && !_isCharacterGroupId(chars, id)) return direct.name;
    final group = chars.where((c) => _characterGroupId(chars, c.id) == id);
    final c =
        group.where((c) => c.variantOrder == 0).firstOrNull ??
        group.firstOrNull;
    return c?.name ?? id;
  }

  String _characterGroupId(List<Character> chars, String characterId) {
    final character = chars.where((c) => c.id == characterId).firstOrNull;
    final groupId = character?.variantGroupId;
    return groupId?.isNotEmpty == true ? groupId! : characterId;
  }

  bool _isCharacterGroupId(List<Character> chars, String id) => chars.any(
    (character) =>
        character.variantGroupId == id ||
        (character.variantGroupId.isEmpty && character.id == id),
  );

  void _setCharacterActivation(
    String lbId,
    String targetId, {
    required bool enabled,
  }) {
    final chars = ref.read(charactersProvider).value ?? const <Character>[];
    final current = ref.read(lorebookActivationsProvider);
    final map = Map<String, List<String>>.from(current.character);
    final targetIsGroup = _isCharacterGroupId(chars, targetId);
    final matchingKeys = map.keys
        .where(
          (id) =>
              id == targetId ||
              (targetIsGroup && _characterGroupId(chars, id) == targetId),
        )
        .toList(growable: false);

    for (final id in matchingKeys) {
      final ids = List<String>.from(map[id]!)..remove(lbId);
      if (ids.isEmpty) {
        map.remove(id);
      } else {
        map[id] = ids;
      }
    }
    if (enabled) {
      final ids = List<String>.from(map[targetId] ?? const []);
      if (!ids.contains(lbId)) ids.add(lbId);
      map[targetId] = ids;
    }
    _commit(lbId, 'character', current.copyWith(character: map));
  }

  Future<String> _chatLabel(String sessionId) async {
    final sessions = await ref.read(chatSessionOpsProvider.future);
    final s = sessions.where((s) => s.sessionId == sessionId).firstOrNull;
    if (s == null) return sessionId;
    final chars = await ref.read(charactersProvider.future);
    final char = chars.where((c) => c.id == s.characterId).firstOrNull;
    return '${char?.name ?? s.characterId} #${s.sessionIndex}';
  }

  void _toggleActivation(String lbId, String scope, String targetId) {
    final current = ref.read(lorebookActivationsProvider);
    final map = scope == 'character'
        ? Map<String, List<String>>.from(current.character)
        : Map<String, List<String>>.from(current.chat);

    final list = List<String>.from(map[targetId] ?? []);
    final wasLinked = list.contains(lbId);
    if (wasLinked) {
      list.remove(lbId);
    } else {
      list.add(lbId);
    }
    if (list.isEmpty) {
      map.remove(targetId);
    } else {
      map[targetId] = list;
    }

    final updated = scope == 'character'
        ? current.copyWith(character: map)
        : current.copyWith(chat: map);
    _commit(lbId, scope, updated);
  }

  void _commit(String lbId, String scope, LorebookActivations updated) =>
      unawaited(
        ref
            .read(lorebooksProvider.notifier)
            .setConnections(lbId, updated, scope: scope),
      );

  void _addCharacterConnection(Lorebook lb) async {
    final chars = await ref.read(charactersProvider.future);
    if (!mounted) return;
    final activations = ref.read(lorebookActivationsProvider);
    final existingGroupIds = activations.character.entries
        .where((e) => e.value.contains(lb.id))
        .map((e) => _characterGroupId(chars, e.key))
        .toSet();

    final anyFree = chars.any(
      (c) => !existingGroupIds.contains(_characterGroupId(chars, c.id)),
    );
    if (!anyFree) {
      GlazeToast.show(context, 'lorebook_all_chars_connected'.tr());
      return;
    }

    final selected = await showCharacterPicker(
      context,
      title: 'lbc_add_character'.tr(),
      excludedIds: existingGroupIds,
    );

    if (selected != null) {
      _setCharacterActivation(
        lb.id,
        _characterGroupId(chars, selected.id),
        enabled: true,
      );
    }
  }

  void _addChatConnection(Lorebook lb) async {
    final sessions = await ref.read(chatSessionOpsProvider.future);
    if (!mounted) return;
    final activations = ref.read(lorebookActivationsProvider);
    final existingIds = activations.chat.entries
        .where((e) => e.value.contains(lb.id))
        .map((e) => e.key)
        .toSet();

    final available = sessions
        .where((s) => !existingIds.contains(s.sessionId))
        .toList();
    if (available.isEmpty) {
      GlazeToast.show(context, 'lorebook_no_unbound_chats'.tr());
      return;
    }

    final selected = await showChatPicker(
      context,
      title: 'lbc_add_chat'.tr(),
      excludedSessionIds: existingIds,
    );

    if (selected != null) {
      _toggleActivation(lb.id, 'chat', selected.sessionId);
    }
  }
}

void showLorebookConnections(BuildContext context, String lorebookId) {
  GlazeBottomSheet.show<void>(
    context,
    child: LorebookConnectionsSheet(lorebookId: lorebookId),
  );
}
