import 'package:flutter_riverpod/legacy.dart';

/// True while the desktop layout is on screen. The app's title bar, which sits
/// outside the router, then draws only its window buttons: the sidebar and the
/// page header run up to the top edge under it.
final desktopWorkspaceShownProvider = StateProvider<bool>((ref) => false);
