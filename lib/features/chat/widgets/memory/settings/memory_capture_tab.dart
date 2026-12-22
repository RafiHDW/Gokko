import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../../core/services/memory_prompt_presets.dart';
import '../../../../../shared/theme/app_colors.dart';
import '../../../../../shared/widgets/list_controls.dart';
import '../../../../../shared/widgets/menu_group.dart';
import '../../../../../shared/widgets/prompt_preset_list.dart';
import 'memory_automation.dart';
import 'memory_settings_draft.dart';

/// When memories are made and what prompt writes them. [build] is the part of
/// the form everyone reads; the rest goes under Advanced.
class MemoryCaptureSections {
  final MemorySettingsDraft draft;
  final List<MemoryPromptPreset> customPrompts;

  /// Called after any mutation of [draft] so the host can rebuild.
  final VoidCallback onChanged;

  final VoidCallback onViewPrompt;
  final VoidCallback onManagePrompts;

  const MemoryCaptureSections({
    required this.draft,
    required this.customPrompts,
    required this.onChanged,
    required this.onViewPrompt,
    required this.onManagePrompts,
  });

  /// What most people came for: on or off, where memories come from, how often
  /// and how they are picked.
  List<Widget> build(BuildContext context) {
    final automation = MemoryAutomation.of(draft);
    return [
      MenuGroup(
        items: [
          MenuSwitchItem(
            label: 'memory_use'.tr(),
            helpTerm: 'memorybook',
            description: 'memory_use_desc'.tr(),
            value: draft.enabled,
            onChanged: (v) {
              draft.enabled = v;
              onChanged();
            },
          ),
          MenuSelectorItem(
            key: const Key('memory_automation'),
            label: 'memory_automation'.tr(),
            helpTerm: 'memorybook-drafts',
            currentValue: automation.label,
            description: automation.description,
            onTap: () => _pickAutomation(context, automation),
          ),
          // "Delay until generation ends" used to sit here. It was saved and
          // synced and read by nothing: drafts are created from the
          // post-generation coordinator, always after the reply. The field
          // stays on the settings models so an existing value is not dropped.
          if (draft.autoCreate)
            MenuRangeItem(
              label: 'memory_how_often'.tr(),
              description: 'memory_how_often_desc'.tr(),
              value: draft.autoCreateInterval.toDouble(),
              min: 1,
              max: 200,
              divisions: 199,
              decimalPlaces: 0,
              editableValue: true,
              onChanged: (v) {
                draft.autoCreateInterval = v.round();
                onChanged();
              },
            ),
          MenuSelectorItem(
            key: const Key('memory_mode'),
            label: 'memory_mode'.tr(),
            helpTerm: 'memorybook-retrieval',
            currentValue: _modeLabel(draft.memoryMode),
            description: _modeDescription(draft.memoryMode),
            onTap: () => _pickMode(context),
          ),
        ],
      ),
    ];
  }

  /// The switches behind the choice above, and how much one draft covers.
  List<Widget> advancedSections(BuildContext context) {
    return [
      MenuGroup(
        header: 'memory_automation'.tr(),
        helpTerm: 'memorybook-drafts',
        items: [
          MenuSwitchItem(
            label: 'memory_books_auto_generate'.tr(),
            description: 'memory_books_auto_generate_desc'.tr(),
            value: draft.autoGenerate,
            onChanged: (v) {
              draft.autoGenerate = v;
              onChanged();
            },
          ),
          MenuSwitchItem(
            label: 'memory_books_auto_approve'.tr(),
            description: 'memory_books_auto_approve_desc'.tr(),
            value: draft.autoApprove,
            onChanged: (v) {
              draft.autoApprove = v;
              onChanged();
            },
          ),
          if (draft.autoCreate)
            MenuRangeItem(
              label: 'memory_books_auto_create_lag'.tr(),
              description: 'memory_books_auto_create_lag_help'.tr(),
              value: draft.autoCreateLagMessages.toDouble(),
              min: 0,
              max: 50,
              divisions: 50,
              decimalPlaces: 0,
              editableValue: true,
              onChanged: (v) {
                draft.autoCreateLagMessages = v.round();
                onChanged();
              },
            ),
          MenuRangeItem(
            label: 'memory_books_batch_size'.tr(),
            description: 'memory_books_batch_size_desc'.tr(),
            value: draft.batchSize.toDouble(),
            min: 1,
            max: 50,
            divisions: 49,
            decimalPlaces: 0,
            editableValue: true,
            onChanged: (v) {
              draft.batchSize = v.round();
              onChanged();
            },
          ),
        ],
      ),
    ];
  }

  /// Which prompt writes a memory.
  List<Widget> promptSections(BuildContext context) {
    return [
      MenuGroup(
        header: 'memory_prompt_section'.tr(),
        helpTerm: 'memorybook-drafts',
        items: [
          MenuSelectorItem(
            label: 'memory_prompt_choose'.tr(),
            currentValue: MemoryPromptPresets.label(
              draft.promptPreset,
              customPrompts,
            ),
            onTap: () => _pickPrompt(context),
          ),
          MenuItem(
            key: const Key('memory_view_current_prompt'),
            icon: Icons.visibility_outlined,
            label: 'memory_prompt_view_current'.tr(),
            onTap: onViewPrompt,
          ),
          MenuItem(
            icon: Icons.tune_rounded,
            label: 'memory_prompt_manage'.tr(),
            trailing: Icon(
              Icons.chevron_right,
              size: 22,
              color: context.cs.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            onTap: onManagePrompts,
          ),
        ],
      ),
    ];
  }

  // ── Pickers ──────────────────────────────────────────────────────

  static String _modeLabel(String mode) => switch (mode) {
    'legacy' => 'memory_mode_legacy'.tr(),
    'balanced' => 'memory_mode_balanced'.tr(),
    _ => 'memory_mode_fast'.tr(),
  };

  static String _modeDescription(String mode) => switch (mode) {
    'legacy' => 'memory_mode_legacy_desc'.tr(),
    'balanced' => 'memory_mode_balanced_desc'.tr(),
    _ => 'memory_mode_fast_desc'.tr(),
  };

  void _pickAutomation(BuildContext context, MemoryAutomation current) {
    showGlazePickerSheet(
      context,
      title: 'memory_automation'.tr(),
      items: [
        for (final choice in MemoryAutomation.choices)
          GlazePickerItem(
            label: choice.label,
            hint: choice.description,
            isActive: choice == current,
            value: choice,
          ),
      ],
      onSelect: (value) {
        (value as MemoryAutomation).applyTo(draft);
        onChanged();
      },
    );
  }

  void _pickMode(BuildContext context) {
    showGlazePickerSheet(
      context,
      title: 'memory_mode'.tr(),
      items: [
        for (final mode in const ['fast', 'balanced', 'legacy'])
          GlazePickerItem(
            label: _modeLabel(mode),
            hint: _modeDescription(mode),
            isActive: draft.memoryMode == mode,
            value: mode,
          ),
      ],
      onSelect: (value) {
        draft.memoryMode = value as String;
        onChanged();
      },
    );
  }

  void _pickPrompt(BuildContext context) {
    showPromptPresetPicker(
      context,
      title: 'memory_prompt_choose'.tr(),
      builtIn: MemoryPromptPresets.builtIn,
      custom: customPrompts,
      activeKey: draft.promptPreset,
      onPick: (preset) {
        draft.promptPreset = preset.key;
        onChanged();
      },
    );
  }
}
