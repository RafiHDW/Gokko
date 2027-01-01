import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/lorebook_provider.dart';
import 'linked_lorebooks_field.dart';

/// The lorebooks used whenever the user plays as a persona, in its editor.
class PersonaLorebooksField extends ConsumerWidget {
  final String personaId;

  const PersonaLorebooksField({super.key, required this.personaId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final books = ref.read(lorebooksProvider.notifier);
    return LinkedLorebooksField(
      owner: 'persona',
      isLinked: (book, activations) =>
          activations.persona[personaId]?.contains(book.id) ?? false,
      onAdd: (book) => unawaited(books.linkToPersona(book.id, personaId)),
      onRemove: (book) =>
          unawaited(books.unlinkFromPersona(book.id, personaId)),
    );
  }
}
