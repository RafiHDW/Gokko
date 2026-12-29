import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/state/active_selection_provider.dart';
import '../../../../features/presets/preset_list_provider.dart';
import '../../../theme/surface_colors.dart';
import '../../../widgets/content_width.dart';
import '../desktop_floating_provider.dart';
import '../desktop_right_sidebar.dart';
import 'docked_pages.dart';
import 'docked_place.dart';
import 'workspace_header.dart';

/// Everything beside the sidebar: the open page under its header, the chat's
/// tools, and the docked page that shares the room with them.
class WorkspaceMain extends ConsumerStatefulWidget {
  const WorkspaceMain({
    super.key,
    required this.location,
    required this.currentIndex,
    required this.rightWidth,
    required this.page,
  });

  final Uri location;
  final int? currentIndex;

  /// Width of the chat's tools; 0 without them.
  final double rightWidth;
  final Widget page;

  @override
  ConsumerState<WorkspaceMain> createState() => _WorkspaceMainState();
}

class _WorkspaceMainState extends ConsumerState<WorkspaceMain> {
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

    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final layout = DockLayout.of(place, width, hasPresets: hasPresets);
        final list = layout.mode == DockMode.list;
        final beside = layout.mode == DockMode.beside && docked != null;
        final pageWidth = list ? layout.listWidth : width;
        // The docked page covers the chat's tools, which make room for it.
        final rightWidth = beside ? layout.paneWidth : widget.rightWidth;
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
                  Padding(
                    padding: EdgeInsets.only(
                      right: beside ? layout.paneWidth : 0,
                    ),
                    child: WorkspaceHeader(
                      path: path,
                      currentIndex: widget.currentIndex,
                      reachesWindowEdge: !list && !beside,
                    ),
                  ),
                  Expanded(
                    child: Row(
                      children: [
                        Expanded(
                          key: const ValueKey('desktop-content'),
                          child: PaneContent(
                            maxWidth: settings ? 752 : null,
                            child: widget.page,
                          ),
                        ),
                        if (rightWidth > 0)
                          DesktopRightSidebar(width: rightWidth),
                      ],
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
            Positioned(
              left: switch (layout.mode) {
                DockMode.list => pageWidth,
                DockMode.beside => width - layout.paneWidth,
                DockMode.cover => 0,
              },
              right: 0,
              top: 0,
              bottom: 0,
              child: DockedPages(place: place, mode: layout.mode),
            ),
          ],
        );
      },
    );
  }
}
