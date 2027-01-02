import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shell/desktop/app_window_state_provider.dart';
import '../shell/desktop/desktop_layout_provider.dart';
import '../shell/desktop/desktop_window_chrome.dart';
import '../shell/desktop/workspace/docked_page_frame.dart';
import '../shell/desktop/workspace/page_area.dart';
import '../shell/desktop/workspace/page_in_place.dart';
import '../shell/shell_header_provider.dart';
import '../theme/surface_colors.dart';
import '../theme/ui_scale.dart';
import 'page_fade.dart';

/// Width cap of a desktop sheet window. Matches the modal-sheet cap the theme
/// applies on mobile (`kSheetMaxWidthConstraints`), kept here as a literal to
/// avoid a theme import.
const double kGlazeSheetWindowMaxWidth = 640;

/// Fraction of the window height a desktop sheet window may occupy.
const double kGlazeSheetWindowHeightFactor = 0.85;

/// Outline of a modal bottom sheet: the top edge only, thinning out along the
/// rounded corners. Paint it over the content — the sheet's pinned header scrim
/// would cover a background border.
Border glazeSheetBorder(BuildContext context) => Border(
  // Accent rule along the top edge, so a sheet over a black screen still
  // reads as its own layer.
  top: BorderSide(
    color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.55),
  ),
);

/// Fill for a bottom sheet. Dark Glaze palettes stay on the page colour
/// (black, or charcoal with pure black off) instead of the warm elevated
/// brown; the accent top edge from [glazeSheetBorder] separates the layers.
Color glazeSheetFill(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  if (!context.surfaces.usesGlazePalette) return cs.surface;
  return cs.brightness == Brightness.dark ? cs.surface : cs.surfaceContainerLow;
}

/// Marks content hosted inside a [showGlazeSheet] desktop window.
///
/// Unlike a modal bottom sheet, a window has rounded corners on every side and
/// no drag handle, and it fills a bounded slot rather than the whole screen.
/// Widgets that care ([SheetView], [GlazeBottomSheetFrame]) read this to drop
/// their sheet-specific chrome.
class GlazeSheetWindowScope extends InheritedWidget {
  /// Whether the window sizes itself to its content (up to the height cap)
  /// instead of taking a fixed height.
  final bool contentSized;

  /// What the window's close button asks before it closes. The hosted
  /// [SheetView] puts its `confirmDismiss` here. Null outside a real window.
  final GlazeSheetCloseGuard? closeGuard;

  const GlazeSheetWindowScope({
    super.key,
    required this.contentSized,
    this.closeGuard,
    required super.child,
  });

  static GlazeSheetWindowScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlazeSheetWindowScope>();

  static bool of(BuildContext context) => maybeOf(context) != null;

  @override
  bool updateShouldNotify(GlazeSheetWindowScope oldWidget) =>
      oldWidget.contentSized != contentSized ||
      oldWidget.closeGuard != closeGuard;
}

/// The close policy of one sheet window. Close is a dismissal, like a fling
/// down on a phone: it leaves the window from whatever inner level the body is
/// on, and only an editor's unsaved-changes question can stop it.
class GlazeSheetCloseGuard {
  Future<bool> Function()? confirm;
}

/// Presents [builder] as a modal sheet.
///
/// On phones (and whenever the desktop layout is off) this is exactly
/// [showModalBottomSheet]: it forwards every argument, so existing call sites
/// keep their behaviour. On desktop a sheet with [windowChrome] opens as a page
/// where the user is (see `showPageInPlace`), over everything beside the
/// sidebar with [windowWholeArea]. The page's header comes from the hosted
/// screen's shell-header claim, or from [windowTitle] and [windowActions].
///
/// A quick pick marked [windowDialog] opens in a small window in the middle
/// instead, and so does any sheet opened outside the desktop shell. Without
/// [windowChrome] that window has no title bar and the content supplies its own
/// header, as [GlazeBottomSheet] does.
///
/// The window's height is fixed unless [windowContentSized] is set, in which
/// case it hugs its content up to the height cap. [windowSize] is the size it
/// opens at, for content that wants more room than the default sheet width (a
/// grid, say). Still capped by the screen. With [windowFills] the page takes
/// all the room it has, for content with a wide layout of its own.
Future<T?> showGlazeSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool useRootNavigator = false,
  bool isDismissible = true,
  bool enableDrag = true,
  bool useSafeArea = false,
  Color? backgroundColor,
  Color? barrierColor,
  ShapeBorder? shape,
  BoxConstraints? constraints,
  bool windowContentSized = false,
  bool windowChrome = true,
  String? windowTitle,
  List<Widget>? windowActions,
  Size? windowSize,
  bool windowDialog = false,
  bool windowWholeArea = false,
  bool windowFills = false,
}) {
  if (isDesktopLayout(context)) {
    final container = ProviderScope.containerOf(context, listen: false);
    if (windowChrome &&
        !windowDialog &&
        container.read(pageAreaProvider) != null) {
      return showPageInPlace<T>(
        context,
        builder: builder,
        title: windowTitle,
        actions: windowActions,
        // Content that asks for a size of its own lays itself out.
        maxWidth: windowSize == null && !windowFills
            ? kDockedPageMaxWidth
            : double.infinity,
        wholeArea: windowWholeArea,
        dismissible: isDismissible,
      );
    }
    return Navigator.of(context, rootNavigator: useRootNavigator).push<T>(
      _GlazeSheetWindowRoute<T>(
        builder: builder,
        dismissible: isDismissible,
        barrier: barrierColor ?? Colors.black54,
        label: MaterialLocalizations.of(context).modalBarrierDismissLabel,
        contentSized: windowContentSized,
        chrome: windowChrome,
        windowTitle: windowTitle,
        windowActions: windowActions,
        windowSize: windowSize,
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    // Isolate the sheet in its own layer so sliding over the live Android
    // hybrid-composited WebView translates a cached layer instead of
    // re-recording the sheet on every frame.
    builder: (context) => RepaintBoundary(child: builder(context)),
    isScrollControlled: isScrollControlled,
    useRootNavigator: useRootNavigator,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    useSafeArea: useSafeArea,
    backgroundColor: backgroundColor,
    barrierColor: barrierColor,
    shape: shape,
    constraints: constraints,
  );
}

/// An opaque page route for screens opened over the live chat.
///
/// Android's stock Material 3 transition cross-fades a translucent incoming
/// page, which lets the stationary hybrid-composited chat WebView bleed through
/// and snap away at the end. Fading an opaque surface cover in first and only
/// then fading the incoming page over it matches the rest of the app's
/// fade-through feel without exposing overlapping text or destroying the
/// WebView underneath.
PageRoute<T> glazePageRoute<T>({required WidgetBuilder builder}) {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
    return CupertinoPageRoute<T>(
      builder: (context) => ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: builder(context),
      ),
    );
  }
  return PageRouteBuilder<T>(
    opaque: true,
    transitionDuration: const Duration(milliseconds: 200),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (context, _, _) => RepaintBoundary(
      child: ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: builder(context),
      ),
    ),
    transitionsBuilder: (context, animation, _, child) {
      if (MediaQuery.disableAnimationsOf(context)) return child;
      return GlazeOpaqueFadeThrough(animation: animation, child: child);
    },
  );
}

/// Completes with `true` once the enclosing route's entrance transition has
/// finished and settled for one frame (or immediately when there is no active
/// entrance animation or animations are disabled). Completes with `false` if
/// the route is dismissed before finishing.
///
/// Waiting one post-frame after `completed` keeps heavy init work off the exact
/// frame where Android flips `OverlayEntry.opaque` and removes an underlying
/// hybrid-composited WebView surface.
Future<bool> waitForRouteTransition(BuildContext context) {
  if (MediaQuery.disableAnimationsOf(context)) return Future<bool>.value(true);
  final animation = ModalRoute.of(context)?.animation;
  if (animation == null || animation.isCompleted) {
    return Future<bool>.value(true);
  }
  if (animation.isDismissed) return Future<bool>.value(false);
  final completer = Completer<bool>();
  void listener(AnimationStatus status) {
    if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      animation.removeStatusListener(listener);
      if (status != AnimationStatus.completed) {
        if (!completer.isCompleted) completer.complete(false);
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!completer.isCompleted) {
          completer.complete(animation.isCompleted);
        }
      });
    }
  }

  animation.addStatusListener(listener);
  return completer.future;
}

/// Two-step opaque fade-through used over the live chat WebView.
///
/// Forward: the solid surface cover fades in during the first 35% to cleanly
/// hide the chat, then the incoming page fades in over that cover during the
/// remaining 65%. Reverse plays the same split in reverse so two screens never
/// overlap.
class GlazeOpaqueFadeThrough extends StatefulWidget {
  const GlazeOpaqueFadeThrough({
    super.key,
    required this.animation,
    this.leavesFirst = false,
    required this.child,
  });

  final Animation<double> animation;

  /// Whether going back the page is gone in the first 35 % too, instead of
  /// taking the longer part.
  final bool leavesFirst;
  final Widget child;

  @override
  State<GlazeOpaqueFadeThrough> createState() => _GlazeOpaqueFadeThroughState();
}

class _GlazeOpaqueFadeThroughState extends State<GlazeOpaqueFadeThrough> {
  late CurvedAnimation _coverOpacity = _createCover(widget.animation);
  late CurvedAnimation _contentOpacity = _createContent(widget.animation);

  CurvedAnimation _createCover(Animation<double> parent) => CurvedAnimation(
    parent: parent,
    curve: const Interval(0, 0.35, curve: Curves.easeOut),
    reverseCurve: widget.leavesFirst ? PageFade.fadeIn.flipped : null,
  );

  CurvedAnimation _createContent(Animation<double> parent) => CurvedAnimation(
    parent: parent,
    curve: const Interval(0.35, 1, curve: Curves.easeOutCubic),
    reverseCurve: widget.leavesFirst ? PageFade.fadeOut.flipped : null,
  );

  @override
  void didUpdateWidget(GlazeOpaqueFadeThrough oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animation != oldWidget.animation ||
        widget.leavesFirst != oldWidget.leavesFirst) {
      _coverOpacity.dispose();
      _contentOpacity.dispose();
      _coverOpacity = _createCover(widget.animation);
      _contentOpacity = _createContent(widget.animation);
    }
  }

  @override
  void dispose() {
    _coverOpacity.dispose();
    _contentOpacity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    return Stack(
      fit: StackFit.expand,
      children: [
        FadeTransition(
          opacity: _coverOpacity,
          child: ColoredBox(color: surface),
        ),
        FadeTransition(opacity: _contentOpacity, child: widget.child),
      ],
    );
  }
}

/// Opens a screen-like sheet as an ordinary page on a phone, and the way
/// [showGlazeSheet] does on desktop.
///
/// For screens opened over the chat: an opaque page takes the live chat
/// WebView out of the frame once it has slid in, where a draggable sheet keeps
/// it composited underneath the whole time.
Future<T?> showGlazePage<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  if (isDesktopLayout(context)) {
    return showGlazeSheet<T>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: builder,
    );
  }
  return Navigator.of(
    context,
    rootNavigator: true,
  ).push<T>(glazePageRoute<T>(builder: builder));
}

class _GlazeSheetWindowRoute<T> extends PopupRoute<T> {
  final WidgetBuilder builder;
  final bool dismissible;
  final Color barrier;
  final String label;
  final bool contentSized;
  final bool chrome;
  final String? windowTitle;
  final List<Widget>? windowActions;
  final Size? windowSize;

  _GlazeSheetWindowRoute({
    required this.builder,
    required this.dismissible,
    required this.barrier,
    required this.label,
    required this.contentSized,
    required this.chrome,
    this.windowTitle,
    this.windowActions,
    this.windowSize,
  });

  @override
  Color? get barrierColor => barrier;

  @override
  bool get barrierDismissible => dismissible;

  @override
  String get barrierLabel => label;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 180);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 110);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return GlazeSheetWindow(
      contentSized: contentSized,
      chrome: chrome,
      fallbackTitle: windowTitle,
      fallbackActions: windowActions,
      preferredSize: windowSize,
      child: builder(context),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return _GlazeSheetTransition(animation: animation, child: child);
  }
}

/// Caches the sheet window (and its 40px shadow) in one compositing layer so
/// opening and closing fade/scale without re-rasterizing every frame.
class _GlazeSheetTransition extends StatefulWidget {
  final Animation<double> animation;
  final Widget child;

  const _GlazeSheetTransition({required this.animation, required this.child});

  @override
  State<_GlazeSheetTransition> createState() => _GlazeSheetTransitionState();
}

class _GlazeSheetTransitionState extends State<_GlazeSheetTransition> {
  late final CurvedAnimation _motion = CurvedAnimation(
    parent: widget.animation,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  late final Animation<double> _scale = Tween<double>(
    begin: 0.97,
    end: 1,
  ).animate(_motion);

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _motion,
      child: ScaleTransition(
        scale: _scale,
        child: RepaintBoundary(child: widget.child),
      ),
    );
  }
}

/// The window chrome around a desktop sheet's content: centers it, caps its
/// size and — when [chrome] is set — draws a title bar and publishes it as a
/// [DetachedShellHost] so a hosted [SheetView] hands its title there.
class GlazeSheetWindow extends ConsumerStatefulWidget {
  final bool contentSized;
  final bool chrome;
  final String? fallbackTitle;
  final List<Widget>? fallbackActions;

  /// The size a window with a title bar opens at; the sheet default when null.
  final Size? preferredSize;
  final Widget child;

  const GlazeSheetWindow({
    super.key,
    required this.contentSized,
    required this.chrome,
    this.fallbackTitle,
    this.fallbackActions,
    this.preferredSize,
    required this.child,
  });

  @override
  ConsumerState<GlazeSheetWindow> createState() => _GlazeSheetWindowState();
}

class _GlazeSheetWindowState extends ConsumerState<GlazeSheetWindow> {
  /// Header pseudo-branches handed out to sheet windows, so a window opened
  /// over another does not take over the title bar of the one below. Counts
  /// down from [kDetachedChromeBranch].
  static int _branchCounter = 0;

  late final int _headerBranch =
      kDetachedChromeBranch - 1 - (_branchCounter++ % 500);

  final _closeGuard = GlazeSheetCloseGuard();

  @override
  Widget build(BuildContext context) {
    return GlazeSheetWindowScope(
      contentSized: widget.contentSized,
      closeGuard: _closeGuard,
      // The route lives on the root navigator, above the shell's [DesktopScope].
      // Re-provide it so a sheet opened from inside this window (a nested
      // GlazeBottomSheet, say) still opens as a window instead of a bottom
      // sheet.
      child: DesktopScope(
        isDesktop: true,
        // Kept clear of the top inset — the app's own title bar on Windows,
        // the status bar on a tablet — the way the desktop shell's columns
        // are, so a window never slides under it.
        child: Padding(
          padding: EdgeInsets.only(
            top: MediaQuery.paddingOf(context).top,
            // A tablet's keyboard takes the lower half of the screen: the
            // window centres on what is left of it.
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: MediaQuery.removeViewInsets(
            context: context,
            removeBottom: true,
            child: LayoutBuilder(
              builder: (context, constraints) =>
                  _buildPlaced(context, constraints.biggest),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPlaced(BuildContext context, Size bounds) {
    final maxHeight = bounds.height * kGlazeSheetWindowHeightFactor;
    final preferred = widget.chrome && !widget.contentSized
        ? widget.preferredSize
        : null;
    final width = math.min(
      bounds.width * 0.92,
      preferred?.width ?? kGlazeSheetWindowMaxWidth,
    );
    final framed = widget.chrome
        ? _WindowFrame(
            headerBranch: _headerBranch,
            fallbackTitle: widget.fallbackTitle,
            fallbackActions: widget.fallbackActions,
            child: widget.child,
          )
        : _SheetPanel(child: widget.child);
    return Center(
      child: SizedBox(
        width: width,
        child: widget.contentSized
            ? ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeight),
                child: framed,
              )
            : SizedBox(
                height: preferred == null
                    ? maxHeight
                    : math.min(bounds.height * 0.92, preferred.height),
                child: framed,
              ),
      ),
    );
  }
}

/// Shadowed, rounded wrapper for a chrome-less window whose content paints its
/// own surface (a [GlazeBottomSheet]).
class _SheetPanel extends StatelessWidget {
  final Widget child;

  const _SheetPanel({required this.child});

  @override
  Widget build(BuildContext context) {
    final radius = context.glazeBorderRadius(16);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.5),
            blurRadius: 40,
            spreadRadius: 4,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: MediaQuery.removePadding(
          context: context,
          removeTop: true,
          removeBottom: true,
          child: child,
        ),
      ),
    );
  }
}

class _WindowFrame extends ConsumerWidget {
  final int headerBranch;
  final String? fallbackTitle;
  final List<Widget>? fallbackActions;
  final Widget child;

  const _WindowFrame({
    required this.headerBranch,
    this.fallbackTitle,
    this.fallbackActions,
    required this.child,
  });

  /// Closes this window, after the hosted editor's unsaved-changes question
  /// if it has one.
  static Future<void> _close(BuildContext context) async {
    final route = ModalRoute.of(context);
    final confirm = GlazeSheetWindowScope.maybeOf(context)?.closeGuard?.confirm;
    if (confirm != null && !await confirm()) return;
    // The editor may have closed the window itself while it asked.
    final navigator = route?.navigator;
    if (route == null || navigator == null || !route.isActive) return;
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entry = ref.watch(
      shellHeaderProvider.select((e) => resolveShellHeader(e, headerBranch)),
    );
    final config = entry?.config;
    final active = ref.watch(appWindowStateProvider.select((s) => s.focused));
    final title = config?.title ?? fallbackTitle ?? '';
    final actions = <Widget>[...?config?.actions, ...?fallbackActions];

    return DesktopWindowFrame(
      active: active,
      titleBar: DesktopWindowTitleBar(
        title: title,
        titleWidget: config?.titleWidget,
        actions: actions,
        active: active,
        // A hosted screen that walks its own levels (the glossary: categories →
        // terms → article) offers its back step here, ahead of anything else.
        onBack: config != null && config.showBack ? config.onBack : null,
        // pop(), not maybePop(): close leaves the window from whichever inner
        // level the body is on (a PopScope with canPop:false would only step
        // back out of it). A dirty editor still gets its veto through the
        // sheet's confirmDismiss, as with a fling.
        onClose: () => unawaited(_close(context)),
      ),
      child: DetachedShellHost(
        hasChrome: true,
        headerBranch: headerBranch,
        child: MediaQuery.removePadding(
          context: context,
          removeTop: true,
          removeBottom: true,
          child: child,
        ),
      ),
    );
  }
}
