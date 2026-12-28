import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/haptics.dart';
import '../../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../chat/widgets/message_scripts_prompt_sheet.dart';
import '../../erase/erase_everything.dart';
import '../app_settings_provider.dart';
import 'build_watermark_toggle.dart';
import 'settings_group_base.dart';
import 'settings_highlight.dart';

/// The behaviour half of the settings screen: what the app does, as opposed to
/// how it looks. Assembled by `appSettingsGroups` in `app_settings_groups.dart`.

// ── Chat ─────────────────────────────────────────────────────────────────────

class ChatGroup extends SettingsGroup {
  const ChatGroup({
    super.key,
    required super.settings,
    required super.highlightId,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MenuGroup(
      header: 'settings_group_chat'.tr(),
      headerIcon: Icons.chat_bubble_outline_rounded,
      items: [
        toggle(
          id: 'dialog_grouping',
          label: 'menu_dialog_grouping'.tr(),
          description: 'desc_dialog_grouping'.tr(),
          helpTerm: 'chat-session',
          value: settings.groupDialogs,
          onChanged: (v) =>
              notifierOf(ref).change((s) => s.copyWith(groupDialogs: v)),
        ),
        toggle(
          id: 'swipe_regeneration',
          label: 'menu_swipe_regeneration'.tr(),
          description: 'desc_swipe_regeneration'.tr(),
          helpTerm: 'swipes',
          value: !settings.disableSwipeRegeneration,
          onChanged: (v) => notifierOf(
            ref,
          ).change((s) => s.copyWith(disableSwipeRegeneration: !v)),
        ),
        toggle(
          id: 'stream_auto_scroll',
          label: 'menu_stream_auto_scroll'.tr(),
          description: 'desc_stream_auto_scroll'.tr(),
          value: !settings.disableStreamAutoScroll,
          onChanged: (v) => notifierOf(
            ref,
          ).change((s) => s.copyWith(disableStreamAutoScroll: !v)),
        ),
        toggle(
          id: 'confirm_message_delete',
          label: 'menu_confirm_message_delete'.tr(),
          description: 'desc_confirm_message_delete'.tr(),
          value: settings.confirmMessageDelete,
          onChanged: (v) =>
              notifierOf(ref).change((s) => s.copyWith(confirmMessageDelete: v)),
        ),
        toggle(
          id: 'delete_following_messages',
          label: 'menu_delete_following_messages'.tr(),
          description: 'desc_delete_following_messages'.tr(),
          value: settings.deleteFollowingMessages,
          onChanged: (v) => notifierOf(
            ref,
          ).change((s) => s.copyWith(deleteFollowingMessages: v)),
        ),
        toggle(
          id: 'allow_external_media',
          label: 'menu_allow_external_media'.tr(),
          description: 'desc_allow_external_media'.tr(),
          value: settings.allowExternalMedia,
          onChanged: (v) =>
              notifierOf(ref).change((s) => s.copyWith(allowExternalMedia: v)),
        ),
      ],
    );
  }
}

// ── Input & feedback ─────────────────────────────────────────────────────────

class InputGroup extends SettingsGroup {
  const InputGroup({
    super.key,
    required super.settings,
    required super.highlightId,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MenuGroup(
      header: 'settings_group_input'.tr(),
      headerIcon: Icons.touch_app_outlined,
      items: [
        if (Haptics.isConfigurable)
          toggle(
            id: 'haptic_feedback',
            label: 'menu_haptic_feedback'.tr(),
            description: 'desc_haptic_feedback'.tr(),
            value: settings.hapticFeedback,
            onChanged: (v) =>
                notifierOf(ref).change((s) => s.copyWith(hapticFeedback: v)),
          ),
        toggle(
          id: 'virtual_keyboard_send',
          label: 'menu_virtual_keyboard_send'.tr(),
          description: 'desc_virtual_keyboard_send'.tr(),
          value: settings.virtualKeyboardSend,
          onChanged: (v) =>
              notifierOf(ref).change((s) => s.copyWith(virtualKeyboardSend: v)),
        ),
        if (isWideViewport(context))
          toggle(
            id: 'enter_to_send',
            label: 'menu_enter_to_send'.tr(),
            description: 'desc_enter_to_send'.tr(),
            value: settings.enterToSend,
            onChanged: (v) =>
                notifierOf(ref).change((s) => s.copyWith(enterToSend: v)),
          ),
      ],
    );
  }
}

// ── Performance ──────────────────────────────────────────────────────────────

class PerformanceGroup extends SettingsGroup {
  const PerformanceGroup({
    super.key,
    required super.settings,
    required super.highlightId,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MenuGroup(
      header: 'settings_group_performance'.tr(),
      headerIcon: Icons.speed_rounded,
      items: [
        toggle(
          id: 'battery_saver_ui',
          label: 'menu_battery_saver_ui'.tr(),
          description: 'desc_battery_saver_ui'.tr(),
          value: settings.batterySaver,
          onChanged: (v) => notifierOf(
            ref,
          ).setBatterySaverMode(v ? BatterySaverMode.on : BatterySaverMode.off),
        ),
      ],
    );
  }
}

// ── Advanced ─────────────────────────────────────────────────────────────────

class AdvancedGroup extends SettingsGroup {
  final VoidCallback onReset;

  const AdvancedGroup({
    super.key,
    required super.settings,
    required super.highlightId,
    required this.onReset,
  });

  /// Turning scripts *on* is the dangerous direction, so it asks first; turning
  /// them off is taken as an explicit answer and silences the in-chat offer.
  Future<void> _setScripts(
    BuildContext context,
    WidgetRef ref,
    bool enabled,
  ) async {
    if (!enabled) {
      await markMessageScriptsChoiceMade(ref);
      await notifierOf(ref).change((s) => s.copyWith(allowMessageScripts: false));
      return;
    }
    final confirmed = await GlazeBottomSheet.show<bool>(
      context,
      title: 'message_scripts_warning_title'.tr(),
      bigInfo: BottomSheetBigInfo(
        icon: Icons.warning_amber_rounded,
        description: 'message_scripts_warning_desc'.tr(),
      ),
      items: [
        BottomSheetItem(
          label: 'message_scripts_enable_action'.tr(),
          icon: Icons.check_rounded,
          onTap: () => Navigator.of(context, rootNavigator: true).pop(true),
        ),
        BottomSheetItem(
          label: 'action_cancel'.tr(),
          icon: Icons.close_rounded,
          onTap: () => Navigator.of(context, rootNavigator: true).pop(false),
        ),
      ],
    );
    if (confirmed != true || !context.mounted) return;
    await markMessageScriptsChoiceMade(ref);
    await notifierOf(ref).change((s) => s.copyWith(allowMessageScripts: true));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MenuGroup(
      header: 'settings_group_advanced'.tr(),
      headerIcon: Icons.science_outlined,
      items: [
        toggle(
          id: 'allow_message_scripts',
          label: 'menu_allow_message_scripts'.tr(),
          description: 'desc_allow_message_scripts'.tr(),
          value: settings.allowMessageScripts,
          onChanged: (v) => _setScripts(context, ref, v),
        ),
        BuildWatermarkToggle(highlightId: highlightId),
        highlightIf(
          'reset_settings',
          highlightId,
          MenuItem(
            icon: Icons.restart_alt_rounded,
            label: 'settings_reset_title'.tr(),
            subtitle: 'settings_reset_hint'.tr(),
            onTap: onReset,
          ),
        ),
        highlightIf(
          'erase_everything',
          highlightId,
          MenuItem(
            icon: Icons.delete_forever_rounded,
            label: 'erase_title'.tr(),
            subtitle: 'erase_hint'.tr(),
            onTap: () => eraseEverything(context, ref),
          ),
        ),
      ],
    );
  }
}
