import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../desktop_floating_provider.dart';

/// Where a page is docked in the rebuilt desktop layout. Each place keeps its
/// own open page, so switching tabs and coming back finds it as it was.
const kChatPlace = 'chat';
const kSettingsPlace = 'settings';
const kPresetsPlace = 'setup-presets';

String dockPlaceOf(Uri location) {
  final path = location.path;
  if (path.startsWith('/chat/')) return kChatPlace;
  if (path == '/settings') return kSettingsPlace;
  if (path == '/setup') {
    final section = location.queryParameters['section'];
    return section == null || section == 'presets' ? kPresetsPlace : 'setup';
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

/// The narrowest a chat stays while a page is open beside it.
const double _chatMinWidth = 480;

class DockLayout {
  const DockLayout(this.mode, {this.listWidth = 0, this.paneWidth = 0});

  /// [width] is the room beside the sidebar.
  factory DockLayout.of(String place, double width, {bool hasPresets = true}) {
    if (place == kSettingsPlace || (place == kPresetsPlace && hasPresets)) {
      return DockLayout(
        DockMode.list,
        listWidth: width >= 1600
            ? 360
            : width >= 960
            ? 300
            // Setup's three tabs still fit.
            : 272,
      );
    }
    if (place == kChatPlace && width >= _chatMinWidth + 400) {
      return DockLayout(
        DockMode.beside,
        paneWidth: math.min(
          (width * .42).clamp(400.0, 620.0),
          width - _chatMinWidth,
        ),
      );
    }
    return const DockLayout(DockMode.cover);
  }

  final DockMode mode;
  final double listWidth;
  final double paneWidth;
}

/// The page docked at a place, on top of any other still closing there.
final dockedPageProvider = Provider.family<DesktopWindow?, String>(
  (ref, place) => dockedAt(ref.watch(desktopWindowsProvider), place),
);

DesktopWindow? dockedAt(List<DesktopWindow> windows, String place) {
  for (final window in windows.reversed) {
    if (window.place == place) return window;
  }
  return null;
}
