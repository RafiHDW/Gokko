import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/platform/desktop_window.dart';
import '../../../features/cloud_sync/sync_provider.dart';
import '../../theme/surface_colors.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/nav_tab_button.dart';
import '../shell_header_pills.dart';
import '../shell_header_provider.dart';
import '../shell_navigation_provider.dart';
import '../title_bar_header.dart';
import 'desktop_floating_provider.dart';

class DesktopNavigationBar extends ConsumerWidget {
  const DesktopNavigationBar({
    super.key,
    required this.location,
    required this.currentIndex,
    required this.onSearch,
  });

  final String location;
  final int? currentIndex;
  final VoidCallback onSearch;

  static const _radius = BorderRadius.all(Radius.circular(999));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(visibleNavItemsProvider);
    final branch = titleBarHeaderBranchForLocation(location);
    final isRoot = kNavTabItems.any((item) => item.location == location);
    final config = ref.watch(
      shellHeaderProvider.select(
        (entries) => resolveShellHeader(entries, branch)?.config,
      ),
    );
    // Everywhere else the page draws its own arrow, and one way back is enough.
    // The app's own title bar carries the title without it.
    final back = usesCustomAppTitleBar && (config?.showBack == true || !isRoot);
    final backLabel = MaterialLocalizations.of(context).backButtonTooltip;

    void selectTab(int index) => handleNavTabTap(
      ref,
      index: index,
      currentIndex: currentIndex,
      onTap: (index) =>
          goShellBranch(context, ref, index, fallbackLocation: navRoot(index)),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final labelScale = MediaQuery.textScalerOf(context).scale(13) / 13;
        final showLabels = constraints.maxWidth >= 960 * labelScale;
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              GlassSurface(
                style: GlassSurfaceStyle.pill,
                borderRadius: _radius,
                onTap: back ? () => _goBack(context, config) : null,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 40),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (back)
                          const Icon(Icons.arrow_back_rounded, size: 18)
                        else
                          const ShellBrandMark(),
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 150),
                          child: Text(
                            back ? backLabel : 'Gokko',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  reverse: true,
                  child: GlassSurface(
                    style: GlassSurfaceStyle.pill,
                    borderRadius: _radius,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 40),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final item in items)
                              NavTabButton(
                                key: ValueKey(item.branch),
                                item: item,
                                isActive: item.branch == currentIndex,
                                horizontal: true,
                                showLabel: showLabels,
                                padding: EdgeInsets.zero,
                                onTap: () => selectTab(item.branch),
                              ),
                            const _ZoneDivider(),
                            Tooltip(
                              message: MaterialLocalizations.of(
                                context,
                              ).searchFieldLabel,
                              child: TextButton.icon(
                                onPressed: onSearch,
                                icon: const Icon(
                                  Icons.search_rounded,
                                  size: 18,
                                ),
                                label: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 64,
                                  ),
                                  child: const Text(
                                    'Ctrl+K',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ),
                            const _ZoneDivider(),
                            IconButton(
                              tooltip: 'menu_cloud_sync'.tr(),
                              onPressed: () =>
                                  goOrFloat(context, 'sync', route: '/sync'),
                              icon: ref.watch(syncLastErrorProvider) == null
                                  ? const Icon(Icons.sync_rounded, size: 19)
                                  : Icon(
                                      Icons.sync_problem_rounded,
                                      size: 19,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.error,
                                    ),
                            ),
                            IconButton(
                              tooltip: 'menu_app_settings'.tr(),
                              onPressed: () => goOrFloat(
                                context,
                                'settings',
                                route: '/settings/app',
                              ),
                              icon: const Icon(Icons.tune_rounded, size: 19),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _goBack(BuildContext context, ShellHeaderConfig? config) {
    final onBack = config?.showBack == true ? config?.onBack : null;
    if (onBack != null) {
      onBack();
    } else if (context.canPop()) {
      context.pop();
    } else {
      context.go(currentIndex == null ? '/' : navRoot(currentIndex!));
    }
  }
}

class _ZoneDivider extends StatelessWidget {
  const _ZoneDivider();

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 18,
    child: VerticalDivider(
      width: 9,
      thickness: 1,
      color: context.surfaces.hairlineBorder,
    ),
  );
}
