import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/shell/desktop/workspace/docked_pages_provider.dart';
import '../../shared/shell/desktop/workspace/docked_place.dart';
import '../../shared/shell/desktop/workspace/side_nav_item.dart';
import '../../shared/theme/app_colors.dart';
import 'more_groups.dart';

/// More as the list column of the desktop layout: one line per page,
/// with the page that is open beside it marked.
class SettingsListPane extends ConsumerWidget {
  const SettingsListPane({
    super.key,
    required this.groups,
    required this.controller,
    this.footer,
  });

  final List<MoreGroup> groups;
  final ScrollController controller;
  final Widget? footer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(
      dockedPagesProvider.select((pages) {
        final page = dockedAt(pages, kSettingsPlace);
        return page == null ? null : dockedViewName(page.rootView);
      }),
    );
    return ListView(
      controller: controller,
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 20),
      children: [
        for (final group in groups) ...[
          if (group.title case final title?)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: context.cs.primary,
                ),
              ),
            ),
          for (final row in group.rows)
            SideNavItem(
              icon: row.icon,
              label: row.label,
              hint: row.showSummary ? row.subtitle : null,
              selected: row.view != null && row.view == open,
              onTap: row.onTap,
            ),
        ],
        ?footer,
      ],
    );
  }
}
