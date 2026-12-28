import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_languages.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../app_settings_provider.dart';

/// The bottom-sheet pickers behind the settings rows that carry a value rather
/// than a switch. Extracted from the screen so it stays a thin orchestrator.

void showLanguagePicker(BuildContext context, WidgetRef ref, AppSettings s) {
  BottomSheetItem languageItem(String code, String label) => BottomSheetItem(
    label: label,
    icon: s.language == code
        ? Icons.radio_button_checked
        : Icons.radio_button_off,
    iconColor: s.language == code
        ? context.cs.primary
        : context.cs.onSurfaceVariant,
    onTap: () {
      Navigator.of(context, rootNavigator: true).pop();
      ref
          .read(appSettingsProvider.notifier)
          .change((latest) => latest.copyWith(language: code));
    },
  );

  GlazeBottomSheet.show<void>(
    context,
    title: 'menu_language'.tr(),
    items: [
      for (final MapEntry(key: code, value: name) in appLanguages.entries)
        languageItem(code, name),
    ],
  );
}
