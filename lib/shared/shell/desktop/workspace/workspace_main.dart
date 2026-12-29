import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:window_manager/window_manager.dart';

import '../../../../core/platform/desktop_window.dart';
import '../../../../core/state/active_selection_provider.dart';
import '../../../../features/chat/widgets/chat_column_width.dart';
import '../../../../features/chat_history/chat_history_screen.dart';
import '../../../../features/presets/preset_list_provider.dart';
import '../../../../features/settings/api_list_provider.dart';
import '../../../theme/app_colors.dart';
import '../../../theme/surface_colors.dart';
import '../../../widgets/content_width.dart';
import '../../../widgets/page_fade.dart';
import '../../../widgets/picture_boundary.dart';
import 'docked_pages_provider.dart';
import 'chat_page_slot.dart';
import 'chat_room.dart';
import 'chats_pane.dart';
import 'chat_tools_pane.dart';
import 'chat_tools_state.dart';
import 'column_motion.dart';
import 'docked_pages.dart';
import 'docked_place.dart';
import 'last_chat_provider.dart';
import 'out_of_sight.dart';
import 'page_area.dart';
import 'side_pane_motion.dart';
import 'workspace_header.dart';
import 'workspace_sizes.dart';

/// Everything beside the sidebar: the list of chats, the open page under its
/// header, and next to it the chat's tools or the docked page.
///
/// Another page needs the room in another shape. The old one keeps its own
/// until it has faded out, and the new one fades in on its own (see
/// [PageFade]); the pages themselves fade in step inside the navigators.
///
/// On one page the columns move when one of them folds, opens or closes. The
/// chat is laid out once, for the room it ends up with.
class WorkspaceMain extends ConsumerStatefulWidget {
  const WorkspaceMain({
    super.key,
    required this.location,
    required this.currentIndex,
    required this.navWidth,
    required this.navWidthAtRest,
    required this.page,
  });

  final Uri location;
  final int? currentIndex;

  /// The sidebar's width as it is now, and once it stands still. This widget is
  /// laid out beside the latter.
  final Animation<double> navWidth;
  final double navWidthAtRest;

  final Widget page;

  @override
  ConsumerState<WorkspaceMain> createState() => _WorkspaceMainState();
}

class _WorkspaceMainState extends ConsumerState<WorkspaceMain>
    with TickerProviderStateMixin {
  /// What the room is laid out for: the open page, or the one fading out.
  late Uri _shown = widget.location;
  late int? _shownIndex = widget.currentIndex;

  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: PageFade.duration,
    value: 1,
  )..addListener(_showNext);
  late final Animation<double> _opacity = _fade.drive(
    Animatable.fromCallback(
      (t) => t < PageFade.split
          ? 1 - PageFade.fadeOut.transform(t)
          : PageFade.fadeIn.transform(t),
    ),
  );

  /// The chat list is on both sides of the change, and stays as it is.
  bool _keepsChats = false;

  late final AnimationController _move = AnimationController(
    vsync: this,
    duration: ColumnMotion.duration,
    value: 1,
  )..addStatusListener(_dropLeaving);
  late final Animation<double> _moved = _move.drive(
    CurveTween(curve: ColumnMotion.curve),
  );

  /// Where the columns come from and go to: the width of the chat list, and of
  /// what stands beside the chat.
  ({double chats, double pane})? _from;
  ({double chats, double pane})? _to;
  Size? _window;

  /// Whether the pane was not there when it started to move.
  bool _entering = false;

  /// Between a new place for the columns and their first step towards it.
  bool _moving = false;

  /// The pane that is sliding out.
  ui.Image? _leaving;
  double _leavingRatio = 1;
  final GlobalKey _picture = GlobalKey();

  /// How the chat shares the room. Kept as it was once the chat is left.
  ChatRoom? _chatRoom;

  /// The chat that was open last, and is still what the chat's place holds
  /// while another tab is up.
  String? _chatId;

  /// Whether the chat list was needed yet. It then stays as it was left.
  bool _chatsSeen = false;

  /// Kept for [dispose], where `ref` can no longer be read.
  late final PageAreaNotifier _pageArea;

  /// Pages that differ in this need the room in another shape. Setup's tabs
  /// and one chat after another do not.
  static String _sceneOf(Uri location) =>
      _chatIdOf(location) == null ? location.path : 'chat';

  static bool _listsChats(Uri location) =>
      location.path == '/' || _chatIdOf(location) != null;

  static String? _chatIdOf(Uri location) {
    final segments = location.pathSegments;
    return segments.length > 1 && segments.first == 'chat' ? segments[1] : null;
  }

  @override
  void initState() {
    super.initState();
    _chatId = _chatIdOf(widget.location);
    _pageArea = ref.read(pageAreaProvider.notifier);
    _rememberChat(_chatId);
  }

  void _rememberChat(String? chatId) {
    if (chatId == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(lastChatProvider.notifier).opened(chatId);
    });
  }

  @override
  void dispose() {
    _fade.dispose();
    _move.dispose();
    _leaving?.dispose();
    final area = _pageArea;
    WidgetsBinding.instance.addPostFrameCallback((_) => area.publish(null));
    super.dispose();
  }

  void _changeScene() {
    if (_sceneOf(widget.location) == _sceneOf(_shown)) {
      _takeLocation();
      // Also a way back before the old page was gone.
      if (_fade.value < PageFade.split) _fade.value = 1;
    } else if (MediaQuery.disableAnimationsOf(context)) {
      _takeLocation();
      _fade.value = 1;
    } else if (_fade.value >= PageFade.split) {
      _keepsChats = _listsChats(_shown) && _listsChats(widget.location);
      _fade.forward(from: 0);
    }
  }

  ({double chats, double pane}) get _columns {
    final from = _from!, to = _to!, t = _moving ? 0.0 : _moved.value;
    return (
      chats: ui.lerpDouble(from.chats, to.chats, t)!,
      pane: ui.lerpDouble(from.pane, to.pane, t)!,
    );
  }

  void _dropLeaving(AnimationStatus status) {
    if (status != AnimationStatus.completed || _leaving == null) return;
    setState(() {
      _leaving?.dispose();
      _leaving = null;
    });
  }

  /// Sends the columns to [to], or puts them there at once: in a window that
  /// is being resized they follow its edge, and between two pages the change
  /// happens out of sight.
  ///
  /// Called while laying out, with what is on screen still the old picture.
  void _moveColumns(({double chats, double pane}) to, Size window) {
    if (to == _to && window == _window) return;
    final before = _to == null ? null : _columns;
    final still =
        before == null ||
        window != _window ||
        _fade.isAnimating ||
        MediaQuery.disableAnimationsOf(context);
    _window = window;
    _to = to;
    if (still) {
      _from = to;
      _entering = false;
      return;
    }
    _from = before;
    _entering =
        to.pane > 0 &&
        before.pane < to.pane &&
        (before.pane == 0 || _entering || _leaving != null);
    final gone = _leaving;
    _leaving = null;
    if (to.pane == 0 && before.pane > 0) {
      final painted = _picture.currentContext?.findRenderObject();
      if (painted is RenderPictureBoundary && painted.hasSize) {
        _leavingRatio = MediaQuery.devicePixelRatioOf(context);
        final size = painted.size;
        _leaving = painted.take(
          _leavingRatio,
          area: Rect.fromLTRB(
            size.width - before.pane,
            0,
            size.width,
            size.height,
          ),
        );
      }
    }
    gone?.dispose();
    _moving = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _moving = false;
      _move.forward(from: 0);
    });
  }

  void _takeLocation() {
    _shown = widget.location;
    _shownIndex = widget.currentIndex;
  }

  /// Gives the room to the new page once the old one is out of sight.
  void _showNext() {
    if (_fade.value < PageFade.split || _shown == widget.location) return;
    setState(_takeLocation);
  }

  /// Tells the pages opened in place where they go (see `showPageInPlace`).
  /// They are laid out in the root navigator, above this widget.
  void _publishArea(Size size, Rect dock, DockMode mode) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = context.findRenderObject();
      final overlay = Navigator.of(
        context,
        rootNavigator: true,
      ).overlay?.context.findRenderObject();
      if (box is! RenderBox || !box.hasSize || overlay == null) return;
      final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
      _pageArea.publish(
        PageArea(main: origin & size, dock: dock.shift(origin), mode: mode),
      );
    });
  }

  @override
  void didUpdateWidget(WorkspaceMain old) {
    super.didUpdateWidget(old);
    _changeScene();
    // A page opened in place was about the page that was left.
    if (dockPlaceOf(old.location) != dockPlaceOf(widget.location) ||
        _chatIdOf(old.location) != _chatIdOf(widget.location)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(placedPagesProvider.notifier).leaveAll();
      });
    }
    // A character's page is gone once it is left, and what was docked over it
    // could never be reached again.
    final left = dockPlaceOf(old.location);
    if (left.startsWith('/character/') &&
        left != dockPlaceOf(widget.location)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref
            .read(dockedPagesProvider.notifier)
            .closeWhere((page) => page.place == left);
      });
    }
    final chatId = _chatIdOf(widget.location);
    if (chatId == null || chatId == _chatId) return;
    _rememberChat(chatId);
    // Another chat starts from its list of tools: the open one was about the
    // chat that was left.
    if (_chatId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final open = dockedAt(ref.read(dockedPagesProvider), kChatPlace);
        if (open == null) return;
        ref.read(dockedPagesProvider.notifier).requestClose(open.id);
      });
    }
    _chatId = chatId;
  }

  void _setChatTools(bool shown, double width) {
    ref.read(chatToolsStateProvider.notifier).show(shown, width: width);
    final open = dockedAt(ref.read(dockedPagesProvider), kChatPlace);
    if (!shown) ref.read(placedPagesProvider.notifier).leaveAll();
    if (!shown && open != null) {
      ref.read(dockedPagesProvider.notifier).requestClose(open.id);
    }
  }

  /// Unfolds the chat list, which takes the room of the tools. In a window too
  /// small even then it takes the chat's.
  void _unfoldChats(double width, WorkspaceSizes sizes) {
    final shown = chatToolsShown(ref.read(chatToolsStateProvider), width);
    if (ChatRoom.of(width, sizes: sizes, shown: false).strip) {
      context.go('/');
      return;
    }
    if (shown || dockedAt(ref.read(dockedPagesProvider), kChatPlace) != null) {
      _setChatTools(false, width);
    }
  }

  /// A list never stands beside an empty page: it opens on Gokko Settings, or
  /// on the preset or connection in use.
  void _openDefault(String place, String? activePreset) {
    final view = switch (place) {
      kSettingsPlace => 'settings',
      kPresetsPlace when activePreset != null => presetEditorView(activePreset),
      kConnectionPlace => 'connection',
      kAgentsPlace => 'agents',
      _ => null,
    };
    if (view == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || dockPlaceOf(widget.location) != place) return;
      if (dockedAt(ref.read(dockedPagesProvider), place) != null) return;
      ref.read(dockedPagesProvider.notifier).dock(view, place);
    });
  }

  @override
  Widget build(BuildContext context) {
    final path = _shown.path;
    final place = dockPlaceOf(_shown);
    final docked = ref.watch(
      dockedPagesProvider.select((pages) => dockedAt(pages, place)),
    );
    String? activePreset;
    var items = true;
    if (place == kPresetsPlace) {
      final presets = ref.watch(presetListProvider).value ?? const [];
      final activeId = ref.watch(activePresetIdProvider);
      items = presets.isNotEmpty;
      if (presets.any((p) => p.id == activeId)) activePreset = activeId;
    } else if (place == kConnectionPlace) {
      items = ref.watch(hasConnectionsProvider);
    }
    if (docked == null && items) _openDefault(place, activePreset);

    final chatId = _chatIdOf(_shown);
    final hasChats = ref.watch(hasChatsProvider);
    final chats = _listsChats(_shown) && hasChats;
    final chatDocked = ref.watch(
      dockedPagesProvider.select((pages) => dockedAt(pages, kChatPlace)),
    );
    _chatsSeen |= chats;
    final tools = ref.watch(chatToolsStateProvider);
    final choseColumn = ref.watch(desktopChatColumnProvider);
    final placed = ref.watch(
      placedPagesProvider.select((pages) => pages.any((p) => !p.wholeArea)),
    );
    final windowWidth = MediaQuery.sizeOf(context).width;
    final sizes = WorkspaceSizes.of(windowWidth);

    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final height = box.maxHeight;
        final toolsShown = chatToolsShown(tools, width);
        final occupied = chatDocked != null || placed;
        if (_chatRoom == null || _chatIdOf(widget.location) != null) {
          _chatRoom = ChatRoom.of(
            width,
            sizes: sizes,
            shown: toolsShown || occupied,
            editor:
                placed ||
                chatDocked != null &&
                    dockedViewName(chatDocked.rootView) != 'chat-tool',
          );
        }
        final chatRoom = _chatRoom!;
        // The very first chat has no list to stand beside yet.
        final chatWidth =
            chatRoom.pageWidth + (hasChats ? 0 : chatRoom.listWidth);
        final room = chatId == null ? null : chatRoom;
        final mode = room != null && !room.over
            ? DockMode.beside
            : dockModeOf(place, items: items);
        final list = mode == DockMode.list;
        final chatsWidth = !chats ? 0.0 : room?.listWidth ?? sizes.list;
        final pageWidth = list
            ? sizes.list
            : room == null
            ? width - chatsWidth
            : chatWidth;
        // Beside the chat it starts under the header, clear of the window's
        // buttons.
        final dock = switch (mode) {
          DockMode.list => Rect.fromLTRB(pageWidth, 0, width, height),
          DockMode.beside => Rect.fromLTRB(
            room!.paneLeft,
            kWorkspaceHeaderHeight,
            width,
            height,
          ),
          DockMode.cover => Rect.fromLTRB(
            room == null ? chatsWidth : 0,
            0,
            width,
            height,
          ),
        };
        _publishArea(box.biggest, dock, mode);
        final beside = mode == DockMode.beside;
        // In a small window a docked page covers the tools as well.
        final paneShown =
            room != null &&
            (beside ? toolsShown || occupied : toolsShown && docked == null);
        _moveColumns((
          chats: chatsWidth,
          pane: paneShown ? room.paneWidth : 0,
        ), MediaQuery.sizeOf(context));
        final entrance = _entering ? _moved : kAlwaysCompleteAnimation;
        final settings = path.startsWith('/settings') || path == '/setup';
        final chatColumn = desktopChatColumn(
          pageWidth,
          windowWidth: windowWidth,
          chose: choseColumn,
        );
        final chatsPane = Offstage(
          offstage: !chats,
          child: TickerMode(
            enabled: chats,
            child: ExcludeFocus(
              excluding: !chats,
              child: FadeTransition(
                opacity: _keepsChats ? kAlwaysCompleteAnimation : _opacity,
                child: ChatsPane(
                  location: _shown,
                  fullWidth: sizes.list,
                  strip: room?.strip ?? false,
                  onUnfold: () => _unfoldChats(width, sizes),
                ),
              ),
            ),
          ),
        );
        final page = Column(
          children: [
            FadeTransition(
              opacity: _opacity,
              child: WorkspaceHeader(
                // The old title is gone by then, and does not fade again.
                key: ValueKey(_sceneOf(_shown)),
                path: path,
                currentIndex: _shownIndex,
                reachesWindowEdge: chatsWidth + pageWidth == width,
                contentWidth: room == null
                    ? null
                    : 2 * kChatColumnGutter + chatColumn,
                // The list beside it is the way out.
                showBack: !chats,
                trailing: room == null
                    ? null
                    : ChatToolsButton(
                        shown: toolsShown || occupied,
                        onTap: () =>
                            _setChatTools(!(toolsShown || occupied), width),
                      ),
              ),
            ),
            Expanded(
              key: const ValueKey('desktop-content'),
              child: PaneContent(
                maxWidth: settings ? double.infinity : null,
                child: widget.page,
              ),
            ),
          ],
        );
        final edge = FadeTransition(
          opacity: chats && _keepsChats ? kAlwaysCompleteAnimation : _opacity,
          child: ColoredBox(color: context.surfaces.quietHairlineBorder),
        );
        // The pane itself. Above the tools it is empty, under the window's
        // buttons.
        final ground = FadeTransition(
          opacity: _opacity,
          child: SidePaneSurface(
            color: occupied ? context.cs.surface : null,
            child: usesCustomAppTitleBar
                ? const Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      height: kWorkspaceHeaderHeight,
                      child: DragToMoveArea(child: SizedBox.expand()),
                    ),
                  )
                : const SizedBox.expand(),
          ),
        );
        // Stays in the tree under an open tool, so it is as it was left.
        final toolsPane = room == null || !toolsShown
            ? null
            : OutOfSight(
                hidden: docked != null,
                child: FadeTransition(
                  opacity: _opacity,
                  child: SidePaneEntrance(
                    animation: entrance,
                    child: ChatToolsPane(charId: chatId!),
                  ),
                ),
              );
        final dockedPages = FadeTransition(
          opacity: _opacity,
          child: SidePaneEntrance(
            animation: beside ? entrance : kAlwaysCompleteAnimation,
            child: DockedPages(place: place, mode: mode, items: items),
          ),
        );

        return ChatPageRoom(
          width: chatWidth,
          toolsShown: toolsShown || occupied,
          child: PictureBoundary(
            key: _picture,
            child: AnimatedBuilder(
              animation: Listenable.merge([_move, widget.navWidth]),
              builder: (context, _) {
                final now = _columns;
                // How far the sidebar still is from where it will stand.
                final nav = widget.navWidth.value - widget.navWidthAtRest;
                final pageLeft = nav + (chats ? now.chats : 0);
                final pageRight = list
                    ? pageLeft + pageWidth
                    : width - (beside ? now.pane : 0);
                final paneLeft = width - now.pane;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (_chatsSeen)
                      Positioned(
                        key: const ValueKey('chats'),
                        left: nav,
                        top: 0,
                        bottom: 0,
                        width: chats ? now.chats : sizes.list,
                        child: chatsPane,
                      ),
                    Positioned(
                      key: const ValueKey('page'),
                      left: pageLeft,
                      top: 0,
                      bottom: 0,
                      width: math.max(0, pageRight - pageLeft),
                      child: page,
                    ),
                    if (list || chats)
                      Positioned(
                        key: const ValueKey('list-edge'),
                        left: (list ? pageRight : pageLeft) - 1,
                        top: 0,
                        bottom: 0,
                        width: 1,
                        child: edge,
                      ),
                    if (_leaving case final picture?)
                      Positioned(
                        key: const ValueKey('leaving'),
                        left: paneLeft,
                        top: 0,
                        bottom: 0,
                        width: picture.width / _leavingRatio,
                        child: LeavingSidePane(
                          picture: picture,
                          pixelRatio: _leavingRatio,
                          progress: _moving ? 0 : _moved.value,
                        ),
                      ),
                    if (paneShown)
                      Positioned(
                        key: const ValueKey('pane'),
                        left: paneLeft,
                        top: 0,
                        bottom: 0,
                        width: math.max(room.paneWidth, now.pane),
                        child: ground,
                      ),
                    if (toolsPane != null)
                      Positioned(
                        key: const ValueKey('tools'),
                        left: paneShown ? paneLeft : room!.paneLeft,
                        top: kWorkspaceHeaderHeight,
                        bottom: 0,
                        width: paneShown
                            ? math.max(room.paneWidth, now.pane)
                            : room.paneWidth,
                        child: toolsPane,
                      ),
                    Positioned.fromRect(
                      key: const ValueKey('docked'),
                      rect: beside && paneShown
                          ? Rect.fromLTRB(
                              paneLeft,
                              dock.top,
                              math.max(paneLeft + room.paneWidth, width),
                              dock.bottom,
                            )
                          : Rect.fromLTRB(
                              list ? pageRight : dock.left + nav,
                              dock.top,
                              dock.right,
                              dock.bottom,
                            ),
                      child: dockedPages,
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}
