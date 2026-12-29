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
import 'docked_pages_provider.dart';
import 'chat_room.dart';
import 'chats_pane.dart';
import 'chat_tools_pane.dart';
import 'chat_tools_state.dart';
import 'docked_pages.dart';
import 'docked_place.dart';
import 'last_chat_provider.dart';
import 'page_area.dart';
import 'workspace_header.dart';
import 'workspace_sizes.dart';

/// Everything beside the sidebar: the list of chats, the open page under its
/// header, and next to it the chat's tools or the docked page.
class WorkspaceMain extends ConsumerStatefulWidget {
  const WorkspaceMain({
    super.key,
    required this.location,
    required this.currentIndex,
    required this.page,
  });

  final Uri location;
  final int? currentIndex;

  final Widget page;

  @override
  ConsumerState<WorkspaceMain> createState() => _WorkspaceMainState();
}

class _WorkspaceMainState extends ConsumerState<WorkspaceMain> {
  /// The chat that was open last, and is still what the chat's place holds
  /// while another tab is up.
  String? _chatId;

  /// Whether the chat list was needed yet. It then stays as it was left.
  bool _chatsSeen = false;

  /// Kept for [dispose], where `ref` can no longer be read.
  late final PageAreaNotifier _pageArea;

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
    final area = _pageArea;
    WidgetsBinding.instance.addPostFrameCallback((_) => area.publish(null));
    super.dispose();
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
    final path = widget.location.path;
    final place = dockPlaceOf(widget.location);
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

    final chatId = _chatIdOf(widget.location);
    final chats =
        (chatId != null || path == '/') && ref.watch(hasChatsProvider);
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
        final toolsShown = chatId != null && chatToolsShown(tools, width);
        final occupied = docked != null || placed;
        final room = chatId == null
            ? null
            : ChatRoom.of(
                width,
                sizes: sizes,
                shown: toolsShown || occupied,
                editor:
                    placed ||
                    docked != null &&
                        dockedViewName(docked.rootView) != 'chat-tool',
              );
        final mode = room != null && !room.over
            ? DockMode.beside
            : dockModeOf(place, items: items);
        final list = mode == DockMode.list;
        final chatsWidth = !chats ? 0.0 : room?.listWidth ?? sizes.list;
        final pageWidth = list
            ? sizes.list
            : room == null
            ? width - chatsWidth
            // The very first chat has no list to stand beside yet.
            : room.pageWidth + (chats ? 0 : room.listWidth);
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
        final settings = path.startsWith('/settings') || path == '/setup';
        final chatColumn = desktopChatColumn(
          pageWidth,
          windowWidth: windowWidth,
          chose: choseColumn,
        );
        return Stack(
          children: [
            if (_chatsSeen)
              Positioned(
                key: const ValueKey('chats'),
                left: 0,
                top: 0,
                bottom: 0,
                width: chats ? chatsWidth : sizes.list,
                child: Offstage(
                  offstage: !chats,
                  child: TickerMode(
                    enabled: chats,
                    child: ExcludeFocus(
                      excluding: !chats,
                      child: ChatsPane(
                        location: widget.location,
                        fullWidth: sizes.list,
                        strip: room?.strip ?? false,
                        onUnfold: () => _unfoldChats(width, sizes),
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              key: const ValueKey('page'),
              left: chatsWidth,
              top: 0,
              bottom: 0,
              width: pageWidth,
              child: Column(
                children: [
                  WorkspaceHeader(
                    path: path,
                    currentIndex: widget.currentIndex,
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
                  Expanded(
                    key: const ValueKey('desktop-content'),
                    child: PaneContent(
                      maxWidth: settings ? double.infinity : null,
                      child: widget.page,
                    ),
                  ),
                ],
              ),
            ),
            if (list || chats)
              Positioned(
                key: const ValueKey('list-edge'),
                left: (list ? pageWidth : chatsWidth) - 1,
                top: 0,
                bottom: 0,
                width: 1,
                child: ColoredBox(color: context.surfaces.quietHairlineBorder),
              ),
            // Above the tools, under the window's buttons.
            if (mode == DockMode.beside && (toolsShown || occupied))
              Positioned(
                key: const ValueKey('tools-top'),
                left: room!.paneLeft,
                top: 0,
                height: kWorkspaceHeaderHeight,
                width: room.paneWidth,
                child: SidePaneSurface(
                  color: occupied ? context.cs.surface : null,
                  child: usesCustomAppTitleBar
                      ? const DragToMoveArea(child: SizedBox.expand())
                      : const SizedBox.expand(),
                ),
              ),
            // Stays in the tree under an open tool, so it is as it was left.
            if (room != null && toolsShown)
              Positioned(
                key: const ValueKey('tools'),
                left: room.paneLeft,
                top: kWorkspaceHeaderHeight,
                bottom: 0,
                width: room.paneWidth,
                child: Offstage(
                  offstage: docked != null,
                  child: ChatToolsPane(charId: chatId),
                ),
              ),
            Positioned.fromRect(
              key: const ValueKey('docked'),
              rect: dock,
              child: DockedPages(place: place, mode: mode, items: items),
            ),
          ],
        );
      },
    );
  }
}
