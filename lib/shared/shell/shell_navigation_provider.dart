import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';

import 'shell_header_provider.dart';
import 'nav_retap_provider.dart';

/// The live [StatefulNavigationShell], published by [ShellScreen] so widgets
/// that sit *outside* the shell can still drive branch navigation.
///
/// The desktop sidebar is built by `DesktopShell`, which wraps the shell
/// route rather than living inside it, so `StatefulNavigationShell.of(context)`
/// finds nothing there. Without this they had to fall back to
/// `context.go('/characters')`, which jumps to a branch's *root* instead of
/// restoring where that branch was left — the desktop sidebar replaces the
/// bottom nav bar, so it should switch branches the same way the bar does.
final shellNavigationProvider = StateProvider<StatefulNavigationShell?>(
  (ref) => null,
);

/// Chat is presented above the shell, but GoRouter records its URL as the
/// last location of the Chats branch. Selecting Chats always shows history.
/// The existing history page stays mounted, including its search and offset.
void selectShellBranch(StatefulNavigationShell shell, int index) {
  shell.goBranch(
    index,
    initialLocation:
        index == kDialogsBranchIndex || index == shell.currentIndex,
  );
}

/// Switches to [branchIndex] the way [GlassNavBar] does: restore the branch's
/// last location, or reset it to the branch root when it is already current.
///
/// Uses [fallbackLocation] when entering the shell from a standalone route or
/// when the shell has yet to publish itself.
void goShellBranch(
  BuildContext context,
  WidgetRef ref,
  int branchIndex, {
  required String fallbackLocation,
}) {
  final shell = ref.read(shellNavigationProvider);
  final path = GoRouterState.of(context).uri.path;
  if (shell == null ||
      (shellBranchForLocation(path) == null && !path.startsWith('/chat/'))) {
    context.go(fallbackLocation);
    return;
  }
  selectShellBranch(shell, branchIndex);
}
