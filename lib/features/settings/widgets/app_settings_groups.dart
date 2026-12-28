import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_languages.dart';
import '../../../core/platform/battery_limit.dart';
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
            value: appLanguages[settings.language],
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
        if (ref.watch(batteryLimitProvider).exists)
          highlightIf('keep_writing', highlightId, const _KeepWritingRow()),
      ],
    );
  }
}

/// Shows whether Android lets a reply finish while the phone is locked. The
/// setting itself is Android's, so tapping opens Android's own popup or list.
class _KeepWritingRow extends ConsumerWidget {
  const _KeepWritingRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final limit = ref.watch(batteryLimitProvider);
    final lifted = ref.watch(batteryLimitLiftedProvider).value;
    return MenuItem(
      icon: Icons.screen_lock_portrait_outlined,
      label: 'menu_keep_writing'.tr(),
      subtitle: 'desc_keep_writing'.tr(),
      value: lifted == null ? null : (lifted ? 'on' : 'off').tr(),
      onTap: lifted ?? false ? limit.openSettings : limit.askToLift,
    );
  }
}
