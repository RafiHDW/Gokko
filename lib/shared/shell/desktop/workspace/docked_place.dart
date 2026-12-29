import '../../../../features/settings/setup_section.dart';
import 'docked_pages_provider.dart';

/// Where a page is docked in the desktop layout. Each place keeps its
/// own open page, so switching tabs and coming back finds it as it was.
const kChatPlace = 'chat';
const kSettingsPlace = 'settings';
const kPresetsPlace = 'setup-presets';
const kConnectionPlace = 'setup-api';
const kAgentsPlace = 'setup-agents';

/// Whether [place] is a list with an item of it always open beside it.
bool isListPlace(String place) =>
    place == kSettingsPlace ||
    place == kPresetsPlace ||
    place == kConnectionPlace ||
    place == kAgentsPlace;

String dockPlaceOf(Uri location) {
  final path = location.path;
  if (path.startsWith('/chat/')) return kChatPlace;
  if (path == '/settings') return kSettingsPlace;
  if (path == '/setup') {
    return switch (SetupSection.fromUri(location)) {
      SetupSection.presets => kPresetsPlace,
      SetupSection.api => kConnectionPlace,
      SetupSection.agents => kAgentsPlace,
    };
  }
  return path;
}

/// How the page area is shared between the page itself and a docked one.
enum DockMode {
  /// The page is a list and the docked page is the open item, beside it.
  list,

  /// The docked page sits at the end, with the chat still in view.
  beside,

  /// No room for both: the docked page covers the page until it is closed.
  cover,
}

/// The room at any place but a chat, which has rules of its own (`ChatRoom`):
/// the page is a list with its open item beside it where it has [items], and
/// has all of it otherwise.
DockMode dockModeOf(String place, {required bool items}) =>
    items && isListPlace(place) ? DockMode.list : DockMode.cover;

/// The page docked at [place], on top of any other still closing there.
DockedPage? dockedAt(List<DockedPage> pages, String place) {
  for (final page in pages.reversed) {
    if (page.place == place) return page;
  }
  return null;
}
