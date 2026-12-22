import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../shell/desktop/desktop_floating_provider.dart';
import '../shell/shell_header_provider.dart';
import '../shell/title_bar_header.dart';
import '../theme/app_colors.dart';
import '../theme/surface_colors.dart';
import 'back_pop_scope.dart';
import 'glass_surface.dart';
import 'content_width.dart';
import 'glaze_background.dart';
import 'glaze_logo.dart';
import 'header_title.dart';

/// Hide-on-scroll animation of the floating header. Exposed so overlays that
/// belong TO the header but cannot live inside it (the chat's triggered-entries
/// panel, which is measured by the chat body to inset the message list) can run
/// the exact same curve and travel the exact same distance — header and panel
/// then slide away and come back as one unit instead of drifting apart.
const Duration kGlazeHeaderHideDuration = Duration(milliseconds: 300);
const Curve kGlazeHeaderHideCurve = Curves.easeOutCubic;

/// How far the header slides up when hidden, as a fraction of its own height.
const double kGlazeHeaderHideSlideFactor = 1.5;

/// Fractional [AnimatedSlide] offset for an overlay that hides *with* the
/// header: the y-offset an overlay of [overlayHeight] needs so it travels the
/// same number of PIXELS as a header of [headerHeight].
///
/// [AnimatedSlide] measures its offset in fractions of the child's own size, so
/// reusing [kGlazeHeaderHideSlideFactor] directly would make a tall overlay
/// shoot off proportionally faster than the header and the two would visibly
/// come apart mid-animation. Falls back to the header's own factor until the
/// overlay has been measured ([overlayHeight] still 0).
double glazeHeaderHideSlideFor({
  required double headerHeight,
  required double overlayHeight,
}) => overlayHeight <= 0
    ? kGlazeHeaderHideSlideFactor
    : (headerHeight * kGlazeHeaderHideSlideFactor) / overlayHeight;

/// Scaffold with a floating glassmorphic header — use for screens OUTSIDE
/// the shell (character editor, chat screen, etc.) that need a back button.
///
/// Screens inside the shell (history, character list, menu) build their own
/// header inline in their body since they share the shell's bottom nav.
class GlazeScaffold extends StatefulWidget {
  final String? title;
  final Widget? titleWidget;
  final Widget body;

  /// The widest [body] gets, centred; the header runs the full width. Lists
  /// and forms pass [kContentMaxWidth].
  final double maxBodyWidth;
  final List<Widget>? actions;
  final bool showBack;
  final VoidCallback? onBack;
  final bool extendBodyBehindHeader;
  final bool resizeToAvoidBottomInset;
  final bool hideHeader;
  final bool showBackground;

  /// Set by the chat screen, whose body is a full-screen `InAppWebView`, on
  /// the platforms where Flutter cannot blur that WebView itself. The floating
  /// header then drops its Flutter blur and lets an in-WebView CSS strip
  /// reproduce it (see [GlassSurface.blurViaWebView]).
  final bool headerBlurViaWebView;

  /// Shares the header's backdrop capture with the other glass chrome painted
  /// over the same body — the chat's input pill and the circle buttons beside
  /// it (see [GlassSurface.backdropKey]). They sit at opposite edges and never
  /// overlap, so one blur pass serves all of them instead of one each.
  final BackdropKey? headerBackdropKey;

  /// Draws the header edge to edge with square corners, the way the desktop
  /// shell paints a tab's header, instead of as an inset floating pill.
  ///
  /// Chat sets it on desktop so its header matches the Characters tab beside
  /// it; the pill treatment stays everywhere else.
  final bool flushHeader;

  /// False when the screen draws its floating header itself — the chat, whose
  /// header is part of its WebView page. Nothing is drawn in the header's
  /// place then; the title-bar and window cases still publish [title],
  /// [titleWidget] and [actions] as usual.
  final bool drawHeader;

  /// When true, this scaffold does not draw its own floating header. Instead it
  /// publishes its title/actions/back into the shell's persistent header (see
  /// [shellHeaderProvider]) and reserves the same vertical space. Only set this
  /// for screens that live inside a shell branch (sub-routes of a bottom-nav
  /// tab); standalone pushed routes keep their own header.
  final bool useShellHeader;

  /// The shell branch (bottom-nav tab) this screen belongs to. Required when
  /// [useShellHeader] is true.
  final int? headerBranchIndex;

  /// Wraps the floating header over a body drawn behind it; the chat uses
  /// it to leave room for what plugins draw over the page.
  final Widget Function(Widget header)? headerWrapper;

  const GlazeScaffold({
    super.key,
    this.title,
    this.titleWidget,
    required this.body,
    this.maxBodyWidth = double.infinity,
    this.actions,
    this.showBack = true,
    this.onBack,
    this.extendBodyBehindHeader = false,
    this.resizeToAvoidBottomInset = true,
    this.hideHeader = false,
    this.showBackground = true,
    this.useShellHeader = false,
    this.headerBranchIndex,
    this.headerBlurViaWebView = false,
    this.headerBackdropKey,
    this.flushHeader = false,
    this.headerWrapper,
    this.drawHeader = true,
  });

  @override
  State<GlazeScaffold> createState() => _GlazeScaffoldState();
}

class _GlazeScaffoldState extends State<GlazeScaffold> {
  /// Keeps the scaffold — and the body under it — the same element while the
  /// wrappers above it come and go. [GlazeBackground] is added and dropped here
  /// with [GlazeScaffold.showBackground], and its own layers (`CardBackdrop`,
  /// the image) with the theme and battery saver; without the key each of
  /// those changes unmounted the whole body and built it again.
  ///
  /// For the chat that rebuild was fatal, not just wasteful. A fresh
  /// `InAppWebView` takes over the shared keep-alive WebView while the old one
  /// is still mounted, and disposing the old one then pulls the WebView out of
  /// the new one's container: the page is left detached and hidden, so it never
  /// paints again and the chat goes blank.
  final GlobalKey _contentKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    // Inside a desktop window the window's title bar is the header: nothing is
    // drawn or kept clear for one here, the title and actions are published to
    // that bar, and going back steps the window back. The window's glass is
    // the background, too, as it is behind Settings — every window reads the
    // same, whatever [showBackground] asks for on a phone.
    final inWindow = DetachedShellHost.drawsChrome(context);
    final fallbackBack =
        widget.onBack ?? () => Navigator.of(context).maybePop();
    void backHandler() {
      if (inWindow && popDesktopWindow(context)) return;
      fallbackBack();
    }

    final isIosLikeTargetPlatform =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS);
    // Use GoRouter's declarative stack, NOT Navigator.canPop(). During a
    // `go('/chat/...')` transition the outgoing route is still in the
    // Navigator's animation history, so `Navigator.canPop()` transiently
    // returns true and that stale value gets baked into `PopScope.canPop`.
    // On iOS that let the edge-swipe perform a real pop of the only remaining
    // page, emptying the root navigator and closing the app. GoRouter's match
    // list is updated synchronously on `go` (a top-level route reports false),
    // while genuinely pushed routes still report true so the iOS swipe-back
    // keeps working there. A screen pumped without a router (a focused widget
    // test) has no stack to consult, so it reads as unpoppable.
    final navigatorCanPop = GoRouter.maybeOf(context)?.canPop() ?? false;

    // In the desktop middle column under the app's own title bar, that bar
    // draws this header (see [TitleBarHeaderScope]): the row keeps its space
    // here, empty, and the title, back button and actions are published.
    final inTitleBar =
        !widget.useShellHeader && TitleBarHeaderScope.of(context);

    final useFlatHeader = context.surfaces.usesGlazePalette;
    final headerRow = SafeArea(
      bottom: false,
      child: Padding(
        padding: widget.flushHeader
            ? EdgeInsets.zero
            : useFlatHeader
            // Where the shell draws its flat header, so a pushed screen's back
            // button and title don't sit apart from a tab's.
            ? EdgeInsetsDirectional.only(
                start: widget.showBack ? 4 : 16,
                end: 4,
              )
            : const EdgeInsets.fromLTRB(16, 10, 16, 0),
        child: inTitleBar
            ? const SizedBox(height: kTitleBarHiddenHeaderHeight)
            : GlazeAppBar(
                title: widget.title,
                titleWidget: widget.titleWidget,
                actions: widget.actions,
                showBack: widget.showBack,
                onBack: backHandler,
                flat: !widget.flushHeader && useFlatHeader,
                blurViaWebView: widget.headerBlurViaWebView,
                backdropKey: widget.headerBackdropKey,
                borderRadius: widget.flushHeader
                    ? BorderRadius.zero
                    : const BorderRadius.all(Radius.circular(20)),
              ),
      ),
    );
    // The flat header has no surface of its own, so a body scrolling behind it
    // would show through the title.
    final header =
        useFlatHeader &&
            widget.extendBodyBehindHeader &&
            !widget.flushHeader &&
            !inTitleBar
        ? ColoredBox(color: context.surfaces.canvas, child: headerRow)
        : headerRow;

    final headerHideDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : kGlazeHeaderHideDuration;
    final animatedHeader = AnimatedSlide(
      offset: widget.hideHeader
          ? const Offset(0, -kGlazeHeaderHideSlideFactor)
          : Offset.zero,
      duration: headerHideDuration,
      curve: kGlazeHeaderHideCurve,
      child: AnimatedOpacity(
        opacity: widget.hideHeader ? 0.0 : 1.0,
        duration: headerHideDuration,
        curve: kGlazeHeaderHideCurve,
        child: header,
      ),
    );

    // When delegating to the shell's persistent header, reserve the same space
    // the local header would occupy but draw nothing — the shell paints the
    // header on top.
    final headerSlot = inWindow
        ? const SizedBox.shrink()
        : widget.useShellHeader
        ? const SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: SizedBox(height: 56),
            ),
          )
        : (!widget.drawHeader && !inTitleBar)
        ? const SizedBox.shrink()
        : animatedHeader;

    final body = widget.maxBodyWidth.isFinite
        ? ContentWidth(maxWidth: widget.maxBodyWidth, child: widget.body)
        : widget.body;

    final scaffold = BackPopScope(
      key: _contentKey,
      canPop: isIosLikeTargetPlatform ? navigatorCanPop : !widget.showBack,
      onBack: backHandler,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        resizeToAvoidBottomInset: widget.resizeToAvoidBottomInset,
        body: widget.extendBodyBehindHeader
            ? Stack(
                children: [
                  Positioned.fill(child: body),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: widget.headerWrapper?.call(headerSlot) ?? headerSlot,
                  ),
                ],
              )
            : Column(
                children: [
                  headerSlot,
                  Expanded(
                    child: MediaQuery.removePadding(
                      context: context,
                      removeTop: true,
                      child: body,
                    ),
                  ),
                ],
              ),
      ),
    );

    final withBackground = widget.showBackground && !inWindow
        ? GlazeBackground(child: scaffold)
        : scaffold;

    if (!widget.useShellHeader && !inTitleBar && !inWindow) {
      return withBackground;
    }

    return _ShellHeaderPublisher(
      branchIndex: inTitleBar
          ? titleBarHeaderBranchFor(context)
          : widget.headerBranchIndex ?? 0,
      config: ShellHeaderConfig(
        title: widget.title,
        titleWidget: widget.titleWidget,
        actions: widget.actions,
        showBack: widget.showBack,
        onBack: backHandler,
        flat: useFlatHeader,
      ),
      child: withBackground,
    );
  }
}

/// Publishes a [ShellHeaderConfig] into [shellHeaderProvider] for as long as it
/// is mounted, re-publishing when the config changes. Used by [GlazeScaffold]
/// in `useShellHeader` mode. Mutations are deferred past the build phase.
class _ShellHeaderPublisher extends ConsumerStatefulWidget {
  final int branchIndex;
  final ShellHeaderConfig config;
  final Widget child;

  const _ShellHeaderPublisher({
    required this.branchIndex,
    required this.config,
    required this.child,
  });

  @override
  ConsumerState<_ShellHeaderPublisher> createState() =>
      _ShellHeaderPublisherState();
}

class _ShellHeaderPublisherState extends ConsumerState<_ShellHeaderPublisher> {
  // Cached so it can be used safely in [dispose].
  ShellHeaderRegistry? _registry;

  void _publish() {
    if (!mounted) return;
    _registry?.publish(
      this,
      shellHeaderBranchFor(context, widget.branchIndex),
      widget.config,
    );
  }

  @override
  void initState() {
    super.initState();
    _registry = ref.read(shellHeaderProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) => _publish());
  }

  @override
  void didUpdateWidget(covariant _ShellHeaderPublisher oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _publish());
  }

  @override
  void dispose() {
    final registry = _registry;
    WidgetsBinding.instance.addPostFrameCallback((_) => registry?.remove(this));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Wraps a header's title text so [onTap] fires on the text itself, not the
/// whole row it is expanded into. Returns [child] untouched when [onTap] is
/// null.
Widget tappableHeaderTitle({required Widget child, VoidCallback? onTap}) {
  if (onTap == null) return child;
  return Align(
    alignment: Alignment.centerLeft,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: child,
    ),
  );
}

/// Standalone floating glassmorphic app bar — use this directly when you
/// need to embed the header inside a body Column (e.g. shell-tab screens).
class GlazeAppBar extends ConsumerWidget {
  final String? title;
  final Widget? titleWidget;
  final List<Widget>? actions;
  final bool showBack;
  final VoidCallback? onBack;
  final Widget? leading;
  final BorderRadius borderRadius;

  /// When the header floats over a chat WebView that Flutter cannot sample,
  /// its blur is reproduced by a CSS strip inside the WebView (see
  /// [GlassSurface.blurViaWebView]) and the Flutter BackdropFilter is dropped.
  /// Only the chat header sets this — standalone shell-tab headers keep their
  /// own blur.
  final bool blurViaWebView;

  /// Passed straight to [GlassSurface.backdropKey]: the header joins the
  /// backdrop group of the chrome it is painted alongside, so the engine blurs
  /// the backdrop once for all of them.
  final BackdropKey? backdropKey;

  /// Outline of the bar; all four sides when null.
  final BoxBorder? border;

  /// False drops the leading slot — back button, [leading] or logo — and the
  /// title starts at the edge gutter. For a header whose back button is drawn
  /// beside it: a desktop sidebar panel's, at the top of the strip.
  final bool showLeading;

  /// Called on a tap on the plain-text [title]; ignored with [titleWidget].
  final VoidCallback? onTitleTap;

  /// Plain Komikku-style header matching [ShellHeaderConfig.flat] when true.
  final bool flat;

  const GlazeAppBar({
    super.key,
    this.title,
    this.titleWidget,
    this.onTitleTap,
    this.actions,
    this.showBack = false,
    this.onBack,
    this.leading,
    this.borderRadius = const BorderRadius.all(Radius.circular(20)),
    this.blurViaWebView = false,
    this.backdropKey,
    this.border,
    this.showLeading = true,
    this.flat = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (flat) {
      return HeaderTitleSize(
        size: HeaderTitleSize.page,
        child: SizedBox(
          height: 56,
          child: Row(
            children: [
              if (showLeading && showBack)
                IconButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  onPressed: onBack ?? () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.arrow_back_rounded),
                )
              else if (showLeading && leading != null)
                leading!,
              Expanded(
                child:
                    titleWidget ??
                    (title != null
                        ? tappableHeaderTitle(
                            onTap: onTitleTap,
                            child: Text(
                              title!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: context.cs.onSurface,
                                fontSize: 22,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          )
                        : const SizedBox.shrink()),
              ),
              ...?actions,
            ],
          ),
        ),
      );
    }
    return GlassSurface(
      enableRipple: true,
      blurViaWebView: blurViaWebView,
      backdropKey: backdropKey,
      borderRadius: borderRadius,
      border: border ?? Border.all(color: context.cs.outlineVariant),
      child: SizedBox(
        height: 56,
        child: Row(
          children: [
            // Left: back button OR logo
            SizedBox(
              width: showLeading ? 52 : 16,
              child: !showLeading
                  ? null
                  : showBack
                  ? IconButton(
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).backButtonTooltip,
                      icon: const Icon(Icons.arrow_back_rounded),
                      color: context.cs.onSurface,
                      onPressed:
                          onBack ?? () => Navigator.of(context).maybePop(),
                    )
                  : leading ??
                        Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: _GlazeLogo(),
                        ),
            ),
            // Title
            Expanded(
              child:
                  titleWidget ??
                  (title != null
                      ? tappableHeaderTitle(
                          onTap: onTitleTap,
                          child: Text(
                            title!,
                            style: TextStyle(
                              color: context.cs.onSurface,
                              fontSize: 18,
                              fontWeight: FontWeight.w500,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        )
                      : const SizedBox.shrink()),
            ),
            // Right actions
            if (actions != null)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Row(mainAxisSize: MainAxisSize.min, children: actions!),
              )
            else
              const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }
}

/// Gokko logo mark, tinted with the theme accent.
class _GlazeLogo extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SvgPicture.string(
      glazeFilledLogoSvg,
      width: 32,
      height: 32,
      fit: BoxFit.contain,
      colorFilter: ColorFilter.mode(context.cs.primary, BlendMode.srcIn),
    );
  }
}

// ─── Shared ghost pill button ──────────────────────────────────────────────
