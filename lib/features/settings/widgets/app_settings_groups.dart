import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/system_settings.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/menu_group.dart';
import '../app_settings_provider.dart';
import 'app_settings_behavior_groups.dart';
import 'settings_group_base.dart';
import 'settings_content.dart';
import 'settings_highlight.dart';
import 'settings_pickers.dart';

/// The settings screen's content, in reading order.
///
/// [highlightId] names the row a search hit deep-linked to, if any.
List<SettingsSection> appSettingsGroups({
  required AppSettings settings,
  required VoidCallback onReset,
  String? highlightId,
}) => [
  (
    label: 'settings_group_chat'.tr(),
    icon: Icons.forum_outlined,
    child: ChatGroup(settings: settings, highlightId: highlightId),
  ),
  (
    label: 'settings_group_input'.tr(),
    icon: Icons.keyboard_outlined,
    child: InputGroup(settings: settings, highlightId: highlightId),
  ),
  (
    label: 'settings_group_performance'.tr(),
    icon: Icons.speed_rounded,
    child: PerformanceGroup(settings: settings, highlightId: highlightId),
  ),
  (
    label: 'settings_group_general'.tr(),
    icon: Icons.tune_rounded,
    child: _GeneralGroup(settings: settings, highlightId: highlightId),
  ),
  (
    label: 'settings_group_advanced'.tr(),
    icon: Icons.science_outlined,
    child: AdvancedGroup(
      settings: settings,
      highlightId: highlightId,
      onReset: onReset,
    ),
  ),
];

// ── General ──────────────────────────────────────────────────────────────────

class _GeneralGroup extends SettingsGroup {
  const _GeneralGroup({required super.settings, required super.highlightId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MenuGroup(
      header: 'settings_group_general'.tr(),
      headerIcon: Icons.tune_rounded,
      items: [
        highlightIf(
          'language',
          highlightId,
          MenuItem(
            icon: Icons.language_outlined,
            label: 'menu_language'.tr(),
            value: settings.language == 'en' ? 'English' : 'Русский',
            onTap: () => showLanguagePicker(context, ref, settings),
          ),
        ),
        // Hidden where no host implements the channel: the row would otherwise
        // be a tap that does nothing at all.
        if (SystemSettings.canOpenNotificationSettings)
          highlightIf(
            'notifications',
            highlightId,
            MenuItem(
              icon: Icons.notifications_none_outlined,
              label: 'menu_notifications'.tr(),
              trailing: Icon(
                Icons.open_in_new_rounded,
                size: 18,
                color: context.cs.onSurfaceVariant,
              ),
              onTap: SystemSettings.openNotificationSettings,
            ),
          ),
      ],
    );
  }
}
