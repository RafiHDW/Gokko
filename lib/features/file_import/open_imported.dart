import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../../core/import/file_recognition.dart';
import '../../shared/shell/desktop/workspace/docked_pages_provider.dart';
import '../../shared/widgets/glaze_sheet.dart';
import '../lorebooks/lorebook_list_screen.dart';
import '../personas/persona_list_screen.dart';
import '../plugins/screens/plugins_screen.dart';
import '../presets/preset_list_screen.dart';
import '../regex/regex_sheet.dart';
import '../settings/setup_section.dart';
import '../settings/theme_library.dart';

/// Whether a chat is the page that is open.
bool isInChat(BuildContext context) => GoRouter.of(
  context,
).routerDelegate.currentConfiguration.uri.path.startsWith('/chat/');

/// Opens the list that files of [kind] end up in. Over an open chat it comes
/// as a page to go back from, as the chat's own tools do.
void openImportedList(BuildContext context, FileKind kind) {
  void open(String view, Widget screen) {
    if (openDocked(context, view)) return;
    if (view == 'plugins' || isInChat(context)) {
      showGlazePage<void>(context: context, builder: (_) => screen);
    } else {
      context.go('/settings/$view');
    }
  }

  switch (kind) {
    case FileKind.character:
      context.go('/characters');
    case FileKind.persona:
      open('personas', const PersonaListScreen());
    case FileKind.lorebook:
      open('lorebooks', const LorebookListScreen());
    case FileKind.regex:
      open('regex', const RegexSheet());
    case FileKind.plugin:
      open('plugins', const PluginsScreen(startExpanded: false));
    case FileKind.theme:
      openThemeLibrary(context);
    case FileKind.preset when isInChat(context):
      showGlazePage<void>(
        context: context,
        builder: (_) => const PresetListScreen(),
      );
    case FileKind.preset:
      context.go(SetupSection.presets.location());
    case FileKind.chat:
      context.go('/');
    case _:
      break;
  }
}
