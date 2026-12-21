import 'package:easy_localization/easy_localization.dart';

/// The importers name their stages themselves, most of them in English only
/// and some by table name. This says the same in the reader's language.
String backupStageText(String stage) {
  final key = _stageKeys[stage];
  if (key != null) return key.tr();
  // `Importing some_table...`: a table nobody outside the code has heard of.
  if (_tableStage.hasMatch(stage)) return 'backup_progress_glaze'.tr();
  return stage;
}

final _tableStage = RegExp(r'^Importing [a-z0-9_]+\.\.\.$');

const _stageKeys = {
  'Reading legacy backup...': 'backup_progress_reading',
  'Parsing legacy backup...': 'backup_progress_reading',
  'Importing legacy backup...': 'backup_progress_glaze',
  'Importing tables...': 'backup_progress_glaze',
  'Clearing existing data...': 'backup_progress_clearing',
  'Finalizing...': 'backup_progress_finalizing',
  'Importing characters...': 'backup_progress_characters',
  'Importing character books...': 'backup_progress_lorebooks',
  'Importing lorebooks...': 'backup_progress_lorebooks',
  'Importing lorebook settings...': 'backup_progress_lorebooks',
  'Importing presets...': 'backup_progress_presets',
  'Importing chats...': 'backup_progress_chats',
  'Importing chat_sessions...': 'backup_progress_chats',
  'Importing personas...': 'backup_progress_personas',
  'Importing API configs...': 'backup_progress_apis',
  'Importing api_configs...': 'backup_progress_apis',
  'Importing settings...': 'backup_progress_settings',
  'Importing theme...': 'backup_progress_settings',
  'Restoring settings...': 'backup_progress_settings',
  'Importing gallery...': 'backup_progress_images',
  'Restoring avatars...': 'backup_progress_images',
  'Restoring gallery...': 'backup_progress_images',
  'Restoring plugins...': 'backup_progress_plugins',
  'Importing deleted entries...': 'backup_progress_finalizing',
};
