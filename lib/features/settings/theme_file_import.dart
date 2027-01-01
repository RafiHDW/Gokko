import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/import/import_file.dart';
import '../../core/state/folder_provider.dart';
import '../../shared/theme/theme_provider.dart';
import '../file_import/import_result.dart';

/// Saves the themes in [files], in [folderId] when one is given. The theme in
/// use stays in use.
Future<ImportResult> saveThemeFiles(
  WidgetRef ref,
  List<ImportFile> files, {
  String? folderId,
}) async {
  final names = <String>[];
  final unreadable = <String>[];
  for (final file in files) {
    try {
      final theme = await ref
          .read(themeProvider.notifier)
          .importPresetFromFile(file.path!, apply: false);
      if (theme == null) continue;
      if (folderId != null) {
        await ref.read(folderRepoProvider).addMember(folderId, theme.id);
      }
      names.add(theme.name);
    } catch (_) {
      unreadable.add(file.name);
    }
    // A theme's id is the millisecond it came in.
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  return ImportResult(
    added: names.length,
    unreadable: unreadable,
    lines: [
      if (names.length == 1)
        'theme_imported_message'.tr(namedArgs: {'name': names.single})
      else if (names.isNotEmpty)
        'themes_imported_count'.plural(names.length),
    ],
  );
}
