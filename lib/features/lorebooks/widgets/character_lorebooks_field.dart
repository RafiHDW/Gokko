import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/llm/lorebook_activation.dart';
import '../../../core/models/character.dart';
import '../../../core/models/lorebook.dart';
import '../../../core/state/character_provider.dart';
import '../../../core/state/lorebook_provider.dart';
import 'linked_lorebooks_field.dart';

/// The lorebooks used in every chat with a character, in its editor.
class CharacterLorebooksField extends ConsumerWidget {
  final String characterId;

  /// The card's `world` field as the editor holds it.
  final String? world;
  final VoidCallback onClearWorld;

  const CharacterLorebooksField({
    super.key,
    required this.characterId,
    required this.world,
    required this.onClearWorld,
  });

  /// Whether [book] is the one the card names in its `world` field, the way
  /// SillyTavern links a lorebook.
  bool _isWorld(Lorebook book) =>
      world != null && world!.isNotEmpty && book.name == world;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final character = ref.watch(
      charactersProvider.select(
        (s) => s.value?.where((c) => c.id == characterId).firstOrNull,
      ),
    );
    if (character == null) return const SizedBox.shrink();
    final targets = characterLinkTargets(character);
    final books = ref.read(lorebooksProvider.notifier);
    return LinkedLorebooksField(
      owner: 'character',
      isLinked: (book, activations) =>
          isLinkedToCharacter(book, targets, activations),
      isNamed: _isWorld,
      onAdd: (book) => unawaited(
        books.linkToCharacter([book.id], characterGroupId(character)),
      ),
      onRemove: (book) {
        if (_isWorld(book)) onClearWorld();
        unawaited(books.unlinkFromCharacter(book.id, character));
      },
    );
  }
}
