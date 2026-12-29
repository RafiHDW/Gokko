import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/state/active_selection_provider.dart';
import '../../../../features/chat/widgets/chat_column_width.dart';
import '../../../../features/presets/preset_list_provider.dart';
import '../../../theme/surface_colors.dart';
import '../../../widgets/content_width.dart';
import '../desktop_floating_provider.dart';
import 'chat_room.dart';
import 'chat_tools_pane.dart';
import 'chat_tools_state.dart';
import 'docked_pages.dart';
import 'docked_place.dart';
import 'workspace_header.dart';

/// Everything beside the sidebar: the open page under its header, and next to
/// it the chat's tools or the docked page.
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

  static String? _chatIdOf(Uri location) {
    final segments = location.pathSegments;
    return segments.length > 1 && segments.first == 'chat' ? segments[1] : null;
  }

  @override
  void initState() {
    super.initState();
    _chatId = _chatIdOf(widget.location);
  }

  @override
  void didUpdateWidget(WorkspaceMain old) {
    super.didUpdateWidget(old);
    // A character's page is gone once it is left, and what was docked over it
    // could never be reached again.
    final left = dockPlaceOf(old.location);
    if (left.startsWith('/character/') &&
        left != dockPlaceOf(widget.location)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref
            .read(desktopWindowsProvider.notifier)
            .closeWhere((window) => window.place == left);
      });
    }
    final chatId = _chatIdOf(widget.location);
    if (chatId == null || chatId == _chatId) return;
    // Another chat starts from its list of tools: the open one was about the
    // chat that was left.
    if (_chatId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final open = ref.read(dockedPageProvider(kChatPlace));
        if (open == null) return;
        ref.read(desktopWindowsProvider.notifier).requestClose(open.id);
      });
    }
    _chatId = chatId;
  }

  void _setChatTools(bool shown, double width) {
    ref.read(chatToolsStateProvider.notifier).show(shown, width: width);
    final open = ref.read(dockedPageProvider(kChatPlace));
    if (!shown && open != null) {
      ref.read(desktopWindowsProvider.notifier).requestClose(open.id);
    }
  }

  /// A list never stands beside an empty page: it opens on Gokko Settings, or
  /// on the preset in use.
  void _openDefault(String place, String? activePreset) {
    final view = switch (place) {
      kSettingsPlace => 'settings',
      kPresetsPlace when activePreset != null => presetEditorView(activePreset),
      _ => null,
    };
    if (view == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || dockPlaceOf(widget.location) != place) return;
      if (ref.read(dockedPageProvider(place)) != null) return;
      ref.read(desktopWindowsProvider.notifier).dock(view, place);
    });
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.location.path;
    final place = dockPlaceOf(widget.location);
    final docked = ref.watch(dockedPageProvider(place));
    String? activePreset;
    var hasPresets = false;
    if (place == kPresetsPlace) {
      final presets = ref.watch(presetListProvider).value ?? const [];
      final activeId = ref.watch(activePresetIdProvider);
      hasPresets = presets.isNotEmpty;
      if (presets.any((p) => p.id == activeId)) activePreset = activeId;
    }
    if (docked == null) _openDefault(place, activePreset);

    final chatId = _chatIdOf(widget.location);
    final tools = ref.watch(chatToolsStateProvider);
    final chatColumn = ref.watch(desktopChatColumnProvider);

    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final toolsShown = chatId != null && chatToolsShown(tools, width);
        final room = chatId == null
            ? null
            : ChatRoom.of(
                width,
                columnWidth: chatColumn,
                shown: toolsShown || docked != null,
                editor:
                    docked != null &&
                    desktopViewName(docked.rootView) != 'chat-tool',
              );
        final layout = DockLayout.of(place, width, hasPresets: hasPresets);
        final mode = room != null && !room.over ? DockMode.beside : layout.mode;
        final list = mode == DockMode.list;
        final pageWidth = room?.pageWidth ?? (list ? layout.listWidth : width);
        final settings = path.startsWith('/settings') || path == '/setup';
        return Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: pageWidth,
              child: Column(
                children: [
                  WorkspaceHeader(
                    path: path,
                    currentIndex: widget.currentIndex,
                    reachesWindowEdge: pageWidth == width,
                    contentWidth: room?.columnWidth,
                    trailing: room == null
                        ? null
                        : ChatToolsButton(
                            shown: toolsShown || docked != null,
                            onTap: () => _setChatTools(
                              !(toolsShown || docked != null),
                              width,
                            ),
                          ),
                  ),
                  Expanded(
                    key: const ValueKey('desktop-content'),
                    child: PaneContent(
                      maxWidth: settings ? 752 : null,
                      child: widget.page,
                    ),
                  ),
                ],
              ),
            ),
            if (list)
              Positioned(
                left: pageWidth - 1,
                top: 0,
                bottom: 0,
                width: 1,
                child: ColoredBox(color: context.surfaces.quietHairlineBorder),
              ),
            // Stays in the tree under an open tool, so it is as it was left.
            if (room != null && toolsShown)
              Positioned(
                left: room.paneLeft,
                top: kWorkspaceHeaderHeight,
                bottom: 0,
                width: room.paneWidth,
                child: Offstage(
                  offstage: docked != null,
                  child: ChatToolsPane(charId: chatId),
                ),
              ),
            Positioned(
              key: const ValueKey('docked'),
              left: switch (mode) {
                DockMode.list => pageWidth,
                DockMode.beside => room!.paneLeft,
                DockMode.cover => 0,
              },
              // Beside the chat it starts under the header, clear of the
              // window's buttons.
              top: mode == DockMode.beside ? kWorkspaceHeaderHeight : 0,
              bottom: 0,
              width: switch (mode) {
                DockMode.list => width - pageWidth,
                DockMode.beside => room!.paneWidth,
                DockMode.cover => width,
              },
              child: DockedPages(place: place, mode: mode),
            ),
          ],
        );
      },
    );
  }
}
