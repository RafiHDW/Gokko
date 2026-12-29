import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../features/settings/app_settings_provider.dart';
import 'workspace/new_layout_provider.dart';

final forceMobileLayoutProvider = Provider<bool>((ref) {
  // The settings toggle was removed during shell unification, so ignore any
  // previously saved value on Windows to keep desktop users from being stuck
  // in the phone layout.
  if (defaultTargetPlatform == TargetPlatform.windows) return false;
  final settings = ref.watch(appSettingsProvider);
  return settings.value?.forceMobileLayout ?? false;
});

class DesktopScope extends InheritedWidget {
  final bool isDesktop;

  const DesktopScope({
    super.key,
    required this.isDesktop,
    required super.child,
  });

  static DesktopScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DesktopScope>();

  static bool isDesktopOf(BuildContext context) =>
      maybeOf(context)?.isDesktop ?? false;

  @override
  bool updateShouldNotify(DesktopScope oldWidget) =>
      isDesktop != oldWidget.isDesktop;
}

bool isDesktopLayout(BuildContext context) => DesktopScope.isDesktopOf(context);

/// App-wide [DesktopScope], provided above the router by the app's builder.
///
/// The shell provides its own scope around its columns, but everything on the
/// root navigator sits above it — dialogs, sheet windows, pages pushed with
/// `rootNavigator: true`, onboarding. Without this they read "not desktop", so
/// a sheet opened from one of them slid up as a bottom sheet instead of opening
/// as a window. Uses the shell's own rule (see `DesktopShell.build`), so both
/// scopes always agree.
class AppDesktopScope extends ConsumerWidget {
  final Widget child;

  const AppDesktopScope({super.key, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DesktopScope(
      isDesktop:
          isDesktopViewportSize(
            MediaQuery.sizeOf(context),
            androidTablets: ref.watch(newDesktopLayoutProvider),
          ) &&
          !ref.watch(forceMobileLayoutProvider),
      child: child,
    );
  }
}

/// Width at which the app switches to its desktop layout.
const double kDesktopWidthBreakpoint = 768;

/// Shortest side (in logical pixels) at which a touch screen counts as a
/// tablet.
///
/// Used in two places: to decide whether the app may rotate out of portrait at
/// startup (see `main.dart`), and to keep a portrait tablet on the phone layout
/// even when its width clears [kDesktopWidthBreakpoint]. Flutter's window size
/// classes put the tablet/medium cutoff at 600, and an 11" tablet (e.g.
/// 1920x1200 at 2x, a 600dp portrait width) reports exactly that shortest side,
/// while phones stay around 360-430.
const double kTabletShortestSideBreakpoint = 600;

/// Whether a viewport of [size] should use the desktop layout, ignoring the
/// "force mobile layout" setting.
///
/// On iOS, only a wide tablet held in landscape uses the desktop layout. Android
/// follows the same rule in the rebuilt layout ([androidTablets]), and uses
/// bottom navigation at every width in the old one.
bool isDesktopViewportSize(
  Size size, {
  bool androidTablets = kNewDesktopLayout,
}) {
  // Keep the desktop shell down to the minimum supported desktop window width.
  if (defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.macOS) {
    return size.width >= 720;
  }
  final android = defaultTargetPlatform == TargetPlatform.android;
  if (android && !androidTablets || size.width < kDesktopWidthBreakpoint) {
    return false;
  }
  if (!android && defaultTargetPlatform != TargetPlatform.iOS) return true;
  final tablet = size.shortestSide >= kTabletShortestSideBreakpoint;
  return tablet && size.width >= size.height;
}

/// Whether the *window* is desktop-shaped, ignoring the "force mobile layout"
/// setting.
///
/// Use this for UI that must stay reachable regardless of that setting — the
/// settings group holding the switch itself, for one. Everything that should
/// follow the user's choice wants [isDesktopLayout].
bool isWideViewport(BuildContext context) =>
    isDesktopViewportSize(MediaQuery.sizeOf(context));

class DesktopDetection extends StatelessWidget {
  final Widget child;

  const DesktopDetection({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // We can't read forceMobileLayout here without Consumer,
        // so this is used only where force check isn't needed.
        final isDesktop = isDesktopViewportSize(
          Size(constraints.maxWidth, constraints.maxHeight),
        );
        return DesktopScope(isDesktop: isDesktop, child: child);
      },
    );
  }
}
