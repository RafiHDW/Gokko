import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import '../../../../../shared/widgets/list_controls.dart';
import '../../../../../shared/widgets/menu_group.dart';
import 'memory_settings_draft.dart';

/// Where the picked memories go in the prompt.
class MemoryRetrievalSections {
  final MemorySettingsDraft draft;

  /// Called after any mutation of [draft] so the host can rebuild.
  final VoidCallback onChanged;

  const MemoryRetrievalSections({required this.draft, required this.onChanged});

  List<Widget> placementSections(BuildContext context) {
    return [
      MenuGroup(
        header: 'memory_placement'.tr(),
        helpTerm: 'memorybook-injection',
        items: [
          MenuSelectorItem(
            label: 'memory_placement'.tr(),
            description: 'memory_placement_desc'.tr(),
            currentValue: draft.injectionTarget == 'macro'
                ? 'memory_injection_macro'.tr()
                : 'memory_injection_hard_block'.tr(),
            onTap: () => _pickInjectionTarget(context),
          ),
        ],
      ),
    ];
  }

  void _pickInjectionTarget(BuildContext context) {
    showGlazePickerSheet(
      context,
      title: 'memory_placement'.tr(),
      items: [
        GlazePickerItem(
          label: 'memory_injection_hard_block'.tr(),
          isActive: draft.injectionTarget != 'macro',
          value: 'hard_block',
        ),
        GlazePickerItem(
          label: 'memory_injection_macro'.tr(),
          isActive: draft.injectionTarget == 'macro',
          value: 'macro',
        ),
      ],
      onSelect: (value) {
        draft.injectionTarget = value as String;
        onChanged();
      },
    );
  }
}
