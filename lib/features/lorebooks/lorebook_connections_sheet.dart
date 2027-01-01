import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/character.dart';
import '../../../core/models/lorebook.dart';
import '../../../core/models/persona.dart';
import '../../../core/state/character_provider.dart';
import '../../../core/state/chat_session_ops_provider.dart';
import '../../../core/state/lorebook_provider.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../../../shared/widgets/used_by_sheet.dart';
import '../../../shared/widgets/glaze_sheet.dart';
import '../character_list/widgets/character_picker_sheet.dart';
import '../chat_history/chat_picker_sheet.dart';
import '../chat_history/used_by_chat_label.dart';
import '../personas/persona_list_controls.dart';
import '../personas/persona_list_provider.dart';
import '../personas/widgets/persona_choices.dart';
import '../../../shared/widgets/glaze_toast.dart';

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

    final books = ref.read(lorebooksProvider.notifier);
    final personas = ref.watch(personaListProvider).value ?? const <Persona>[];

    return UsedBySheet(
      name: lb.name,
      oneAtATime: false,
      everywhere: lb.enabled,
      onEverywhere: (v) =>
          ref.read(lorebooksProvider.notifier).setEnabled(lb.id, v),
      characters: [
        for (final id in characterTargetIds)
          UsedByItem(
            id: id,
            label: _charName(id),
            onRemove: () => _setCharacterActivation(lb.id, id, enabled: false),
          ),
      ],
      onAddCharacter: () => _addCharacterConnection(lb),
      chats: [
        for (final id in chatIds)
          UsedByItem(
            id: id,
            label: usedByChatLabel(ref, id),
            onRemove: () => _toggleActivation(lb.id, 'chat', id),
          ),
      ],
      onAddChat: () => _addChatConnection(lb),
      personas: [
        for (final persona in personas)
          if (activations.persona[persona.id]?.contains(lb.id) ?? false)
            UsedByItem(
              id: persona.id,
              label: Future.value(personaListName(persona)),
              onRemove: () =>
                  unawaited(books.unlinkFromPersona(lb.id, persona.id)),
            ),
      ],
      onAddPersona: () => _addPersonaConnection(lb),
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

  void _addPersonaConnection(Lorebook lb) async {
    final personas = await ref.read(personaListProvider.future);
    final sort = await ref.read(personaSortProvider.future);
    if (!mounted) return;
    final links = ref.read(lorebookActivationsProvider).persona;
    final free = [
      for (final persona in sortPersonas(personas, sort))
        if (!(links[persona.id]?.contains(lb.id) ?? false)) persona,
    ];
    if (free.isEmpty) {
      GlazeToast.show(
        context,
        (personas.isEmpty ? 'lorebook_no_personas' : 'lorebook_all_personas')
            .tr(),
      );
      return;
    }
    final picked = await GlazeBottomSheet.show<Persona>(
      context,
      title: 'lbc_add_persona'.tr(),
      child: PersonaChoices(personas: free),
    );
    if (picked == null || !mounted) return;
    await ref.read(lorebooksProvider.notifier).linkToPersona(lb.id, picked.id);
  }
}

void showLorebookConnections(BuildContext context, String lorebookId) {
  showGlazeSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => LorebookConnectionsSheet(lorebookId: lorebookId),
  );
}
