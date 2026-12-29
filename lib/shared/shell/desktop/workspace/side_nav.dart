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
import 'side_nav_item.dart';
import 'side_nav_recents.dart';
import 'side_nav_state.dart';
import 'workspace_header.dart' show kWorkspaceHeaderHeight;

/// The desktop sidebar: the app's tabs, the latest chats and Settings, over the
/// full height of the window.
class DesktopSideNav extends ConsumerWidget {
  const DesktopSideNav({
    super.key,
    required this.location,
    required this.currentIndex,
    required this.windowWidth,
    required this.collapsed,
    required this.onSearch,
  });

  final Uri location;
  final int? currentIndex;
  final double windowWidth;
  final bool collapsed;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(visibleNavItemsProvider);
    // The open chat is marked in the list below; Chats only shows it leads there.
    final inChat = location.path.startsWith('/chat/');
    final syncFailed = ref.watch(syncLastErrorProvider) != null;
    final width = sideNavWidth(windowWidth, collapsed: collapsed);

    void select(int index) => handleNavTabTap(
      ref,
      index: index,
      currentIndex: currentIndex,
      onTap: (index) =>
          goShellBranch(context, ref, index, fallbackLocation: navRoot(index)),
    );

    final tabs = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SideNavItem(
          icon: Icons.search_rounded,
          label: MaterialLocalizations.of(context).searchFieldLabel,
          hint: isDesktopAppWindow ? 'Ctrl+K' : null,
          collapsed: collapsed,
          onTap: onSearch,
        ),
        for (final item in items)
          if (item.branch != kSettingsBranchIndex)
            SideNavItem(
              key: ValueKey(item.branch),
              icon: item.branch == currentIndex ? item.selectedIcon : item.icon,
              label: item.labelKey.tr(),
              selected: item.branch == currentIndex && !inChat,
              holdsSelection: item.branch == currentIndex && inChat,
              collapsed: collapsed,
              onTap: () => select(item.branch),
            ),
      ],
    );

    return DesktopSidebarSurface(
      width: width,
      edge: SidebarEdge.left,
      topHighlight: false,
      animate: !MediaQuery.disableAnimationsOf(context),
      // Laid out at its final width throughout, so folding only clips it.
      child: OverflowBox(
        alignment: AlignmentDirectional.topStart,
        minWidth: width,
        maxWidth: width,
        child: SafeArea(
          right: false,
          child: LayoutBuilder(
            builder: (context, box) => Column(
              children: [
                _SideNavHeader(
                  collapsed: collapsed,
                  onToggle: () => ref
                      .read(sideNavStateProvider.notifier)
                      .toggle(windowWidth),
                ),
                // Only a short window with very large text needs the scroll.
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: box.maxHeight * .6),
                  child: SingleChildScrollView(primary: false, child: tabs),
                ),
                Expanded(
                  child: SideNavRecents(
                    location: location,
                    collapsed: collapsed,
                  ),
                ),
                SideNavItem(
                  icon: syncFailed
                      ? Icons.sync_problem_rounded
                      : currentIndex == kSettingsBranchIndex
                      ? Icons.settings
                      : Icons.settings_outlined,
                  label: 'title_settings'.tr(),
                  selected: currentIndex == kSettingsBranchIndex,
                  collapsed: collapsed,
                  onTap: () => select(kSettingsBranchIndex),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The app's name and the button that folds the sidebar. On Windows the empty
/// part moves the window.
class _SideNavHeader extends StatelessWidget {
  const _SideNavHeader({required this.collapsed, required this.onToggle});

  final bool collapsed;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final toggle = IconButton(
      tooltip:
          (collapsed ? 'desktop_sidebar_expand' : 'desktop_sidebar_collapse')
              .tr(),
      color: context.cs.onSurface,
      onPressed: onToggle,
      icon: Icon(
        collapsed ? Icons.menu_rounded : Icons.chevron_left_rounded,
        size: 22,
      ),
    );
    return SizedBox(
      height: kWorkspaceHeaderHeight,
      child: Stack(
        children: [
          if (usesCustomAppTitleBar)
            const Positioned.fill(
              child: DragToMoveArea(child: SizedBox.expand()),
            ),
          if (collapsed)
            Center(child: toggle)
          else
            Positioned.fill(
              left: 20,
              right: 8,
              child: Row(
                children: [
                  const IgnorePointer(child: ShellBrandMark()),
                  const SizedBox(width: 12),
                  Expanded(
                    child: IgnorePointer(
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
                  ),
                  toggle,
                ],
              ),
            ),
        ],
      ),
    );
  }
}
