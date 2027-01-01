import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/lorebook.dart';
import '../../../core/state/lorebook_provider.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_list_screen.dart';
import '../../../shared/widgets/glaze_sheet.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../../shared/widgets/picker_search_field.dart';
import '../../../shared/widgets/sheet_view.dart';
import '../../../shared/widgets/used_by_sheet.dart';

/// The lorebooks a character or persona uses, in its editor: any number of
/// them, each saved as soon as it is picked or removed.
class LinkedLorebooksField extends ConsumerWidget {
  /// Starts the keys of the rows: `character` or `persona`.
  final String owner;
  final bool Function(Lorebook book, LorebookActivations activations) isLinked;

  /// The book the card names itself, which counts as linked too.
  final bool Function(Lorebook book)? isNamed;
  final ValueChanged<Lorebook> onAdd;
  final ValueChanged<Lorebook> onRemove;

  const LinkedLorebooksField({
    super.key,
    required this.owner,
    required this.isLinked,
    this.isNamed,
    required this.onAdd,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final books = ref.watch(lorebooksProvider).value ?? const <Lorebook>[];
    final activations = ref.watch(lorebookActivationsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final book in books)
          if ((isNamed?.call(book) ?? false) || isLinked(book, activations))
            UsedByRow(
              key: ValueKey('${owner}_lorebook_${book.id}'),
              item: UsedByItem(
                id: book.id,
                label: Future.value(book.name),
                onRemove: () => onRemove(book),
              ),
            ),
        MenuItem(
          key: Key('${owner}_lorebooks_choose'),
          icon: Icons.add_rounded,
          label: 'char_lorebooks_choose'.tr(),
          onTap: () => showGlazeSheet<void>(
            context: context,
            useRootNavigator: true,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (_) => _LinkedLorebooksSheet(
              isLinked: isLinked,
              named: {
                for (final book in books)
                  if (isNamed?.call(book) ?? false) book.id,
              },
              onAdd: onAdd,
              onRemove: onRemove,
            ),
          ),
        ),
      ],
    );
  }
}

class _LinkedLorebooksSheet extends ConsumerStatefulWidget {
  final bool Function(Lorebook book, LorebookActivations activations) isLinked;

  /// Books the card names itself when the sheet opens.
  final Set<String> named;
  final ValueChanged<Lorebook> onAdd;
  final ValueChanged<Lorebook> onRemove;

  const _LinkedLorebooksSheet({
    required this.isLinked,
    required this.named,
    required this.onAdd,
    required this.onRemove,
  });

  @override
  ConsumerState<_LinkedLorebooksSheet> createState() =>
      _LinkedLorebooksSheetState();
}

class _LinkedLorebooksSheetState extends ConsumerState<_LinkedLorebooksSheet> {
  final _search = TextEditingController();
  late Set<String> _named = widget.named;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggle(Lorebook book, {required bool linked}) {
    if (!linked) return widget.onAdd(book);
    widget.onRemove(book);
    // Taking one off clears the name on the card, so none is named any more.
    if (_named.contains(book.id)) setState(() => _named = const {});
  }

  @override
  Widget build(BuildContext context) {
    final activations = ref.watch(lorebookActivationsProvider);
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
                  _named.contains(book.id) ||
                  widget.isLinked(book, activations);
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
