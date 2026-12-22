import 'package:flutter_riverpod/legacy.dart';

/// The two halves of the chat drawer.
enum ChatDrawerTab { tools, actions }

/// Selected drawer tab, null until one is picked. Until then the drawer opens on
/// its first tab: Actions over the keyboard, where most of Tools is in the chat's
/// menu too, and Tools in the desktop sidebar, which is the list of tools.
///
/// App-scoped rather than panel state: the drawer panel is unmounted the moment
/// the drawer closes (see `renderDrawer` in `chat_screen.dart`), so local state
/// would snap back to the first tab on every reopen. Kept here, the drawer comes back
/// on the tab the user left it on.
final chatDrawerTabProvider = StateProvider<ChatDrawerTab?>((ref) => null);
