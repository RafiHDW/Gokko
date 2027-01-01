import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/import/import_file.dart';
import '../../core/import/regex_file.dart';
import '../../core/models/preset.dart';
import '../../core/state/active_selection_provider.dart';
import '../../core/state/global_regex_provider.dart';
import '../../shared/widgets/glaze_bottom_sheet.dart';
import '../file_import/import_result.dart';
import '../presets/preset_list_provider.dart';
import 'regex_list_controls.dart';

/// The scripts in [files], and the names of those without any.
Future<({List<PresetRegex> scripts, List<String> unreadable})> readRegexFiles(
  List<ImportFile> files,
) async {
  final scripts = <PresetRegex>[];
  final unreadable = <String>[];
  for (final file in files) {
    List<PresetRegex> read;
    try {
      read = readRegexFile(await file.read());
    } catch (_) {
      read = const [];
    }
    if (read.isEmpty) unreadable.add(file.name);
    scripts.addAll(read);
  }
  return (scripts: scripts, unreadable: unreadable);
}

enum _Scope { global, preset }

/// Asks where the scripts in [files] should run, then adds them there. Nothing
/// is added when the question is closed.
Future<ImportResult?> saveRegexFiles(
  BuildContext context,
  WidgetRef ref,
  List<ImportFile> files,
) async {
  final (:scripts, :unreadable) = await readRegexFiles(files);
  if (scripts.isEmpty) return ImportResult(unreadable: unreadable);
  final presets = await ref.read(presetListProvider.future);
  final activeId = ref.read(activePresetIdProvider);
  final preset =
      presets.where((p) => p.id == activeId).firstOrNull ?? presets.firstOrNull;
  if (!context.mounted) return null;
  final scope = await _askScope(context, scripts.length, preset);
  switch (scope) {
    case null:
      return null;
    case _Scope.global:
      final global = await ref.read(globalRegexProvider.future);
      await ref
          .read(globalRegexProvider.notifier)
          .replaceAll(replaceGlobalScriptsIn(global, const {}, scripts).all);
    case _Scope.preset:
      await ref
          .read(presetListProvider.notifier)
          .changePreset(
            preset!.id,
            (latest) => appendPresetScripts(latest, null, scripts),
          );
  }
  return ImportResult(
    added: scripts.length,
    unreadable: unreadable,
    lines: ['regex_imported_count'.plural(scripts.length)],
  );
}

Future<_Scope?> _askScope(BuildContext context, int count, Preset? preset) {
  final navigator = Navigator.of(context, rootNavigator: true);
  return GlazeBottomSheet.show<_Scope>(
    context,
    title: 'regex_import_where_title'.plural(count),
    items: [
      BottomSheetItem(
        icon: Icons.public_rounded,
        label: 'label_global_enabled'.tr(),
        onTap: () => navigator.pop(_Scope.global),
      ),
      if (preset != null)
        BottomSheetItem(
          icon: Icons.tune_rounded,
          label: 'regex_import_where_preset'.tr(),
          hint: preset.name,
          onTap: () => navigator.pop(_Scope.preset),
        ),
    ],
  );
}
