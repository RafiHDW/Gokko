import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/services/chat_import_export.dart';
import '../../../core/state/active_selection_provider.dart';
import '../../../shared/shell/desktop/desktop_floating_provider.dart';
import '../../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../../shared/shell/desktop/sidebar_sheet_provider.dart';
import '../../../shared/shell/desktop/workspace/docked_place.dart';
import '../../../shared/shell/desktop/workspace/new_layout_provider.dart';
import '../../../shared/widgets/glaze_error_dialog.dart';
import '../../../shared/widgets/glaze_toast.dart';
import '../../character_list/character_detail_launcher.dart';
import '../../glossary/glossary_sheet.dart';
import '../../image_gen/image_gen_screen.dart';
import '../../lorebooks/lorebook_list_screen.dart';
import '../../personas/persona_list_screen.dart';
import '../../plugins/screens/plugins_screen.dart';
import '../../presets/preset_list_provider.dart';
import '../../presets/preset_list_screen.dart';
import '../../regex/regex_sheet.dart';
import '../../settings/api_settings_screen.dart';
import '../chat_actions_service.dart';
import '../chat_provider.dart';
import '../widgets/authors_note_sheet.dart';
import '../widgets/memory_sheet.dart';
import '../widgets/prompt_inspector_sheet.dart';
import '../widgets/session_picker_sheet.dart';
import '../../../shared/widgets/glaze_sheet.dart';

/// Opens the sheet behind a Tools-tab card, by card id.
///
/// Lived inside the drawer panel until the composer's pinned row could hold
/// tools too: a pinned card is tapped from the input bar, where the drawer is
/// not even mounted, so the behaviour had to stop being the panel's private
/// state. Every sheet here opens on the root navigator, so any context in the
/// chat route drives it.
class DrawerItemLauncher {
  final WidgetRef ref;
  final String charId;

  /// Hides the hosting drawer before an item navigates away from the chat.
  /// Null when the launcher runs from the composer's pinned row, where there is
  /// no open drawer to get out of the way.
  final VoidCallback? onClose;

  const DrawerItemLauncher({
    required this.ref,
    required this.charId,
    this.onClose,
  });

  /// Runs the card named [itemId]. Unknown ids are ignored — a stored layout or
  /// a pinned button may still name a card this build has dropped.
  Future<void> open(BuildContext context, String itemId) async {
    // On desktop the drawer lives in the right sidebar, and a card opens there
    // too: as a panel beside the strip, which a second tap on the card closes.
    // Editors inside those screens open in windows of their own.
    if (isDesktopLayout(context) &&
        toggleChatTool(
          context,
          ref,
          itemId,
          charId: charId,
          presetId: _chatPresetId(),
        )) {
      return;
    }
    switch (itemId) {
      case 'inspector':
        await showPromptInspectorSheet(context, charId);
      case 'memory':
        await showMemorySheet(context, charId);
      case 'sessions':
        await _showSessionsSheet(context);
      case 'char-card':
        final result = await showCharacterDetailSheet(context, charId);
        if (result != null && result.isNotEmpty && context.mounted) {
          // Real navigation away from the chat - close the panel first.
          onClose?.call();
          context.go(result);
        }
      case 'lorebooks':
        await showGlazePage<void>(
          context: context,
          builder: (_) => const LorebookListScreen(),
        );
      case 'regex':
        final presetId = _chatPresetId();
        await showGlazePage<void>(
          context: context,
          builder: (_) => RegexSheet(presetId: presetId),
        );
      case 'api':
        await showGlazePage<void>(
          context: context,
          builder: (_) => const ApiSettingsScreen(),
        );
      case 'presets':
        await showGlazePage<void>(
          context: context,
          builder: (_) => PresetListScreen(charId: charId),
        );
      case 'personas':
        await showGlazePage<void>(
          context: context,
          builder: (_) => const PersonaListScreen(forChat: true),
        );
      case 'authors-note':
        await showAuthorsNoteSheet(context, charId);
      case 'glossary':
        await GlossarySheet.show(context);
      case 'plugins':
        await showGlazePage<void>(
          context: context,
          builder: (_) => const PluginsSheet(),
        );
      case 'images':
        await openImageGenScreen(context);
    }
  }

  /// The preset this chat uses when it is not the one the regex sheet shows by
  /// itself, so the sheet lists the scripts that run here. Null otherwise.
  String? _chatPresetId() {
    final id = ref
        .read(
          effectivePresetForChatProvider((
            charId: charId,
            sessionId: ref.read(chatProvider(charId)).value?.session?.id,
          )),
        )
        ?.id;
    final shown =
        ref.read(activePresetIdProvider) ??
        ref.read(presetListProvider).value?.firstOrNull?.id;
    return id == shown ? null : id;
  }

  Future<void> _showSessionsSheet(BuildContext context) async {
    final currentSession = ref.read(chatProvider(charId)).value?.session;
    if (currentSession == null) return;

    if (!context.mounted) return;
    // The same picker the character catalog opens — see
    // `showSessionPickerSheet`. Only what a pick does differs: here it switches
    // the open chat in place instead of routing to it.
    final result = await showSessionPickerSheet(context, charId: charId);
    if (result == null || !context.mounted) return;
    await applySessionPick(context, ref, charId, result);
  }
}

/// Opens tool [id] beside the chat on desktop, or closes it when it is the one
/// open there. False for a card that has no screen of that kind: the character
/// card, with its own actions and its editor to open.
bool toggleChatTool(
  BuildContext context,
  WidgetRef ref,
  String id, {
  String? charId,
  String? presetId,
}) {
  if (chatToolScreen(id, charId: charId, presetId: presetId) == null) {
    return false;
  }
  if (!ref.read(newDesktopLayoutProvider)) {
    // Everything read here is read now: the builder runs once the panel
    // mounts, by which time the drawer that launched it may be gone.
    togglePanelInRightSidebar(
      ref,
      SidebarPanel(
        id: id,
        builder: (_) => chatToolScreen(id, charId: charId, presetId: presetId)!,
      ),
    );
    return true;
  }
  final view = Uri(
    path: 'chat-tool',
    queryParameters: {'id': id, 'char': ?charId, 'preset': ?presetId},
  ).toString();
  final open = ref.read(dockedPageProvider(kChatPlace));
  if (open?.rootView == view) {
    ref.read(desktopWindowsProvider.notifier).requestClose(open!.id);
    return true;
  }
  return floatOnDesktop(context, view);
}

/// The screen of chat tool [id] on desktop, or null for one without.
Widget? chatToolScreen(String id, {String? charId, String? presetId}) =>
    switch (id) {
      'inspector' when charId != null => PromptInspectorSheet(charId: charId),
      'memory' when charId != null => MemorySheet(charId: charId),
      'sessions' when charId != null => SessionPickerPanel(
        charId: charId,
        onPicked: (context, ref, result) =>
            applySessionPick(context, ref, charId, result),
      ),
      'lorebooks' => const LorebookListScreen(startExpanded: true),
      'regex' => RegexSheet(startExpanded: true, presetId: presetId),
      'api' => const ApiSettingsScreen(startExpanded: true),
      'presets' => PresetListScreen(startExpanded: true, charId: charId),
      'personas' => const PersonaListScreen(startExpanded: true, forChat: true),
      'authors-note' when charId != null => AuthorsNoteSheet(charId: charId),
      'glossary' => const GlossarySheet(startExpanded: true),
      'plugins' => const PluginsSheet(startExpanded: true),
      _ => null,
    };

/// Carries out what was picked in the session picker for [charId]'s chat:
/// switches to that session, starts a new one, or imports a chat file.
///
/// Takes the [ref] of whoever holds the picker — the drawer for the sheet, the
/// panel itself on desktop, which outlives the drawer that opened it.
Future<void> applySessionPick(
  BuildContext context,
  WidgetRef ref,
  String charId,
  SessionPickerResult result,
) async {
  switch (result.action) {
    case SessionPickerAction.open:
      final target = result.session!.sessionIndex;
      final current = ref
          .read(chatProvider(charId))
          .value
          ?.session
          ?.sessionIndex;
      if (target == current) return;
      try {
        await ref
            .read(chatProvider(charId).notifier)
            .switchSession(target)
            .timeout(const Duration(seconds: 30));
      } catch (error) {
        if (context.mounted) {
          GlazeErrorDialog.show(
            context,
            error,
            prefix: 'error_switch_chat_session_failed'.tr(),
          );
        }
      }
    case SessionPickerAction.newSession:
      await ref.read(chatProvider(charId).notifier).newSession();
    case SessionPickerAction.importChat:
      await _importChat(context, ref, charId);
  }
}

Future<void> _importChat(
  BuildContext context,
  WidgetRef ref,
  String charId,
) async {
  final result = await FilePicker.pickFiles(
    type: Platform.isIOS ? FileType.any : FileType.custom,
    allowedExtensions: Platform.isIOS ? null : ['jsonl', 'json'],
    allowMultiple: false,
    withData: false,
  );
  if (result == null || result.files.isEmpty) return;
  final file = result.files.first;
  final filePath = file.path;
  try {
    ChatImportSaveResult saveResult;
    if (file.bytes != null) {
      final importResult = importChatFromJsonlString(utf8.decode(file.bytes!));
      saveResult = await ref
          .read(chatActionsServiceProvider)
          .importChatFromResult(charId, importResult);
    } else if (filePath != null) {
      saveResult = await ref
          .read(chatActionsServiceProvider)
          .importChat(charId, filePath);
    } else {
      return;
    }
    if (!context.mounted) return;
    final count = saveResult.count;
    final sessionIndex = saveResult.sessionIndex;
    if (count > 0 && sessionIndex != null) {
      // The sessions sheet has already resolved and closed itself by the
      // time this runs (`showSessionPickerSheet` pops with the picked
      // action), so there is nothing left here to pop.
      context.go('/chat/$charId?session=$sessionIndex');
    }
    GlazeToast.show(
      context,
      saveResult.withSkipped(
        count == 0
            ? 'chat_import_empty'.tr()
            : 'chat_import_count'.plural(count),
      ),
    );
  } catch (e) {
    if (context.mounted) {
      GlazeErrorDialog.show(
        context,
        e,
        prefix: 'error_import_failed_prefix'.tr(),
      );
    }
  }
}
