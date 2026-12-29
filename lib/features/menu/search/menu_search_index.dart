import '../../image_gen/image_gen_screen.dart';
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
    MenuSearchEntry(
      title: 'images_title'.tr(),
      description: 'images_subtitle'.tr(),
      breadcrumb: ['tab_more'.tr()],
      icon: Icons.brush_outlined,
      keywords: const [
        'image generation',
        'swarmui',
        'comfyui',
        'automatic1111',
        'forge',
        'stable diffusion',
        'novelai',
        'anlas',
        'openai',
        'gpt-image',
        'gemini',
        'google',
        'nano banana',
        'xai',
        'grok',
        'openrouter',
        'electron hub',
        'rout.my',
        'naistera',
        'tensor art',
        'anima',
        'background',
        'draw',
        'картинки',
        'фон',
        'рисовать',
        '图片',
        '生成图片',
        '背景',
      ],
      open: openImageGenScreen,
    ),
    // ── Appearance ──────────────────────────────────────────────────────────
    MenuSearchEntry(
      title: 'section_appearance'.tr(),
      breadcrumb: application,
      icon: Icons.palette_outlined,
      keywords: const [
        'look',
        'theme',
        'вид',
        'тема',
        'оформление',
        '外观',
        '主题',
      ],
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
      '深色',
      '浅色',
      '夜间',
    ]),
    MenuSearchEntry(
      title: 'theme_tab_my'.tr(),
      breadcrumb: [...application, 'section_appearance'.tr()],
      icon: Icons.folder_open_outlined,
      keywords: const [
        'import theme',
        'themes',
        'темы',
        'импорт',
        '导入主题',
        '主题',
      ],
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
      '颜色',
      '配色',
      '外观',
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
        '字体',
        '字号',
        '斜体',
        '粗体',
        '对话',
      ],
      open: openChatText,
    ),
    appearance('menu_chat_layout', Icons.view_agenda_outlined, const [
      'bubble',
      'layout',
      'пузыри',
      'вид',
      'макет',
      '气泡',
      '布局',
    ], descKey: 'desc_chat_layout'),
    // ── Chat ────────────────────────────────────────────────────────────────
    row(
      'dialog_grouping',
      'menu_dialog_grouping',
      'desc_dialog_grouping',
      Icons.forum_outlined,
      const ['chats', 'grouping', 'чаты', 'группировка', '聊天', '分组'],
      groupKey: 'settings_group_chat',
    ),
    row(
      'swipe_regeneration',
      'menu_swipe_regeneration',
      'desc_swipe_regeneration',
      Icons.swipe_outlined,
      const ['swipe', 'regenerate', 'свайп', 'регенерация', '滑动', '重新生成'],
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
        '滚动',
        '自动滚动',
        '流式',
      ],
      groupKey: 'settings_group_chat',
    ),
    row(
      'confirm_message_delete',
      'menu_confirm_message_delete',
      'desc_confirm_message_delete',
      Icons.delete_outline_rounded,
      const ['delete', 'confirm', 'удаление', 'подтверждение', '删除', '确认'],
      groupKey: 'settings_group_chat',
    ),
    row(
      'delete_following_messages',
      'menu_delete_following_messages',
      'desc_delete_following_messages',
      Icons.delete_sweep_outlined,
      const [
        'delete',
        'after',
        'following',
        'удаление',
        'следующие',
        '删除',
        '之后',
      ],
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
        '媒体',
        '图片',
        '字体',
        '网络',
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
        const ['haptics', 'vibration', 'вибрация', 'отклик', '振动', '震动', '触感'],
        groupKey: 'settings_group_input',
      ),
    row(
      'virtual_keyboard_send',
      'menu_virtual_keyboard_send',
      'desc_virtual_keyboard_send',
      Icons.keyboard_outlined,
      const ['keyboard', 'send', 'клавиатура', 'отправка', '键盘', '发送'],
      groupKey: 'settings_group_input',
    ),
    row(
      'enter_to_send',
      'menu_enter_to_send',
      'desc_enter_to_send',
      Icons.subdirectory_arrow_left_rounded,
      const ['enter', 'send', 'ввод', 'отправка', '回车', '发送'],
      groupKey: 'settings_group_input',
    ),
    // ── Performance ─────────────────────────────────────────────────────────
    row(
      'battery_saver_ui',
      'menu_battery_saver_ui',
      'desc_battery_saver_ui',
      Icons.speed_rounded,
      const [
        'battery',
        'performance',
        'батарея',
        'производительность',
        '省电',
        '电池',
        '性能',
      ],
      groupKey: 'settings_group_performance',
    ),
    // ── General ─────────────────────────────────────────────────────────────
    row(
      'language',
      'menu_language',
      null,
      Icons.language_outlined,
      const ['language', 'english', 'русский', 'язык', 'локаль', '中文', '语言'],
      groupKey: 'settings_group_general',
    ),
    if (SystemSettings.canOpenNotificationSettings)
      row(
        'notifications',
        'menu_notifications',
        null,
        Icons.notifications_none_outlined,
        const ['notifications', 'уведомления', '通知'],
        groupKey: 'settings_group_general',
      ),
    if (BatteryLimit.existsHere)
      row(
        'keep_writing',
        'menu_keep_writing',
        'desc_keep_writing',
        Icons.screen_lock_portrait_outlined,
        const [
          'battery',
          'background',
          'lock',
          'батарея',
          'фон',
          'блокировка',
          '电池',
          '后台',
          '锁屏',
        ],
        groupKey: 'settings_group_general',
      ),
    // ── Advanced ────────────────────────────────────────────────────────────
    row(
      'allow_message_scripts',
      'menu_allow_message_scripts',
      'desc_allow_message_scripts',
      Icons.code_rounded,
      const ['scripts', 'javascript', 'скрипты', '脚本'],
      groupKey: 'settings_group_advanced',
    ),
    row(
      'reset_settings',
      'settings_reset_title',
      'settings_reset_hint',
      Icons.restart_alt_rounded,
      const ['reset', 'defaults', 'сброс', 'по умолчанию', '重置', '默认'],
      groupKey: 'settings_group_advanced',
    ),
    row(
      'erase_everything',
      'erase_title',
      'erase_hint',
      Icons.delete_forever_rounded,
      const [
        'factory reset',
        'clear data',
        'delete all',
        'wipe',
        'сброс',
        'очистить данные',
        'удалить всё',
        '恢复出厂',
        '清空数据',
        '删除全部',
      ],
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
        '水印',
        '版本',
      ],
      groupKey: 'settings_group_advanced',
    ),
  ];
}
