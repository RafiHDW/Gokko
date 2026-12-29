import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../shell_header_provider.dart';
import '../desktop_layout_provider.dart';
import 'docked_page_content.dart';
import 'docked_page_frame.dart';
import 'docked_place.dart';
import 'page_area.dart';
import 'page_in_place.dart';

/// Pages the desktop layout docks where the user is, each with the route it
/// has on phones, or null for one without a route, which its caller then opens
/// itself (see [openDocked]).
///
/// A view id may carry arguments as a query, `settings?highlight=language`;
/// [dockedViewName] is the id without them.
const dockedViews = <String, String?>{
  'settings': '/settings/app',
  'theme-settings': '/settings/appearance',
  'theme-library': null,
  'chat-customize': null,
  'chat-text': null,
  'third-party-providers': null,
  'plugins': null,
  // `?id=<plugin>`.
  'plugin-detail': null,
  // `?id=<plugin>`.
  'plugin-history': null,
  // `?id=<character>`, or `?new=<id>` for a character not yet created.
  'character-editor': null,
  // `?preset=<id>&block=<id>`: works on the preset editor it was opened from.
  'preset-block': null,
  'lorebook-editor': null,
  // `?id=<script>&scope=global|preset|studio[&preset=<id>]`.
  'regex-editor': null,
  'about': '/settings/about',
  'logs': '/settings/about/logs',
  // `?path=<file>`.
  'log-view': null,
  'sync': '/sync',
  'backup': '/settings/app',
  'personas': null,
  'lorebooks': null,
  'regex': null,
  'glossary': null,
  // `?id=<tool>&char=<character>&preset=<preset>`; see `chatToolScreen`.
  'chat-tool': null,
  'stats': null,
  'images': null,
  // `?id=<preset>`, or `?new=1`.
  'preset-editor': null,
  // The connection in use, beside the list of them.
  'connection': null,
  'agents': null,
};

/// Editors open over the page they were opened from. Everything else belongs
/// to Settings, and opens there unless a chat is up.
const _editorViews = {
  'character-editor',
  'preset-editor',
  'preset-block',
  'lorebook-editor',
  'regex-editor',
  'connection',
  'agents',
};

/// Pages that move data and must not be left while they are busy.
const _transferViews = {'backup', 'sync'};

/// [viewId] without the arguments it may carry (`settings?highlight=x` →
/// `settings`).
String dockedViewName(String viewId) => Uri.parse(viewId).path;

String presetEditorView(String presetId) =>
    Uri(path: 'preset-editor', queryParameters: {'id': presetId}).toString();

/// A page docked at one [place] (see `dockPlaceOf`), with whatever was opened
/// from inside it stacked on top.
@immutable
class DockedPage {
  const DockedPage({required this.id, required this.place, required this.stack})
    : assert(stack.length > 0);

  final int id;
  final String place;

  /// Views from root to top; never empty. The top one is on screen.
  final List<String> stack;

  String get rootView => stack.first;

  String get activeView => stack.last;

  bool get canGoBack => stack.length > 1;

  DockedPage withStack(List<String> stack) =>
      DockedPage(id: id, place: place, stack: stack);
}

/// The docked pages, the newest at each place last.
class DockedPagesNotifier extends Notifier<List<DockedPage>> {
  int _nextId = 1;

  @override
  List<DockedPage> build() => const [];

  DockedPage? byId(int id) => state.where((p) => p.id == id).firstOrNull;

  /// Opens [viewId] as the one page docked at [place], closing what was there.
  /// Asking for the page that is already open steps back to its root.
  void dock(String viewId, String place) {
    final here = state.where((p) => p.place == place).toList();
    final open = here.where((p) => p.rootView == viewId).firstOrNull;
    state = [
      for (final page in state)
        if (page.id != open?.id) page,
      open?.withStack([viewId]) ??
          DockedPage(id: _nextId++, place: place, stack: [viewId]),
    ];
    // A running backup or an unsaved new character may refuse to close. It
    // then waits underneath and shows again when this page is closed.
    for (final page in here) {
      if (page.id != open?.id) requestClose(page.id);
    }
  }

  /// Stacks [viewId] on top of page [id].
  void push(int id, String viewId) {
    final page = byId(id);
    if (page != null) _replace(page.withStack([...page.stack, viewId]));
  }

  /// Steps page [id] back one view, closing it from its root.
  void pop(int id) {
    final page = byId(id);
    if (page == null) return;
    if (!page.canGoBack) {
      close(id);
      return;
    }
    _replace(page.withStack(page.stack.sublist(0, page.stack.length - 1)));
  }

  /// One step back in page [id]: inside its screen, then to the page under it,
  /// then away.
  void stepBack(int id) {
    final inner = _innerBack(id);
    inner == null ? requestClose(id, back: true) : inner();
  }

  /// Whether the screen of page [id] has a step back of its own.
  bool hasInnerBack(int id) => _innerBack(id) != null;

  ShellHeaderConfig? _headerOf(DockedPage page) => resolveShellHeader(
    ref.read(shellHeaderProvider),
    dockedHeaderBranch(page.id, page.stack.length - 1),
  )?.config;

  void Function()? _innerBack(int id) {
    final page = byId(id);
    return page == null ? null : _headerOf(page)?.innerBack;
  }

  /// User-initiated close, distinct from a completed save or discard.
  void requestClose(int id, {bool back = false}) {
    final page = byId(id);
    if (page == null) return;
    final view = Uri.parse(page.activeView);
    final newCharacter =
        view.path == 'character-editor' &&
        view.queryParameters.containsKey('new');
    if (newCharacter || _transferViews.contains(view.path)) {
      final config = _headerOf(page);
      // These sheets own their discard/busy checks. Wait for the sheet
      // to publish its handler rather than closing during its first frame.
      final handler = newCharacter ? config?.innerBack : config?.onBack;
      handler?.call();
      return;
    }
    back ? pop(id) : close(id);
  }

  void close(int id) {
    if (byId(id) == null) return;
    state = [
      for (final page in state)
        if (page.id != id) page,
    ];
  }

  /// Closes every page [test] holds for. Safe to call late, from a callback
  /// that may outlive the app (a disposed screen's cleanup).
  void closeWhere(bool Function(DockedPage page) test) {
    if (!ref.mounted) return;
    for (final page in [...state]) {
      if (test(page)) close(page.id);
    }
  }

  void _replace(DockedPage page) => state = [
    for (final p in state)
      if (p.id == page.id) page else p,
  ];
}

final dockedPagesProvider =
    NotifierProvider<DockedPagesNotifier, List<DockedPage>>(
      DockedPagesNotifier.new,
    );

/// Marks the subtree of docked page [pageId], so a screen inside stacks what
/// it opens on its own page (see [openDocked]).
class DockedPageScope extends InheritedWidget {
  const DockedPageScope({
    super.key,
    required this.pageId,
    required super.child,
  });

  final int pageId;

  static int? idOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<DockedPageScope>()?.pageId;

  @override
  bool updateShouldNotify(DockedPageScope oldWidget) =>
      pageId != oldWidget.pageId;
}

/// Shell-header pseudo-branch that level [depth] of docked page [pageId]
/// publishes under: its levels stay mounted together, and each keeps a header
/// of its own. Kept well below `kDetachedChromeBranch` so it cannot collide
/// with it or a real branch.
int dockedHeaderBranch(int pageId, int depth) =>
    _firstDockedBranch - pageId * 100 - depth;

const int _firstDockedBranch = -1000000;

bool isDockedHeaderBranch(int? branch) =>
    branch != null && branch <= _firstDockedBranch;

/// Opens [viewId] as a page where the user is when the desktop layout is up,
/// and returns whether it did; on phones it does nothing and returns false, so
/// the caller navigates there the phone's way.
///
/// One page is docked at a time, with anything opened from inside it stacked
/// on top.
bool openDocked(BuildContext context, String viewId) {
  if (!isDesktopLayout(context)) return false;
  final name = dockedViewName(viewId);
  if (!dockedViews.containsKey(name)) return false;
  if (!dockedPagesVisibleFrom(context)) {
    // Opened from a page that covers the docked ones, it goes on top of that.
    unawaited(
      showPageInPlace<void>(
        context,
        title: dockedPageTitle(viewId),
        maxWidth: dockedPageMaxWidth(viewId),
        builder: (_) => dockedPageContent(viewId),
      ),
    );
    return true;
  }
  final pages = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(dockedPagesProvider.notifier);
  final pageId = DockedPageScope.idOf(context);
  final host = pageId == null ? null : pages.byId(pageId);
  if (host != null) {
    if (host.activeView != viewId) pages.push(host.id, viewId);
    return true;
  }
  final router = GoRouter.of(context);
  var place = dockPlaceOf(router.routerDelegate.currentConfiguration.uri);
  if (place != kChatPlace && !_editorViews.contains(name)) {
    if (place != kSettingsPlace) router.go('/settings');
    place = kSettingsPlace;
  }
  pages.dock(viewId, place);
  return true;
}

/// Docks [viewId] on desktop (see [openDocked]), or navigates to its route on
/// phones.
void goOrDock(BuildContext context, String viewId, {String? route}) {
  if (openDocked(context, viewId)) return;
  context.push(route ?? dockedViews[viewId] ?? '/$viewId');
}

/// Whether a page docked from [context] would be seen: not from a route pushed
/// over the whole app (a page opened in place, a dialog, a full-screen page),
/// which covers the shell the docked pages are drawn in.
bool dockedPagesVisibleFrom(BuildContext context) {
  final route = ModalRoute.of(context);
  if (route == null) return true;
  return route.navigator != Navigator.maybeOf(context, rootNavigator: true) ||
      route.isFirst;
}

/// Steps the docked page [context] sits in back one view, closing it from its
/// root, or leaves the page opened in place. Returns false outside both, where
/// the caller goes back its own way.
bool popDockedPage(BuildContext context) {
  final pageId = DockedPageScope.idOf(context);
  if (pageId == null) {
    final route = ModalRoute.of(context);
    if (route is! PlacedPage || !route!.isCurrent) return false;
    route.navigator?.pop();
    return true;
  }
  ProviderScope.containerOf(
    context,
    listen: false,
  ).read(dockedPagesProvider.notifier).pop(pageId);
  return true;
}
