import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateController;
import 'package:go_router/go_router.dart';

import '../../../core/platform/desktop_window.dart';
import '../../../core/state/shared_prefs_provider.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/glaze_background.dart';
import '../animated_header_below.dart';
import '../nav_retap_provider.dart';
import '../shell_header_provider.dart';
import '../shell_header_pills.dart';
import '../title_bar_header.dart';
import 'app_title_bar.dart' show kAppTitleBarHeight;
import 'desktop_active_surface_provider.dart';
import 'desktop_file_drop.dart';
import 'desktop_floating_provider.dart';
import 'desktop_glossary_popup.dart';
import 'desktop_layout_provider.dart';
import 'desktop_left_sidebar.dart';
import 'desktop_navigation_bar.dart';
import 'desktop_right_sidebar.dart';
import 'desktop_search.dart';
import 'desktop_window_view.dart';
import 'sidebar_resizer.dart';
import 'sidebar_sheet_provider.dart';
import 'workspace/new_layout_provider.dart';
import 'workspace/side_nav.dart';
import 'workspace/side_nav_state.dart';
import 'workspace/chat_tools_state.dart';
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

class _DesktopShellState extends ConsumerState<DesktopShell> {
  late LeftSidebarController _leftController;
  late RightSidebarController _rightController;

  /// Kept for [dispose], where `ref` can no longer be read.
  late final StateController<bool> _workspaceShown;

  @override
  void initState() {
    super.initState();
    _workspaceShown = ref.read(desktopWorkspaceShownProvider.notifier);
    // Prefs are usually already resolved by the time the first frame builds, so
    // read them synchronously when we can: awaiting here rendered a frame of
    // the *phone* layout before the sidebars appeared, which read as a jump on
    // every cold start. When they are genuinely not ready yet, start from the
    // defaults and adopt the stored widths as soon as they land.
    final cached = ref.read(sharedPreferencesProvider).value;
    _leftController = LeftSidebarController.fromPrefs(cached);
    _rightController = RightSidebarController.fromPrefs(cached);
    ref.listenManual(
      rightSidebarOccupiedProvider,
      (_, occupied) => _updateRightSidebarForPanel(occupied),
      fireImmediately: true,
    );
    if (cached == null) _adoptStoredWidths();
  }

  Future<void> _adoptStoredWidths() async {
    final prefs = await ref.read(sharedPreferencesProvider.future);
    if (!mounted) return;
    _leftController.applyPrefs(prefs);
    _rightController.applyPrefs(prefs);
    _updateRightSidebarForPanel(ref.read(rightSidebarOccupiedProvider));
  }

  void _updateRightSidebarForPanel(bool occupied) {
    if (occupied) {
      _rightController.autoExpand();
    } else {
      _rightController.restoreCollapse();
    }
  }

  @override
  void dispose() {
    // A page outside the shell needs the whole title bar back.
    final shown = _workspaceShown;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (shown.mounted) shown.state = false;
    });
    _leftController.dispose();
    _rightController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final forceMobile = ref.watch(forceMobileLayoutProvider);
    final hasPanel = ref.watch(rightSidebarOccupiedProvider);

    final uri = GoRouterState.of(context).uri;
    final location = uri.path;
    final inChat = location.startsWith('/chat/');
    final newLayout = ref.watch(newDesktopLayoutProvider);
    final navState = ref.watch(sideNavStateProvider);

    // Resizing either chat panel changes the room available to the conversation.
    return ListenableBuilder(
      listenable: Listenable.merge([_leftController, _rightController]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final isDesktop =
              isDesktopViewportSize(
                Size(width, constraints.maxHeight),
                androidTablets: newLayout,
              ) &&
              !forceMobile;

          _publishWorkspaceShown(isDesktop && newLayout);
          if (!isDesktop) {
            return DesktopScope(isDesktop: false, child: widget.child);
          }

          final navCollapsed = sideNavCollapsed(navState, width);
          final widths = newLayout
              ? (recent: 0.0, right: 0.0)
              : _sidebarWidths(
                  math.min(width, _workspaceMaxWidth),
                  inChat,
                  hasPanel,
                );
          return DesktopScope(
            isDesktop: true,
            child: ProviderScope(
              overrides: [
                leftSidebarControllerProvider.overrideWithValue(
                  _leftController,
                ),
                rightSidebarControllerProvider.overrideWithValue(
                  _rightController,
                ),
              ],
              child: Builder(
                builder: (context) => _buildDesktopLayout(
                  context,
                  columns: newLayout
                      ? _workspaceColumns(
                          context,
                          uri: uri,
                          currentIndex: _currentIndex(location, inChat),
                          windowWidth: width,
                          navCollapsed: navCollapsed,
                        )
                      : _classicColumns(
                          context,
                          location: location,
                          currentIndex: _currentIndex(location, inChat),
                          recentWidth: widths.recent,
                          rightWidth: widths.right,
                        ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  int? _currentIndex(String location, bool inChat) {
    if (inChat) return kDialogsBranchIndex;
    if (location.startsWith('/character/')) return kCharactersBranchIndex;
    if (location == '/sync') return kSettingsBranchIndex;
    return shellBranchForLocation(location);
  }

  /// Desktop keyboard handling for the overlays in this stack.
  ///
  /// Escape closes the topmost desktop overlay, innermost first. Flutter's
  /// default `DismissIntent` only pops modal *routes*; the floating windows,
  /// the glossary popup and the sidebar panel are all plain widgets in this
  /// stack, so Escape did nothing for them. Mirrors the Vue app's hierarchical
  /// Escape handler. For the focused floating window it steps back first and
  /// closes from the window's root.
  ///
  /// Ctrl+Tab / Ctrl+Shift+Tab switch between floating windows and Ctrl+W
  /// closes the focused one.
  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    final windows = ref.read(desktopWindowsProvider.notifier);
    final top = windows.focused;
    final focusedWindow = ref.read(activeDesktopWindowProvider);

    if (ref.read(newDesktopLayoutProvider) && _closeDockedPage(event)) {
      return KeyEventResult.handled;
    }
    if (keyboard.isControlPressed && windows.isOpen) {
      if (key == LogicalKeyboardKey.tab) {
        if (focusedWindow == null && top != null) {
          windows.focus(top.id);
        } else {
          windows.cycle(backwards: keyboard.isShiftPressed);
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyW && focusedWindow != null) {
        windows.requestClose(focusedWindow.id);
        return KeyEventResult.handled;
      }
    }

    if (event is! KeyDownEvent || key != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (focusedWindow != null) {
      windows.requestClose(focusedWindow.id, back: true);
      return KeyEventResult.handled;
    }
    if (ref.read(glossaryPopupVisibleProvider)) {
      ref.read(glossaryPopupVisibleProvider.notifier).state = false;
      return KeyEventResult.handled;
    }
    if (ref.read(rightSidebarPanelProvider) != null) {
      ref.read(rightSidebarPanelProvider.notifier).state = null;
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Escape steps the docked page back, and Ctrl+W closes it. The item open
  /// beside its list has no page to close to.
  bool _closeDockedPage(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final escape = event.logicalKey == LogicalKeyboardKey.escape;
    final ctrlW =
        event.logicalKey == LogicalKeyboardKey.keyW &&
        HardwareKeyboard.instance.isControlPressed;
    return (escape || ctrlW) && _leaveDocked(step: escape);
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
    final place = dockPlaceOf(GoRouterState.of(context).uri);
    final page = ref.read(dockedPageProvider(place));
    final list = place == kSettingsPlace || place == kPresetsPlace;
    final windows = ref.read(desktopWindowsProvider.notifier);
    if (page == null) {
      final tools = ref.read(chatToolsStateProvider);
      if (place != kChatPlace || !tools.over) return false;
      ref.read(chatToolsStateProvider.notifier).show(false, width: 0);
      return true;
    }
    if (step || list) {
      // The item open beside its list stays; its own inner levels do not.
      if (list && !page.canGoBack && !windows.hasInnerBack(page.id)) {
        return false;
      }
      windows.stepBack(page.id);
    } else {
      windows.requestClose(page.id);
    }
    return true;
  }

  /// Minimum the middle column must keep before a sidebar gives up width.
  static const double _middleMinWidth = 420;
  static const double _workspaceMaxWidth = 1440;

  ({double recent, double right}) _sidebarWidths(
    double total,
    bool inChat,
    bool hasPanel,
  ) {
    if (!inChat && !hasPanel) return (recent: 0, right: 0);
    final available = total - _middleMinWidth;
    final showRecent = inChat;
    final preferredRecent = showRecent ? _leftController.width : 0.0;
    final preferredRight = hasPanel
        ? math.max(
            _rightController.width,
            RightSidebarController.widthWithPanel,
          )
        : _rightController.width;
    final recentReserve = showRecent && hasPanel
        ? kSidebarCollapsedWidth
        : preferredRecent;
    final right = _fitSidebar(preferredRight, available - recentReserve);
    final recent = showRecent
        ? _fitSidebar(preferredRecent, available - right)
        : 0.0;
    return (recent: recent, right: right);
  }

  double _fitSidebar(double preferred, double limit) {
    final fitted = math.min(preferred, limit);
    return fitted < kSidebarCollapseThreshold ? kSidebarCollapsedWidth : fitted;
  }

  Widget _buildDesktopLayout(BuildContext context, {required Widget columns}) {
    // The app draws edge-to-edge, so the status bar floats over the content.
    // Inset the desktop chrome by its height — on a tablet held in landscape it
    // would otherwise cover the header row. [GlazeBackground] stays full-bleed
    // behind the inset.
    //
    // The rebuilt layout reaches up under the app's own title bar, which only
    // draws the window buttons over it.
    final underTitleBar =
        usesCustomAppTitleBar && ref.read(newDesktopLayoutProvider);
    final topInset =
        MediaQuery.paddingOf(context).top -
        (underTitleBar ? kAppTitleBarHeight : 0);
    return FocusScope(
      autofocus: true,
      skipTraversal: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.keyK &&
            HardwareKeyboard.instance.isControlPressed) {
          openDesktopSearch(context, ref);
          return KeyEventResult.handled;
        }
        return _handleKey(node, event);
      },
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
                child: Stack(
                  children: [
                    // A press on the columns makes the main window the active
                    // one again. Presses inside a floating window never reach
                    // here: the window stack above takes them.
                    Listener(
                      onPointerDown: (_) => ref
                          .read(desktopActiveSurfaceProvider.notifier)
                          .activate(kDesktopMainSurface),
                      child: columns,
                    ),
                    // Floating windows. Not modal: presses outside a window fall
                    // through to the columns underneath.
                    if (!ref.read(newDesktopLayoutProvider))
                      const Positioned.fill(child: DesktopWindowView()),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _classicColumns(
    BuildContext context, {
    required String location,
    required int? currentIndex,
    required double recentWidth,
    required double rightWidth,
  }) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _workspaceMaxWidth),
      child: Column(
        children: [
          DesktopNavigationBar(
            location: location,
            currentIndex: currentIndex,
            onSearch: () => openDesktopSearch(context, ref),
          ),
          Expanded(
            child: Row(
              children: [
                if (recentWidth > 0) DesktopRecentChats(width: recentWidth),
                Expanded(
                  key: const ValueKey('desktop-content'),
                  child: _buildWorkspace(),
                ),
                if (rightWidth > 0) DesktopRightSidebar(width: rightWidth),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  /// The rebuilt layout: a full-height sidebar, then the page under its own
  /// header.
  Widget _workspaceColumns(
    BuildContext context, {
    required Uri uri,
    required int? currentIndex,
    required double windowWidth,
    required bool navCollapsed,
  }) => Row(
    children: [
      DesktopSideNav(
        location: uri,
        currentIndex: currentIndex,
        windowWidth: windowWidth,
        collapsed: navCollapsed,
        onSearch: () => openDesktopSearch(context, ref),
      ),
      Expanded(
        child: MediaQuery.removePadding(
          context: context,
          removeLeft: true,
          removeTop: true,
          child: WorkspaceMain(
            location: uri,
            currentIndex: currentIndex,
            page: _buildWorkspace(),
          ),
        ),
      ),
    ],
  );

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

  /// With the app's own title bar showing the header (Windows), the screens in
  /// the middle column hand it their title row (see [TitleBarHeaderScope]).
  /// They still lay out around that row, so the column keeps its strip but
  /// moves it above its top edge, out of sight under the title bar.
  Widget _middleColumn(Widget column) {
    if (!_headerOutside(ref)) return column;
    return TitleBarHeaderScope(
      child: _HiddenTopStrip(
        height: kTitleBarHiddenHeaderHeight,
        child: column,
      ),
    );
  }
}

/// Whether the page's title row is drawn above the middle column rather than in
/// it: by the app's title bar, or by [WorkspaceHeader] in the rebuilt layout.
bool _headerOutside(WidgetRef ref) =>
    usesCustomAppTitleBar || ref.watch(newDesktopLayoutProvider);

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

    // Only the app-bar row cross-fades on a screen switch; the `below` slot is
    // hoisted out below so it animates on its own (see [AnimatedHeaderBelow]).
    final appBar = AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeOutCubic,
      transitionBuilder: (child, animation) =>
          FadeTransition(opacity: animation, child: child),
      // See _PersistentHeader in shell_screen.dart: top-align so the app-bar
      // rows stay flush with the header's top edge during the cross-fade.
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.topCenter,
        children: [...previousChildren, ?currentChild],
      ),
      child: _headerOutside(ref)
          // The title bar draws the row; its height stays so the slot under
          // it sits where the screens expect it.
          ? const SizedBox(height: kTitleBarHiddenHeaderHeight)
          : entry == null || entry.config.hidden
          ? const SizedBox.shrink(key: ValueKey('desktop-header-empty'))
          : KeyedSubtree(
              key: ObjectKey(entry.key),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: ShellHeaderPills(
                  config: entry.config,
                  showBrandMark: false,
                ),
              ),
            ),
    );

    // Same grouping as the mobile shell header: the app-bar row and the slot
    // under it are painted one after the other and never overlap, so they can
    // share one backdrop capture. See [GlassBackdropGroup].
    //
    // The header floats over the column outside any screen's Scaffold, so the
    // slot under the app bar gets its Material here: without it, text there
    // (the tab row's Add) falls back to the debug style, and fields have
    // nothing to draw on.
    return Material(
      type: MaterialType.transparency,
      child: GlassBackdropGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            appBar,
            // Decoupled from the app bar's cross-fade so that switching to a
            // screen without a segmented control slides the control up and out
            // on its own, instead of plain-fading with the rest of the header.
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
