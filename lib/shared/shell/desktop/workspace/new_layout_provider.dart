import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

/// Whether the desktop layout is the rebuilt one: a full-height sidebar and
/// one header per page, instead of the tab bar and the floating windows.
///
/// Off in every build until the rebuild is finished and approved. Try it with
/// `flutter run -d windows --dart-define=GOKKO_NEW_DESKTOP=true`.
final newDesktopLayoutProvider = Provider<bool>(
  (ref) => const bool.fromEnvironment('GOKKO_NEW_DESKTOP'),
);

/// True while the rebuilt layout is on screen. The app's title bar, which sits
/// outside the router, then draws only its window buttons: the sidebar and the
/// page header run up to the top edge under it.
final desktopWorkspaceShownProvider = StateProvider<bool>((ref) => false);
