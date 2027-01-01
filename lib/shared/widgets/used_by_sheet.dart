import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'header_title.dart';
import 'menu_group.dart';
import 'sheet_view.dart';

/// One character, chat or persona something is used by. Its name is looked up while the
/// row is on screen.
class UsedByItem {
  final String id;
  final Future<String> label;
  final VoidCallback onRemove;

  const UsedByItem({
    required this.id,
    required this.label,
    required this.onRemove,
  });
}

/// Where a preset, persona or lorebook is used: in every chat, with some
/// characters, in some chats, or while playing as some personas.
class UsedBySheet extends StatelessWidget {
  final String name;

  /// Whether only one can be in use at a time, so a choice for a chat replaces
  /// the one for its character. Lorebooks add up instead.
  final bool oneAtATime;

  /// Null hides the switch for all chats.
  final bool? everywhere;
  final ValueChanged<bool>? onEverywhere;
  final List<UsedByItem> characters;
  final VoidCallback onAddCharacter;
  final List<UsedByItem> chats;
  final VoidCallback onAddChat;
  final List<UsedByItem> personas;

  /// Null hides the personas: only lorebooks are linked to them.
  final VoidCallback? onAddPersona;

  const UsedBySheet({
    super.key,
    required this.name,
    this.oneAtATime = true,
    this.everywhere,
    this.onEverywhere,
    required this.characters,
    required this.onAddCharacter,
    required this.chats,
    required this.onAddChat,
    this.personas = const [],
    this.onAddPersona,
  });

  @override
  Widget build(BuildContext context) => SheetView(
    titleWidget: HeaderTitle(
      'used_by_title'.tr(args: [name]),
      help: 'connections',
    ),
    showBack: true,
    fitContent: true,
    // Builder so `MediaQuery.paddingOf` reads the inset SheetView puts under
    // its header.
    body: Builder(
      builder: (context) => QuietMenuGroups(
        child: ListView(
          shrinkWrap: true,
          padding: EdgeInsets.only(
            top: MediaQuery.paddingOf(context).top + 4,
            bottom: 16 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            if (everywhere case final value?)
              MenuGroup(
                items: [
                  MenuSwitchItem(
                    label: 'label_global_enabled'.tr(),
                    description: oneAtATime
                        ? 'used_by_everywhere_desc'.tr()
                        : null,
                    value: value,
                    onChanged: (v) => onEverywhere?.call(v),
                  ),
                ],
              ),
            _group(
              title: 'header_characters'.tr(),
              description: 'used_by_characters_desc'.tr(),
              items: characters,
              add: 'lbc_add_character'.tr(),
              addKey: const Key('used_by_add_character'),
              onAdd: onAddCharacter,
            ),
            _group(
              title: 'tab_dialogs'.tr(),
              description: oneAtATime
                  ? 'used_by_chats_desc'.tr()
                  : 'used_by_chats_also_desc'.tr(),
              items: chats,
              add: 'lbc_add_chat'.tr(),
              addKey: const Key('used_by_add_chat'),
              onAdd: onAddChat,
            ),
            if (onAddPersona case final onAdd?)
              _group(
                title: 'menu_personas'.tr(),
                description: 'used_by_personas_desc'.tr(),
                items: personas,
                add: 'lbc_add_persona'.tr(),
                addKey: const Key('used_by_add_persona'),
                onAdd: onAdd,
              ),
          ],
        ),
      ),
    ),
  );

  Widget _group({
    required String title,
    required String description,
    required List<UsedByItem> items,
    required String add,
    required Key addKey,
    required VoidCallback onAdd,
  }) => MenuGroup(
    header: title,
    description: description,
    items: [
      for (final item in items)
        UsedByRow(key: ValueKey('$title ${item.id}'), item: item),
      MenuItem(key: addKey, icon: Icons.add_rounded, label: add, onTap: onAdd),
    ],
  );
}

class UsedByRow extends StatelessWidget {
  final UsedByItem item;

  const UsedByRow({super.key, required this.item});

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: item.label,
    builder: (context, snapshot) => Padding(
      padding: const EdgeInsets.only(left: 16, right: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              snapshot.data ?? '…',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: context.cs.onSurface,
              ),
            ),
          ),
          IconButton(
            tooltip: 'used_by_remove'.tr(),
            onPressed: item.onRemove,
            icon: Icon(
              Icons.close,
              size: 20,
              color: context.cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );
}
