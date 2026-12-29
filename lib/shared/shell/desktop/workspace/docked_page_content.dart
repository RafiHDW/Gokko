import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../features/backup/backup_screen.dart';
import '../../../../features/catalog/widgets/third_party_providers_screen.dart';
import '../../../../features/character_list/character_editor_screen.dart';
import '../../../../features/chat/services/drawer_item_launcher.dart';
import '../../../../features/chat/widgets/chat_stats_sheet.dart';
import '../../../../features/cloud_sync/widgets/sync_sheet.dart';
import '../../../../features/diagnostics/log_viewer_screen.dart';
import '../../../../features/diagnostics/logs_screen.dart';
import '../../../../features/glossary/glossary_sheet.dart';
import '../../../../features/image_gen/image_gen_screen.dart';
import '../../../../features/lorebooks/lorebook_editor_screen.dart';
import '../../../../features/lorebooks/lorebook_list_screen.dart';
import '../../../../features/menu/about_screen.dart';
import '../../../../features/personas/persona_list_screen.dart';
import '../../../../features/plugins/screens/plugin_detail_screen.dart';
import '../../../../features/plugins/screens/plugin_history_screen.dart';
import '../../../../features/plugins/screens/plugins_screen.dart';
import '../../../../features/presets/preset_editor_screen.dart';
import '../../../../features/regex/regex_sheet.dart';
import '../../../../features/settings/api_settings_screen.dart';
import '../../../../features/settings/app_settings_screen.dart';
import '../../../../features/settings/chat_customize_screen.dart';
import '../../../../features/settings/chat_text_screen.dart';
import '../../../../features/settings/theme_library.dart';
import '../../../../features/settings/theme_preset_screen.dart';
import 'docked_pages_provider.dart';

/// Title of [viewId] for when its screen has not published a header (yet).
String dockedPageTitle(String viewId) => switch (dockedViewName(viewId)) {
  'settings' => 'menu_app_settings'.tr(),
  'theme-settings' => 'theme_title'.tr(),
  'theme-library' => 'theme_presets'.tr(),
  'chat-customize' => 'chat_customize_title'.tr(),
  'chat-text' => 'chat_text_title'.tr(),
  'third-party-providers' => 'third_party_providers_title'.tr(),
  'plugins' || 'plugin-detail' => 'plugins_title'.tr(),
  'plugin-history' => 'plugins_history_title'.tr(),
  'character-editor' => 'action_edit_character'.tr(),
  'preset-block' => 'section_prompt_blocks'.tr(),
  'lorebook-editor' => 'menu_lorebooks'.tr(),
  'regex-editor' => 'regex_editor'.tr(),
  'about' => 'menu_about'.tr(),
  'logs' || 'log-view' => 'logs_title'.tr(),
  'sync' => 'menu_cloud_sync'.tr(),
  'backup' => 'menu_backup'.tr(),
  'personas' => 'menu_personas'.tr(),
  'lorebooks' => 'menu_lorebooks'.tr(),
  'regex' => 'menu_regex'.tr(),
  'glossary' => 'menu_glossary'.tr(),
  'stats' => 'stats_title'.tr(),
  'images' => 'images_title'.tr(),
  'preset-editor' => 'preset_edit'.tr(),
  'connection' => 'tab_api'.tr(),
  'agents' => 'studio_agents'.tr(),
  _ => '',
};

/// The screen of docked page [viewId]. Every id in [dockedViews] must resolve
/// here.
Widget dockedPageContent(String viewId) {
  final view = Uri.parse(viewId);
  return switch (view.path) {
    'settings' => AppSettingsScreen(
      highlightId: view.queryParameters['highlight'],
    ),
    'theme-settings' => const ThemePresetScreen(),
    'theme-library' => const ThemeLibrary(),
    'chat-customize' => const ChatCustomizeScreen(),
    'chat-text' => const ChatTextScreen(),
    'third-party-providers' => const ThirdPartyProvidersScreen(),
    'plugins' => const PluginsScreen(),
    'plugin-detail' => PluginDetailScreen(
      pluginId: view.queryParameters['id'] ?? '',
    ),
    'plugin-history' => PluginHistoryScreen(
      pluginId: view.queryParameters['id'] ?? '',
    ),
    'character-editor' => switch (view.queryParameters['new']) {
      final newId? => CharacterEditorScreen(charId: newId, isNew: true),
      null => CharacterEditorScreen(charId: view.queryParameters['id'] ?? ''),
    },
    'preset-block' => PresetBlockEditorWindow(
      presetId: view.queryParameters['preset'] ?? '',
      blockId: view.queryParameters['block'] ?? '',
    ),
    'lorebook-editor' => LorebookEditorScreen(
      lorebookId: view.queryParameters['id'] ?? '',
    ),
    'regex-editor' => RegexEditorWindow(
      scriptId: view.queryParameters['id'] ?? '',
      scope:
          RegexScope.values.asNameMap()[view.queryParameters['scope']] ??
          RegexScope.global,
      presetId: view.queryParameters['preset'],
    ),
    'about' => const AboutScreen(),
    'logs' => const LogsScreen(),
    'log-view' => LogViewerScreen(path: view.queryParameters['path'] ?? ''),
    'sync' => const SyncSheet(),
    'backup' => const BackupScreen(),
    'personas' => const PersonaListScreen(startExpanded: true),
    'lorebooks' => const LorebookListScreen(startExpanded: true),
    'regex' => const RegexSheet(startExpanded: true),
    // Its header walks the glossary's own levels; at the top it stays open.
    'glossary' => GlossarySheet(startExpanded: true, onDismiss: () {}),
    'stats' => const ChatStatsSheet(initialCharId: ''),
    'chat-tool' =>
      chatToolScreen(
            view.queryParameters['id'] ?? '',
            charId: view.queryParameters['char'],
            presetId: view.queryParameters['preset'],
          ) ??
          const SizedBox.shrink(),
    'images' => const ImageGenScreen(),
    'connection' => const ApiSettingsScreen(besideList: true),
    'agents' => const ApiSettingsScreen(besideList: true, showAgents: true),
    'preset-editor' => DockedPresetEditor(presetId: view.queryParameters['id']),
    _ => const SizedBox.shrink(),
  };
}
