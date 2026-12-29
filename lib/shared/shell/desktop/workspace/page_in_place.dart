import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../widgets/glaze_background.dart';
import '../../../widgets/glaze_sheet.dart';
import '../../shell_header_provider.dart';
import '../desktop_layout_provider.dart';
import 'docked_page_frame.dart';
import 'docked_place.dart';
import 'page_area.dart';

/// Opens [builder] as a page in the spot the user is working in: the docked
/// page's, beside a chat or a list, or the page it was opened from. The rebuilt
/// layout's answer to what used to be a floating window.
///
/// It is a route all the same, so the screen inside closes, returns its result
/// and asks about unsaved changes the way it does in a phone's sheet.
Future<T?> showPageInPlace<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  String? title,
  List<Widget>? actions,
  double maxWidth = kDockedPageMaxWidth,
  bool wholeArea = false,
  bool dismissible = true,
}) => Navigator.of(context, rootNavigator: true).push<T>(
  _PlacedPageRoute<T>(
    builder: builder,
    title: title,
    actions: actions,
    maxWidth: maxWidth,
    wholeArea: wholeArea,
    dismissible: dismissible,
    label: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  ),
);

class _PlacedPageRoute<T> extends PopupRoute<T> implements PlacedPage {
  _PlacedPageRoute({
    required this.builder,
    required this.title,
    required this.actions,
    required this.maxWidth,
    required this.wholeArea,
    required this.dismissible,
    required this.label,
  });

  final WidgetBuilder builder;
  final String? title;
  final List<Widget>? actions;
  final double maxWidth;
  @override
  final bool wholeArea;
  final bool dismissible;
  final String label;

  final closeGuard = GlazeSheetCloseGuard();
  bool _asking = false;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => dismissible;

  @override
  String get barrierLabel => label;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 180);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 110);

  @override
  Widget buildModalBarrier() => _Surroundings(route: this);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => _PlacedPageView(
    route: this,
    child: Builder(builder: builder),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => MediaQuery.disableAnimationsOf(context)
      ? child
      : FadeTransition(opacity: animation, child: child);

  @override
  Future<void> leave() async {
    if (_asking) return;
    final confirm = closeGuard.confirm;
    if (confirm != null) {
      _asking = true;
      final agreed = await confirm();
      _asking = false;
      if (!agreed) return;
    }
    // The editor may have closed the page itself while it asked.
    final navigator = this.navigator;
    if (navigator == null || !isActive) return;
    // pop(), not maybePop(): leaving goes from whichever inner level the page
    // is on, which a PopScope would only step back out of.
    isCurrent ? navigator.pop() : navigator.removeRoute(this);
  }
}

/// What is around the page. A press there leaves the page and still does what
/// it was meant to do, so the sidebar takes one click. The chat beside a page
/// can be read and scrolled without losing it.
class _Surroundings extends ConsumerWidget {
  const _Surroundings({required this.route});

  final _PlacedPageRoute<Object?> route;

  @override
  Widget build(BuildContext context, WidgetRef ref) => _PressThrough(
    route: route,
    keepOpen: ref.watch(
      pageAreaProvider.select(
        (area) => area?.mode == DockMode.beside ? area?.main : null,
      ),
    ),
  );
}

class _PressThrough extends LeafRenderObjectWidget {
  const _PressThrough({required this.route, required this.keepOpen});

  final _PlacedPageRoute<Object?> route;
  final Rect? keepOpen;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPressThrough(route, keepOpen);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPressThrough renderObject,
  ) => renderObject
    ..route = route
    ..keepOpen = keepOpen;
}

class _RenderPressThrough extends RenderBox {
  _RenderPressThrough(this.route, this.keepOpen);

  _PlacedPageRoute<Object?> route;
  Rect? keepOpen;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (keepOpen?.contains(position) ?? false) return false;
    result.add(BoxHitTestEntry(this, position));
    // With a question to ask first, the press only asks it.
    return !route.dismissible || route.closeGuard.confirm != null;
  }

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent && route.dismissible) {
      unawaited(route.leave());
    }
  }
}

class _PlacedPageView extends ConsumerStatefulWidget {
  const _PlacedPageView({required this.route, required this.child});

  final _PlacedPageRoute<Object?> route;
  final Widget child;

  @override
  ConsumerState<_PlacedPageView> createState() => _PlacedPageViewState();
}

class _PlacedPageViewState extends ConsumerState<_PlacedPageView> {
  /// Header pseudo-branches of these pages, far below the docked ones (see
  /// `dockedHeaderBranch`), whose way of stepping back they share.
  static int _nextBranch = -1000000000;

  final int _branch = _nextBranch--;
  late final PlacedPagesNotifier _pages;

  @override
  void initState() {
    super.initState();
    _pages = ref.read(placedPagesProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pages.add(widget.route);
    });
  }

  @override
  void dispose() {
    final (pages, route) = (_pages, widget.route);
    WidgetsBinding.instance.addPostFrameCallback((_) => pages.remove(route));
    super.dispose();
  }

  /// Escape steps back and Ctrl+W leaves, as on a docked page. Taken here
  /// because a text field keeps Escape to itself.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final route = widget.route;
    if (event is! KeyDownEvent || !route.isCurrent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      unawaited(route.navigator?.maybePop());
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyW &&
        HardwareKeyboard.instance.isControlPressed) {
      unawaited(route.leave());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final route = widget.route;
    final area = ref.watch(pageAreaProvider);
    final published = ref
        .watch(
          shellHeaderProvider.select((e) => resolveShellHeader(e, _branch)),
        )
        ?.config;
    final config = ShellHeaderConfig(
      title: published?.title ?? route.title,
      titleWidget: published?.titleWidget,
      actions: [...?published?.actions, ...?route.actions],
    );
    final mode = area == null || route.wholeArea ? DockMode.cover : area.mode;
    Widget page = DockedPageFrame(
      mode: mode,
      config: config,
      maxWidth: route.maxWidth,
      onBack: published?.innerBack ?? () => unawaited(route.leave()),
      child: GlazeSheetWindowScope(
        contentSized: false,
        closeGuard: route.closeGuard,
        child: DetachedShellHost(
          hasChrome: true,
          headerBranch: _branch,
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            removeBottom: true,
            child: widget.child,
          ),
        ),
      ),
    );
    // The page it covers has nothing behind it to hide the old one with.
    if (mode == DockMode.list) page = GlazeBackground(child: page);
    final whole = Offset.zero & MediaQuery.sizeOf(context);
    return DesktopScope(
      isDesktop: true,
      child: Stack(
        children: [
          Positioned.fromRect(
            rect: area == null
                ? whole
                : route.wholeArea
                ? area.main
                : area.dock,
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: _onKey,
              child: ClipRect(child: page),
            ),
          ),
        ],
      ),
    );
  }
}
