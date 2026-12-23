import '../../settings/chat_text_screen.dart';
import '../../settings/theme_library.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../core/platform/battery_limit.dart';
import '../../../core/platform/haptics.dart';
import '../../../core/platform/system_settings.dart';
import '../../../shared/shell/desktop/desktop_floating_provider.dart';
import 'menu_search_entry.dart';

/// Every row the App Settings search can find, in settings order.
///
/// Rebuilt on each query so labels follow the active locale. Keep it in sync
/// with the settings groups in `features/settings/widgets/app_settings_groups.dart`:
/// an entry pointing at a row that no longer exists is worse than no entry at all.
List<MenuSearchEntry> buildSettingsSearchIndex() {
  final settings = ['section_settings'.tr()];
  final application = ['tab_more'.tr(), 'more_app'.tr()];

  /// A row that lives on the settings screen. [id] is its highlight id: the
  /// settings screen flashes it in place, the More tab deep-links to it.
  MenuSearchEntry row(
    String id,
    String labelKey,
    String? descKey,
    IconData icon,
    List<String> keywords, {
    String? groupKey,
  }) => MenuSearchEntry(
    title: labelKey.tr(),
    description: descKey?.tr(),
    breadcrumb: groupKey == null ? settings : [...settings, groupKey.tr()],
    icon: icon,
    keywords: keywords,
    settingId: id,
    open: (context) => goOrFloat(
      context,
      Uri(path: 'settings', queryParameters: {'highlight': id}).toString(),
      route: Uri(
        path: '/settings/app',
        queryParameters: {'highlight': id},
      ).toString(),
      push: true,
    ),
  );

  /// A row that lives on the Appearance page.
  MenuSearchEntry appearance(
    String labelKey,
    IconData icon,
    List<String> keywords, {
    String? descKey,
  }) => MenuSearchEntry(
    title: labelKey.tr(),
    description: descKey?.tr(),
    breadcrumb: [...application, 'section_appearance'.tr()],
    icon: icon,
    keywords: keywords,
    open: (context) => goOrFloat(context, 'theme-settings', push: true),
  );

  return [
    // ── Appearance ──────────────────────────────────────────────────────────
    MenuSearchEntry(
      title: 'section_appearance'.tr(),
      breadcrumb: application,
      icon: Icons.palette_outlined,
      keywords: const ['look', 'theme', 'вид', 'тема', 'оформление'],
      open: (context) => goOrFloat(context, 'theme-settings', push: true),
    ),
    appearance('theme_title', Icons.brightness_6_outlined, const [
      'dark',
      'light',
      'system',
      'theme',
      'тёмная',
      'светлая',
      'системная',
      'тема',
    ]),
    MenuSearchEntry(
      title: 'theme_tab_my'.tr(),
      breadcrumb: [...application, 'section_appearance'.tr()],
      icon: Icons.folder_open_outlined,
      keywords: const ['import theme', 'themes', 'темы', 'импорт'],
      open: openThemeLibrary,
    ),
    appearance('theme_accent_color', Icons.palette_outlined, const [
      'accent',
      'theme',
      'colors',
      'appearance',
      'тема',
      'цвета',
      'акцент',
      'внешний вид',
    ]),
    MenuSearchEntry(
      title: 'chat_text_title'.tr(),
      description: 'chat_text_desc'.tr(),
      breadcrumb: [...application, 'section_appearance'.tr()],
      icon: Icons.text_fields_rounded,
      keywords: const [
        'font',
        'size',
        'italic',
        'bold',
        'dialogue',
        'шрифт',
        'размер',
        'курсив',
        'диалог',
      ],
      open: openChatText,
    ),
    appearance('menu_chat_layout', Icons.view_agenda_outlined, const [
      'bubble',
      'layout',
      'пузыри',
      'вид',
      'макет',
    ], descKey: 'desc_chat_layout'),
    // ── Chat ────────────────────────────────────────────────────────────────
    row(
      'dialog_grouping',
      'menu_dialog_grouping',
      'desc_dialog_grouping',
      Icons.forum_outlined,
      const ['chats', 'grouping', 'чаты', 'группировка'],
      groupKey: 'settings_group_chat',
    ),
    row(
      'swipe_regeneration',
      'menu_swipe_regeneration',
      'desc_swipe_regeneration',
      Icons.swipe_outlined,
      const ['swipe', 'regenerate', 'свайп', 'регенерация'],
      groupKey: 'settings_group_chat',
    ),
    row(
      'stream_auto_scroll',
      'menu_stream_auto_scroll',
      'desc_stream_auto_scroll',
      Icons.vertical_align_bottom_rounded,
      const [
        'scroll',
        'autoscroll',
        'streaming',
        'прокрутка',
        'автопрокрутка',
        'стриминг',
      ],
      groupKey: 'settings_group_chat',
    ),
    row(
      'confirm_message_delete',
      'menu_confirm_message_delete',
      'desc_confirm_message_delete',
      Icons.delete_outline_rounded,
      const ['delete', 'confirm', 'удаление', 'подтверждение'],
      groupKey: 'settings_group_chat',
    ),
    row(
      'delete_following_messages',
      'menu_delete_following_messages',
      'desc_delete_following_messages',
      Icons.delete_sweep_outlined,
      const ['delete', 'after', 'following', 'удаление', 'следующие'],
      groupKey: 'settings_group_chat',
    ),
    row(
      'allow_external_media',
      'menu_allow_external_media',
      'desc_allow_external_media',
      Icons.public_rounded,
      const [
        'media',
        'images',
        'fonts',
        'network',
        'медиа',
        'картинки',
        'шрифты',
        'сеть',
      ],
      groupKey: 'settings_group_chat',
    ),
    // ── Input & feedback ────────────────────────────────────────────────────
    if (Haptics.isConfigurable)
      row(
        'haptic_feedback',
        'menu_haptic_feedback',
        'desc_haptic_feedback',
        Icons.vibration_rounded,
        const ['haptics', 'vibration', 'вибрация', 'отклик'],
        groupKey: 'settings_group_input',
      ),
    row(
      'virtual_keyboard_send',
      'menu_virtual_keyboard_send',
      'desc_virtual_keyboard_send',
      Icons.keyboard_outlined,
      const ['keyboard', 'send', 'клавиатура', 'отправка'],
      groupKey: 'settings_group_input',
    ),
    row(
      'enter_to_send',
      'menu_enter_to_send',
      'desc_enter_to_send',
      Icons.subdirectory_arrow_left_rounded,
      const ['enter', 'send', 'ввод', 'отправка'],
      groupKey: 'settings_group_input',
    ),
    // ── Performance ─────────────────────────────────────────────────────────
    row(
      'battery_saver_ui',
      'menu_battery_saver_ui',
      'desc_battery_saver_ui',
      Icons.speed_rounded,
      const ['battery', 'performance', 'батарея', 'производительность'],
      groupKey: 'settings_group_performance',
    ),
    // ── General ─────────────────────────────────────────────────────────────
    row(
      'language',
      'menu_language',
      null,
      Icons.language_outlined,
      const ['language', 'english', 'русский', 'язык', 'локаль'],
      groupKey: 'settings_group_general',
    ),
    if (SystemSettings.canOpenNotificationSettings)
      row(
        'notifications',
        'menu_notifications',
        null,
        Icons.notifications_none_outlined,
        const ['notifications', 'уведомления'],
        groupKey: 'settings_group_general',
      ),
    if (BatteryLimit.existsHere)
      row(
        'keep_writing',
        'menu_keep_writing',
        'desc_keep_writing',
        Icons.screen_lock_portrait_outlined,
        const ['battery', 'background', 'lock', 'батарея', 'фон', 'блокировка'],
        groupKey: 'settings_group_general',
      ),
    // ── Advanced ────────────────────────────────────────────────────────────
    row(
      'allow_message_scripts',
      'menu_allow_message_scripts',
      'desc_allow_message_scripts',
      Icons.code_rounded,
      const ['scripts', 'javascript', 'скрипты'],
      groupKey: 'settings_group_advanced',
    ),
    row(
      'reset_settings',
      'settings_reset_title',
      'settings_reset_hint',
      Icons.restart_alt_rounded,
      const ['reset', 'defaults', 'сброс', 'по умолчанию'],
      groupKey: 'settings_group_advanced',
    ),
    row(
      'show_build_watermark',
      'menu_show_build_watermark',
      'desc_show_build_watermark',
      Icons.bug_report_outlined,
      const [
        'watermark',
        'version',
        'build',
        'вотермарка',
        'водяной знак',
        'версия',
        'сборка',
      ],
      groupKey: 'settings_group_advanced',
    ),
  ];
}
