import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../shared/widgets/glaze_tab_bar.dart';

/// The two halves of a session's memory, in display order.
enum MemoryTab { summary, books }

/// The strip that switches between them, the same in the Memory sheet and in
/// its settings.
class MemoryTabBar extends StatelessWidget {
  const MemoryTabBar({
    super.key,
    required this.active,
    required this.onChanged,
  });

  final MemoryTab active;
  final ValueChanged<MemoryTab> onChanged;

  @override
  Widget build(BuildContext context) => GlazeTabBar(
    style: GlazeTabBarStyle.underline,
    tabs: [
      GlazeTabItem(label: 'magic_summary'.tr(), icon: Icons.subject_rounded),
      GlazeTabItem(
        label: 'magic_memory_books'.tr(),
        icon: Icons.auto_stories_outlined,
      ),
    ],
    activeIndex: active.index,
    onChanged: (index) => onChanged(MemoryTab.values[index]),
  );
}
