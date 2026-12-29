import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../../../../core/platform/desktop_window.dart';
import '../../../../features/cloud_sync/sync_provider.dart';
import '../../../theme/app_colors.dart';
import '../../../widgets/nav_tab_button.dart';
import '../../nav_retap_provider.dart';
import '../../shell_header_pills.dart';
import '../../shell_navigation_provider.dart';
import '../desktop_sidebar_surface.dart';
import 'last_chat_provider.dart';
import 'side_nav_item.dart';
import 'side_nav_state.dart';
import 'workspace_header.dart' show kWorkspaceHeaderHeight;

/// The desktop sidebar: the app's tabs, and Settings at its foot, over the full
/// height of the window.
class DesktopSideNav extends ConsumerWidget {
  const DesktopSideNav({
    super.key,
    required this.location,
    required this.currentIndex,
    required this.windowWidth,
    required this.collapsed,
    required this.fold,
    required this.onSearch,
  });

  final Uri location;
  final int? currentIndex;
  final double windowWidth;
  final bool collapsed;

  /// 0 with labels, 1 as a rail of icons, and between them while it folds.
  final Animation<double> fold;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(visibleNavItemsProvider);
    final syncFailed = ref.watch(syncLastErrorProvider) != null;
    final openWidth = sideNavWidth(windowWidth, collapsed: false);

    void select(int index) => handleNavTabTap(
      ref,
      index: index,
      currentIndex: currentIndex,
      onTap: (index) {
        if (index != kDialogsBranchIndex) {
          goShellBranch(context, ref, index, fallbackLocation: navRoot(index));
        } else if (!location.path.startsWith('/chat/')) {
          unawaited(openLastChat(context, ref));
        }
      },
    );

    Widget item({
      Key? key,
      required IconData icon,
      required String label,
      required double fold,
      required VoidCallback onTap,
      bool selected = false,
      String? hint,
    }) => SideNavItem(
      key: key,
      icon: icon,
      label: label,
      hint: hint,
      selected: selected,
      fold: fold,
      openWidth: openWidth,
      onTap: onTap,
    );

    return AnimatedBuilder(
      animation: fold,
      builder: (context, _) {
        final t = fold.value;
        return DesktopSidebarSurface(
          width: lerpDouble(openWidth, kSideNavRailWidth, t)!,
          child: SafeArea(
            right: false,
            child: Column(
              children: [
                _SideNavHeader(
                  collapsed: collapsed,
                  fold: t,
                  openWidth: openWidth,
                  onToggle: () => ref
                      .read(sideNavStateProvider.notifier)
                      .toggle(windowWidth),
                ),
                // Only a short window with very large text needs the scroll.
                Expanded(
                  child: SingleChildScrollView(
                    primary: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        item(
                          icon: Icons.search_rounded,
                          label: MaterialLocalizations.of(
                            context,
                          ).searchFieldLabel,
                          hint: isDesktopAppWindow ? 'Ctrl+K' : null,
                          fold: t,
                          onTap: onSearch,
                        ),
                        for (final tab in items)
                          if (tab.branch != kSettingsBranchIndex)
                            item(
                              key: ValueKey(tab.branch),
                              icon: tab.branch == currentIndex
                                  ? tab.selectedIcon
                                  : tab.icon,
                              label: tab.labelKey.tr(),
                              selected: tab.branch == currentIndex,
                              fold: t,
                              onTap: () => select(tab.branch),
                            ),
                      ],
                    ),
                  ),
                ),
                item(
                  icon: syncFailed
                      ? Icons.sync_problem_rounded
                      : currentIndex == kSettingsBranchIndex
                      ? Icons.settings
                      : Icons.settings_outlined,
                  label: 'title_settings'.tr(),
                  selected: currentIndex == kSettingsBranchIndex,
                  fold: t,
                  onTap: () => select(kSettingsBranchIndex),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The app's name and the button that folds the sidebar. On Windows the empty
/// part moves the window.
class _SideNavHeader extends StatelessWidget {
  const _SideNavHeader({
    required this.collapsed,
    required this.fold,
    required this.openWidth,
    required this.onToggle,
  });

  final bool collapsed;
  final double fold;
  final double openWidth;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final name = 1 - const Interval(0, .4).transform(fold);
    return SizedBox(
      height: kWorkspaceHeaderHeight,
      child: Stack(
        children: [
          if (usesCustomAppTitleBar)
            const Positioned.fill(
              child: DragToMoveArea(child: SizedBox.expand()),
            ),
          if (name > 0)
            Positioned(
              left: 20,
              top: 0,
              bottom: 0,
              // Up to the button, which is at most 48 wide.
              width: openWidth - 20 - 8 - 48,
              child: IgnorePointer(
                child: Opacity(
                  opacity: name,
                  child: Row(
                    children: [
                      const ShellBrandMark(),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Gokko',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            color: context.cs.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          // From the end of the row to the middle of the rail.
          Positioned.fill(
            right: 8 * (1 - fold),
            child: Align(
              alignment: Alignment(1 - fold, 0),
              child: IconButton(
                tooltip:
                    (collapsed
                            ? 'desktop_sidebar_expand'
                            : 'desktop_sidebar_collapse')
                        .tr(),
                color: context.cs.onSurface,
                onPressed: onToggle,
                icon: _FoldIcon(fold: fold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The arrow turning into the menu mark while the sidebar folds.
class _FoldIcon extends StatelessWidget {
  const _FoldIcon({required this.fold});

  final double fold;

  @override
  Widget build(BuildContext context) {
    Widget part(IconData icon, double shown) => Opacity(
      opacity: shown,
      child: Transform.scale(
        scale: .5 + .5 * shown,
        child: Icon(icon, size: 22),
      ),
    );
    return Stack(
      alignment: Alignment.center,
      children: [
        if (fold < 1) part(Icons.chevron_left_rounded, 1 - fold),
        if (fold > 0) part(Icons.menu_rounded, fold),
      ],
    );
  }
}
