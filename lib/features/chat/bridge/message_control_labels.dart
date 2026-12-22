import 'package:easy_localization/easy_localization.dart';

/// The words on the controls under a message, for the chat page: it has no
/// translations of its own. Keys match `renderer/control_labels.js`.
Map<String, String> messageControlLabels() => {
  'previousVersion': 'version_previous'.tr(),
  'nextVersion': 'version_next'.tr(),
  'newVersion': 'version_new'.tr(),
  'versionCount': 'version_count'.tr(),
  'previousGreeting': 'greeting_previous'.tr(),
  'nextGreeting': 'greeting_next'.tr(),
  'greetingCount': 'greeting_count'.tr(),
  'previousPass': 'pass_previous'.tr(),
  'nextPass': 'pass_next'.tr(),
  'passCount': 'pass_count'.tr(),
  'regenerate': 'action_regenerate'.tr(),
  'regenerateReply': 'action_regenerate_reply'.tr(),
  'regenerateShort': 'action_regenerate_short'.tr(),
  'edit': 'action_edit'.tr(),
  'copy': 'action_copy'.tr(),
  'delete': 'action_delete'.tr(),
  'more': 'message_menu_open'.tr(),
  'guidedTitle': 'action_regenerate_guided'.tr(),
  'guidedPlaceholder': 'regenerate_guided_placeholder'.tr(),
  'guidedConfirm': 'action_regenerate'.tr(),
  'guidedCancel': 'btn_cancel'.tr(),
  'guidanceVersion': 'version_instructions'.tr(),
};
