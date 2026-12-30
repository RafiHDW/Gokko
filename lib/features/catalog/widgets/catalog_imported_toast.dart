import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../shared/widgets/glaze_toast.dart';
import '../../chat/services/new_chat_persona.dart';

/// Says that a character arrived, and that its picture did not when
/// [withoutPicture] is set. [startChatWith] is the character a button in it
/// opens the first chat with.
void showCatalogImported(
  BuildContext context, {
  String? name,
  bool withoutPicture = false,
  String? startChatWith,
}) {
  final imported = name == null || name.isEmpty
      ? 'catalog_imported_unnamed'.tr()
      : 'catalog_imported'.tr(namedArgs: {'name': name});
  final action = startChatWith == null
      ? null
      : startChatAction(context, startChatWith);
  if (withoutPicture) {
    GlazeToast.warning(
      context,
      '$imported\n${'catalog_import_no_picture'.tr()}',
      duration: 6000,
      action: action,
    );
  } else {
    GlazeToast.show(
      context,
      imported,
      duration: action == null ? 2500 : 5000,
      action: action,
    );
  }
}

/// "Start chat" for a toast about the one character that was just imported.
/// The router is looked up now: [context] can be gone by the time it is tapped.
ToastAction? startChatAction(BuildContext context, String characterId) {
  final router = GoRouter.maybeOf(context);
  if (router == null) return null;
  return ToastAction(
    label: 'character_start'.tr(),
    onTap: () async {
      final open = router.routerDelegate.navigatorKey.currentContext;
      if (open == null || await askNewChatPersona(open, characterId)) {
        router.go('/chat/$characterId');
      }
    },
  );
}
