import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateController;
import 'package:go_router/go_router.dart';

import '../../../core/platform/desktop_window.dart';
import '../../../features/chat_history/chat_history_selection_provider.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/glaze_background.dart';
import '../animated_header_below.dart';
import '../nav_retap_provider.dart';
import '../shell_header_provider.dart';
import '../title_bar_header.dart';
import 'app_title_bar.dart' show kAppTitleBarHeight;
import 'desktop_file_drop.dart';
import 'workspace/docked_pages_provider.dart';
import 'desktop_layout_provider.dart';
import 'desktop_search.dart';
import 'workspace/workspace_shown_provider.dart';
import 'workspace/side_nav.dart';
import 'workspace/side_nav_state.dart';
import 'workspace/chat_tools_state.dart';
import 'workspace/column_motion.dart';
import 'workspace/docked_place.dart';
import 'workspace/page_area.dart';
import 'workspace/workspace_main.dart';

/// Hands Android's back button to [onBack] first. Other platforms have none.
class _BackButton extends StatelessWidget {
  const _BackButton({required this.onBack, required this.child});

  final Future<bool> Function() onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      defaultTargetPlatform == TargetPlatform.android
      ? BackButtonListener(onBackButtonPressed: onBack, child: child)
      : child;
}

class DesktopShell extends ConsumerStatefulWidget {
  final Widget child;

  const DesktopShell({super.key, required this.child});

  @override
  ConsumerState<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends ConsumerState<DesktopShell>
    with SingleTickerProviderStateMixin {
  /// How far the sidebar is folded: 0 with labels, 1 as a rail of icons.
  late final AnimationController _fold;
  bool? _folded;

  /// Kept for [dispose], where `ref` can no longer be read.
  late final StateController<bool> _workspaceShown;

  @override
  void initState() {
    super.initState();
    // The phone layout never folds it, but disposes of it all the same.
    _fold = AnimationController(vsync: this, duration: ColumnMotion.duration);
    _workspaceShown = ref.read(desktopWorkspaceShownProvider.notifier);
  }

  @override
  void dispose() {
    _fold.dispose();
    // A page outside the shell needs the whole title bar back.
    final shown = _workspaceShown;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (shown.mounted) shown.state = false;
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final forceMobile = ref.watch(forceMobileLayoutProvider);
    final uri = GoRouterState.of(context).uri;
    final location = uri.path;
    final inChat = location.startsWith('/chat/');
    final navState = ref.watch(sideNavStateProvider);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isDesktop =
            isDesktopViewportSize(Size(width, constraints.maxHeight)) &&
            !forceMobile;

        _publishWorkspaceShown(isDesktop);
        if (!isDesktop) {
          return DesktopScope(isDesktop: false, child: widget.child);
        }
        return DesktopScope(
          isDesktop: true,
          child: Builder(
            builder: (context) => _buildDesktopLayout(
              context,
              columns: _workspaceColumns(
                context,
                uri: uri,
                currentIndex: _currentIndex(location, inChat),
                windowWidth: width,
                navCollapsed: sideNavCollapsed(navState, width),
              ),
            ),
          ),
        );
      },
    );
  }

  int? _currentIndex(String location, bool inChat) {
    if (inChat) return kDialogsBranchIndex;
    if (location.startsWith('/character/')) return kCharactersBranchIndex;
    if (location == '/sync') return kSettingsBranchIndex;
    return shellBranchForLocation(location);
  }

  /// Ctrl+K searches, Escape steps the docked page back, and Ctrl+W closes it.
  /// The item open beside its list has no page to close to.
  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.keyK &&
        HardwareKeyboard.instance.isControlPressed) {
      openDesktopSearch(context, ref);
      return KeyEventResult.handled;
    }
    final escape = event.logicalKey == LogicalKeyboardKey.escape;
    final ctrlW =
        event.logicalKey == LogicalKeyboardKey.keyW &&
        HardwareKeyboard.instance.isControlPressed;
    return (escape || ctrlW) && _leaveDocked(step: escape)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  /// Android's back button, before the page underneath gets it. A route on top
  /// of the shell, such as a page opened in place, takes its own.
  Future<bool> _systemBack() async {
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return false;
    return _leaveDocked(step: true);
  }

  /// Steps the docked page back one level, or closes it with [step] off.
  /// Returns false when there is nothing to leave.
  bool _leaveDocked({required bool step}) {
    // Reached from the chat beside a page that was opened in place.
    final placed = ref.read(placedPagesProvider);
    if (placed.isNotEmpty) {
      unawaited(placed.last.leave());
      return true;
    }
    final selection = ref.read(chatHistorySelectionProvider);
    if (step && selection.active) {
      ref.read(chatHistorySelectionProvider.notifier).clear();
      return true;
    }
    final place = dockPlaceOf(GoRouterState.of(context).uri);
    final page = dockedAt(ref.read(dockedPagesProvider), place);
    final list = isListPlace(place);
    final pages = ref.read(dockedPagesProvider.notifier);
    if (page == null) {
      final tools = ref.read(chatToolsStateProvider);
      if (place != kChatPlace || !tools.over) return false;
      ref.read(chatToolsStateProvider.notifier).show(false, width: 0);
      return true;
    }
    if (step || list) {
      // The item open beside its list stays; its own inner levels do not.
      if (list && !page.canGoBack && !pages.hasInnerBack(page.id)) {
        return false;
      }
      pages.stepBack(page.id);
    } else {
      pages.requestClose(page.id);
    }
    return true;
  }

  Widget _buildDesktopLayout(BuildContext context, {required Widget columns}) {
    // The app draws edge-to-edge, so the status bar floats over the content.
    // Inset the desktop chrome by its height — on a tablet held in landscape it
    // would otherwise cover the header row. [GlazeBackground] stays full-bleed
    // behind the inset.
    //
    // The layout reaches up under the app's own title bar, which only draws
    // the window buttons over it.
    final topInset =
        MediaQuery.paddingOf(context).top -
        (usesCustomAppTitleBar ? kAppTitleBarHeight : 0);
    return FocusScope(
      autofocus: true,
      skipTraversal: true,
      onKeyEvent: _handleKey,
      child: _BackButton(
        onBack: _systemBack,
        child: DesktopFileDrop(
          child: GlazeBackground(
            child: Padding(
              padding: EdgeInsets.only(top: topInset),
              // The inset is spent here, once. Left in the MediaQuery, every
              // screen in the columns added it again — the chat header and the
              // character list's first row slid down by a whole title bar.
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: columns,
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _foldNav(bool folded) {
    if (_folded == folded) return;
    final first = _folded == null;
    _folded = folded;
    final still = first || MediaQuery.disableAnimationsOf(context);
    if (first) {
      _fold.value = folded ? 1 : 0;
      return;
    }
    // Not while building: it tells the columns to move.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _folded != folded) return;
      _fold.animateTo(
        folded ? 1 : 0,
        duration: still ? Duration.zero : ColumnMotion.duration,
        curve: ColumnMotion.curve,
      );
    });
  }

  /// A full-height sidebar, then the page under its own header.
  ///
  /// The page is laid out at once for the room it ends up with, and moves its
  /// columns there in step with the sidebar.
  Widget _workspaceColumns(
    BuildContext context, {
    required Uri uri,
    required int? currentIndex,
    required double windowWidth,
    required bool navCollapsed,
  }) {
    _foldNav(navCollapsed);
    final open = sideNavWidth(windowWidth, collapsed: false);
    final width = sideNavWidth(windowWidth, collapsed: navCollapsed);
    final navWidth = _fold.drive(
      Tween<double>(begin: open, end: kSideNavRailWidth),
    );
    return Stack(
      children: [
        Positioned(
          left: width,
          top: 0,
          right: 0,
          bottom: 0,
          child: MediaQuery.removePadding(
            context: context,
            removeLeft: true,
            removeTop: true,
            child: WorkspaceMain(
              location: uri,
              currentIndex: currentIndex,
              navWidth: navWidth,
              navWidthAtRest: width,
              page: _buildWorkspace(),
            ),
          ),
        ),
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          child: DesktopSideNav(
            location: uri,
            currentIndex: currentIndex,
            windowWidth: windowWidth,
            collapsed: navCollapsed,
            fold: _fold,
            onSearch: () => openDesktopSearch(context, ref),
          ),
        ),
      ],
    );
  }

  /// Tells the title bar, which is built outside this shell, which layout is
  /// up. Deferred: a provider cannot change while the tree is building.
  void _publishWorkspaceShown(bool shown) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_workspaceShown.state != shown) _workspaceShown.state = shown;
    });
  }

  Widget _buildWorkspace() => RepaintBoundary(
    child: Semantics(
      container: true,
      child: _middleColumn(
        Stack(
          children: [
            widget.child,
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _DesktopHeader(),
            ),
          ],
        ),
      ),
    ),
  );

  /// [WorkspaceHeader] shows the page's title row, so the screens here hand it
  /// over (see [TitleBarHeaderScope]). They still lay out around that row, so
  /// the column keeps its strip but moves it above its top edge, out of sight.
  Widget _middleColumn(Widget column) => TitleBarHeaderScope(
    child: _HiddenTopStrip(height: kTitleBarHiddenHeaderHeight, child: column),
  );
}

/// Lays [child] out [height] taller than the space it gets and aligns it to
/// the bottom, clipped, so its top [height] pixels sit above the visible area.
class _HiddenTopStrip extends StatelessWidget {
  final double height;
  final Widget child;

  const _HiddenTopStrip({required this.height, required this.child});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => ClipRect(
        child: OverflowBox(
          alignment: Alignment.bottomCenter,
          minHeight: constraints.maxHeight + height,
          maxHeight: constraints.maxHeight + height,
          child: child,
        ),
      ),
    );
  }
}

class _DesktopHeader extends ConsumerWidget {
  const _DesktopHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final location = GoRouterState.of(context).uri.toString();

    final branchIndex = shellBranchForLocation(location);
    if (branchIndex == null) return const SizedBox.shrink();

    final entry = ref.watch(
      shellHeaderProvider.select((e) => resolveShellHeader(e, branchIndex)),
    );

    // The slot floats over the column outside any screen's Scaffold, so it gets
    // its Material here: without it, text there falls back to the debug style,
    // and fields have nothing to draw on.
    return Material(
      type: MaterialType.transparency,
      child: GlassBackdropGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // [WorkspaceHeader] draws the title row; its height stays so the
            // slot sits where the screens expect it.
            const SizedBox(height: kTitleBarHiddenHeaderHeight),
            AnimatedHeaderBelow(
              below: entry == null || entry.config.hidden
                  ? null
                  : entry.config.below,
            ),
          ],
        ),
      ),
    );
  }
}
