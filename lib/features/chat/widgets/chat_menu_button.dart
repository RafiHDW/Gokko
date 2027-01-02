import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/active_selection_provider.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_popup_menu.dart';
import '../../plugins/widgets/plugin_action_cards.dart';
import '../../settings/api_list_provider.dart';
import '../../settings/chat_customize_screen.dart';
import '../services/drawer_item_launcher.dart';
import 'chat_quick_switchers.dart';

enum ChatMenuAction {
  newChat(Icons.add_comment_outlined, 'action_new_session'),
  inspector(Icons.travel_explore_rounded, 'prompt_inspector_title'),
  memory(Icons.subject_rounded, 'memory_sheet_title'),
  api(Icons.cloud_outlined, 'chat_menu_api'),
  preset(Icons.description_outlined, 'chat_menu_preset'),
  lorebooks(Icons.library_books_outlined, 'label_lorebooks'),
  personas(Icons.manage_accounts_outlined, 'menu_personas'),
  pictures(Icons.brush_outlined, 'images_title'),
  customize(Icons.palette_outlined, 'chat_customize_title');

  const ChatMenuAction(this.icon, this.labelKey);

  final IconData icon;
  final String labelKey;
}

/// Another chat, then what answers and as whom, what it knows, and how it looks
/// and what was sent.
const _groups = [
  [ChatMenuAction.newChat],
  [ChatMenuAction.api, ChatMenuAction.preset, ChatMenuAction.personas],
  [ChatMenuAction.lorebooks, ChatMenuAction.memory],
  [ChatMenuAction.pictures, ChatMenuAction.customize, ChatMenuAction.inspector],
];

typedef _PluginItem = ({PluginActionKind kind, PluginActionEntry entry});

/// The chat header's menu button: a dropdown with the chat's tools.
class ChatMenuButton extends ConsumerWidget {
  const ChatMenuButton({
    super.key,
    required this.charId,
    required this.sessionId,
    this.flat = false,
  });

  final String charId;
  final String? sessionId;
  final bool flat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plugins = [
      for (final kind in PluginActionKind.values)
        for (final entry in pluginActionEntries(ref, context, kind))
          (kind: kind, entry: entry),
    ];
    return ChatHeaderIconButton(
      icon: Icons.more_vert_rounded,
      tooltip: 'chat_menu'.tr(),
      flat: flat,
      onTap: () => unawaited(_open(context, ref, plugins)),
    );
  }

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    List<_PluginItem> plugins,
  ) async {
    final button = context.findRenderObject()! as RenderBox;
    final picked = await showGlazePopupMenu<Object>(
      context: context,
      anchor: button.localToGlobal(Offset.zero) & button.size,
      items: [
        for (final (index, group) in _groups.indexed) ...[
          if (index > 0) const PopupMenuDivider(height: 9),
          for (final action in group)
            PopupMenuItem(
              value: action,
              height: 48,
              child: _MenuRow(
                action: action,
                charId: charId,
                sessionId: sessionId,
              ),
            ),
        ],
        if (plugins.isNotEmpty) const PopupMenuDivider(height: 9),
        for (final item in plugins)
          PopupMenuItem(
            value: item,
            height: 48,
            // Always the puzzle piece and the plugin's name, so a plugin's row
            // cannot pass for one of the app's own.
            child: _MenuRowLayout(
              icon: Icons.extension_rounded,
              label: item.entry.label,
              value: item.entry.pluginName,
            ),
          ),
      ],
    );
    if (picked == null || !context.mounted) return;
    if (picked is ChatMenuAction) return _run(context, ref, picked);
    if (picked is _PluginItem) {
      return runPluginAction(
        context,
        ref,
        charId: charId,
        kind: picked.kind,
        entry: picked.entry,
      );
    }
  }

  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    ChatMenuAction action,
  ) {
    Future<void> tool(String id) =>
        DrawerItemLauncher(ref: ref, charId: charId).open(context, id);
    return switch (action) {
      ChatMenuAction.newChat => startNewChat(context, ref, charId),
      ChatMenuAction.inspector => tool('inspector'),
      ChatMenuAction.memory => tool('memory'),
      ChatMenuAction.api => showChatModelPicker(context, ref, charId: charId),
      ChatMenuAction.preset => showChatPresetSwitcher(
        context,
        ref,
        charId: charId,
        sessionId: sessionId,
      ),
      ChatMenuAction.lorebooks => tool('lorebooks'),
      ChatMenuAction.personas => tool('personas'),
      ChatMenuAction.pictures => tool('images'),
      ChatMenuAction.customize => openChatCustomize(context),
    };
  }
}

/// One row: glyph, name, and what is in use now.
class _MenuRow extends ConsumerWidget {
  const _MenuRow({
    required this.action,
    required this.charId,
    required this.sessionId,
  });

  final ChatMenuAction action;
  final String charId;
  final String? sessionId;

  String? _value(WidgetRef ref) {
    final chat = (charId: charId, sessionId: sessionId);
    switch (action) {
      case ChatMenuAction.api:
        final api = ref.watch(activeApiConfigProvider);
        if (api == null) return null;
        return api.model.isNotEmpty ? api.model : api.name;
      case ChatMenuAction.preset:
        return ref.watch(effectivePresetForChatProvider(chat))?.name;
      case ChatMenuAction.personas:
        return ref.watch(effectivePersonaForChatProvider(chat))?.name;
      case _:
        return null;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => _MenuRowLayout(
    icon: action.icon,
    label: action.labelKey.tr(),
    value: _value(ref) ?? '',
  );
}

class _MenuRowLayout extends StatelessWidget {
  const _MenuRowLayout({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    // At large text sizes the name needs the whole row.
    final roomy = MediaQuery.textScalerOf(context).scale(15) < 22;
    return Row(
      children: [
        Icon(icon, size: 20, color: cs.onSurfaceVariant),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 15, color: cs.onSurface),
          ),
        ),
        if (roomy && value.isNotEmpty) ...[
          const SizedBox(width: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 112),
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ],
    );
  }
}
