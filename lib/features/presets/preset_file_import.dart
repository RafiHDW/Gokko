import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/import/import_file.dart';
import '../../core/import/silly_tavern_preset_parser.dart';
import '../../core/models/preset.dart';
import '../../core/state/db_provider.dart';
import '../file_import/import_result.dart';
import 'preset_cover_service.dart';
import 'preset_list_provider.dart';

/// Saves the presets in [files]. The one in use stays in use.
Future<ImportResult> savePresetFiles(
  WidgetRef ref,
  List<ImportFile> files,
) async {
  final presets = ref.read(presetListProvider.notifier);
  final names = <String>[];
  final unreadable = <String>[];
  for (final file in files) {
    final Map<String, dynamic> json;
    final Preset preset;
    try {
      json = jsonDecode(utf8.decode(await file.read())) as Map<String, dynamic>;
      preset = parseSillyTavernPreset(json, file.name);
    } catch (_) {
      unreadable.add(file.name);
      continue;
    }
    final cover = await storeImportedPresetCover(
      () => ref.read(imageStorageProvider.future),
      preset.id,
      json['cover_image'],
    );
    await presets.add(
      cover == null ? preset : preset.copyWith(imagePath: cover),
    );
    names.add(preset.name);
  }
  return ImportResult(
    added: names.length,
    unreadable: unreadable,
    lines: [
      if (names.length == 1)
        'preset_imported_named'.tr(namedArgs: {'name': names.single})
      else if (names.isNotEmpty)
        'presets_imported_count'.plural(names.length),
    ],
  );
}
