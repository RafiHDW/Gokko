import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../../../../core/platform/desktop_window.dart';
import '../../../../features/character_list/character_colors.dart';
import '../../../../features/character_list/widgets/library_message.dart';
import '../../shell_header_provider.dart';
import '../desktop_floating_provider.dart';
import '../desktop_window_view.dart';
import 'docked_page_frame.dart';
import 'docked_place.dart';
import 'workspace_header.dart';

/// The docked pages: the open item beside a list, a tool beside the chat, or
/// an editor in the page's place. Every page that a desktop window used to
/// hold opens here instead.
///
/// Pages docked at other places stay mounted out of sight, so a half-written
/// form survives a look at another tab.
class DockedPages extends ConsumerWidget {
  const DockedPages({super.key, required this.place, required this.mode});

  final String place;
  final DockMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final windows = ref.watch(desktopWindowsProvider);
    final shown = dockedAt(windows, place);
    return IgnorePointer(
      ignoring: shown == null && place != kPresetsPlace,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (shown == null && place == kPresetsPlace && mode == DockMode.list)
            const _NothingOpen(),
          for (final window in windows)
            if (window.place != null)
              _OutOfSight(
                key: ValueKey(window.id),
                hidden: window.id != shown?.id,
                child: _DockedPage(window: window, mode: mode),
              ),
        ],
      ),
    );
  }
}

/// Beside the preset list while no preset is in use and none was opened.
class _NothingOpen extends StatelessWidget {
  const _NothingOpen();

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      if (usesCustomAppTitleBar)
        const Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: kWorkspaceHeaderHeight,
          child: DragToMoveArea(child: SizedBox.expand()),
        ),
      Positioned.fill(
        child: Material(
          type: MaterialType.transparency,
          child: LibraryMessage(
            icon: Icons.tune_rounded,
            title: 'desktop_pick_preset'.tr(),
            hint: 'desktop_pick_preset_hint'.tr(),
          ),
        ),
      ),
    ],
  );
}

/// Keeps [child] mounted but unpainted, still and out of the focus order.
class _OutOfSight extends StatelessWidget {
  const _OutOfSight({super.key, required this.hidden, required this.child});

  final bool hidden;
  final Widget child;

  @override
  Widget build(BuildContext context) => Offstage(
    offstage: hidden,
    child: TickerMode(
      enabled: !hidden,
      child: ExcludeFocus(excluding: hidden, child: child),
    ),
  );
}

class _DockedPage extends ConsumerWidget {
  const _DockedPage({required this.window, required this.mode});

  final DesktopWindow window;
  final DockMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = window.id;
    final depth = window.stack.length - 1;
    final viewId = window.activeView;
    final config = ref
        .watch(
          shellHeaderProvider.select(
            (e) => resolveShellHeader(e, dockedHeaderBranch(id, depth)),
          ),
        )
        ?.config;
    // The item open beside its list has nothing to go back to at its root.
    final back =
        config?.innerBack ??
        // The glossary steps through its own levels (see [GlossarySheet]).
        (_isGlossary(viewId) && (config?.showBack ?? false)
            ? config?.onBack
            : null) ??
        (mode == DockMode.list && !window.canGoBack
            ? null
            : () => ref.read(desktopWindowsProvider.notifier).stepBack(id));
    final page = DockedPageFrame(
      mode: mode,
      config: config ?? ShellHeaderConfig(title: desktopWindowTitle(viewId)),
      onBack: back,
      maxWidth: dockedPageMaxWidth(viewId),
      child: DesktopWindowScope(
        windowId: id,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Every level stays mounted: the page underneath keeps its place,
            // and an editor lives on under one of its parts.
            for (final (level, view) in window.stack.indexed)
              _OutOfSight(
                key: ValueKey('$level:$view'),
                hidden: level != depth,
                child: DetachedShellHost(
                  hasChrome: true,
                  headerBranch: dockedHeaderBranch(id, level),
                  child: desktopWindowContent(view),
                ),
              ),
          ],
        ),
      ),
    );
    final charId = Uri.parse(window.rootView).queryParameters['char'];
    // A chat's own tool is drawn in the chat's colours.
    return charId == null ? page : CharacterColors(charId: charId, child: page);
  }

  static bool _isGlossary(String viewId) =>
      desktopViewName(viewId) == 'glossary' ||
      Uri.parse(viewId).queryParameters['id'] == 'glossary';
}
