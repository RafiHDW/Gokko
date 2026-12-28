import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/llm/lorebook_activation.dart';
import '../../../core/models/character.dart';
import '../../../core/models/lorebook.dart';
import '../../../core/state/character_provider.dart';
import '../../../core/state/lorebook_provider.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_list_screen.dart';
import '../../../shared/widgets/glaze_sheet.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../../shared/widgets/picker_search_field.dart';
import '../../../shared/widgets/sheet_view.dart';
import '../../../shared/widgets/used_by_sheet.dart';

/// Whether [book] is the one the card names in its `world` field, the way
/// SillyTavern links a lorebook.
bool _isWorldOf(Lorebook book, String? world) =>
    world != null && world.isNotEmpty && book.name == world;

/// The lorebooks used in every chat with a character, in its editor: any
/// number of them, each saved as soon as it is picked or removed.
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final character = ref.watch(
      charactersProvider.select(
        (s) => s.value?.where((c) => c.id == characterId).firstOrNull,
      ),
    );
    if (character == null) return const SizedBox.shrink();
    final books = ref.watch(lorebooksProvider).value ?? const <Lorebook>[];
    final activations = ref.watch(lorebookActivationsProvider);
    final targets = characterLinkTargets(character);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final book in books)
          if (_isWorldOf(book, world) ||
              isLinkedToCharacter(book, targets, activations))
            UsedByRow(
              key: ValueKey('character_lorebook_${book.id}'),
              item: UsedByItem(
                id: book.id,
                label: Future.value(book.name),
                onRemove: () => _remove(ref, book, character),
              ),
            ),
        MenuItem(
          key: const Key('character_lorebooks_choose'),
          icon: Icons.add_rounded,
          label: 'char_lorebooks_choose'.tr(),
          onTap: () => showGlazeSheet<void>(
            context: context,
            useRootNavigator: true,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (_) => _CharacterLorebooksSheet(
              character: character,
              world: world,
              onRemove: (book) => _remove(ref, book, character),
            ),
          ),
        ),
      ],
    );
  }

  void _remove(WidgetRef ref, Lorebook book, Character character) {
    if (_isWorldOf(book, world)) onClearWorld();
    unawaited(
      ref
          .read(lorebooksProvider.notifier)
          .unlinkFromCharacter(book.id, character),
    );
  }
}

class _CharacterLorebooksSheet extends ConsumerStatefulWidget {
  final Character character;
  final String? world;
  final ValueChanged<Lorebook> onRemove;

  const _CharacterLorebooksSheet({
    required this.character,
    required this.world,
    required this.onRemove,
  });

  @override
  ConsumerState<_CharacterLorebooksSheet> createState() =>
      _CharacterLorebooksSheetState();
}

class _CharacterLorebooksSheetState
    extends ConsumerState<_CharacterLorebooksSheet> {
  final _search = TextEditingController();
  late String? _world = widget.world;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggle(Lorebook book, {required bool linked}) {
    if (!linked) {
      unawaited(
        ref.read(lorebooksProvider.notifier).linkToCharacter([
          book.id,
        ], characterGroupId(widget.character)),
      );
      return;
    }
    widget.onRemove(book);
    if (_isWorldOf(book, _world)) setState(() => _world = null);
  }

  @override
  Widget build(BuildContext context) {
    final activations = ref.watch(lorebookActivationsProvider);
    final targets = characterLinkTargets(widget.character);
    final query = _search.text.trim().toLowerCase();
    final books = [
      for (final book in ref.watch(lorebooksProvider).value ?? <Lorebook>[])
        if (book.name.toLowerCase().contains(query)) book,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return SheetView(
      title: 'char_lorebooks_choose'.tr(),
      headerBottom: PickerSearchField(
        controller: _search,
        hint: 'lorebook_search_hint'.tr(),
        onChanged: (_) => setState(() {}),
      ),
      body: Builder(
        builder: (context) {
          final padding = MediaQuery.paddingOf(context);
          final insets = EdgeInsets.only(
            top: padding.top + 4,
            bottom: padding.bottom + 16,
          );
          if (books.isEmpty) {
            return Padding(
              padding: insets,
              child: GlazeListEmptyNote(label: 'search_no_results'.tr()),
            );
          }
          return ListView.builder(
            padding: insets,
            itemCount: books.length,
            itemBuilder: (context, i) {
              final book = books[i];
              final linked =
                  _isWorldOf(book, _world) ||
                  isLinkedToCharacter(book, targets, activations);
              return Material(
                type: MaterialType.transparency,
                child: CheckboxListTile(
                  key: ValueKey('pick_lorebook_${book.id}'),
                  value: linked,
                  onChanged: (_) => _toggle(book, linked: linked),
                  title: Text(
                    book.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, color: context.cs.onSurface),
                  ),
                  subtitle: book.enabled
                      ? Text(
                          'char_lorebooks_everywhere'.tr(),
                          style: TextStyle(
                            fontSize: 13,
                            color: context.cs.onSurfaceVariant,
                          ),
                        )
                      : null,
                ),
              );
            },
          );
        },
      ),
    );
  }
}
