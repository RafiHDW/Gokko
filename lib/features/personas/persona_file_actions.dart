import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/import/import_file.dart';
import '../../core/import/persona_file.dart';
import '../../core/models/persona.dart';
import '../../core/services/character_importer.dart';
import '../../core/services/file_export_service.dart';
import '../../core/services/persona_import_service.dart';
import '../../core/state/db_provider.dart';
import '../../core/state/folder_provider.dart';
import '../../core/utils/platform_paths.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../file_import/import_result.dart';
import 'persona_list_provider.dart';

/// Saves the personas in [files], and [cards] of characters as personas, in
/// [folderId] when that folder is the one on screen. The persona in use stays
/// in use.
Future<ImportResult> savePersonaFiles(
  WidgetRef ref, {
  List<ImportFile> files = const [],
  List<ImportFile> cards = const [],
  String? folderId,
}) async {
  final personas = <FilePersona>[];
  final unreadable = <String>[];
  for (final file in files) {
    try {
      personas.addAll(
        readPersonaFile(
          jsonDecode(utf8.decode(await file.read())),
          fallbackName: p.basenameWithoutExtension(file.name),
        ),
      );
    } catch (_) {
      unreadable.add(file.name);
    }
  }
  if (cards.isNotEmpty) {
    final importer = CharacterImporter(
      await ref.read(imageStorageProvider.future),
    );
    for (final file in cards) {
      try {
        final card = await importer.parseFromBytes(
          await file.read(),
          file.name,
        );
        personas.add(
          FilePersona(
            name: card.character.name,
            displayName: card.character.displayName,
            prompt: card.character.description,
            picture: card.avatarBytes,
          ),
        );
      } catch (_) {
        unreadable.add(file.name);
      }
    }
  }
  if (personas.isEmpty) return ImportResult(unreadable: unreadable);

  final report = await PersonaImportService(
    ref.read(personaRepoProvider),
    () => ref.read(imageStorageProvider.future),
  ).save(personas);
  if (folderId != null) {
    final folders = ref.read(folderRepoProvider);
    for (final persona in report.added) {
      await folders.addMember(folderId, persona.id);
    }
  }
  ref.invalidate(personaListProvider);
  return ImportResult(
    added: report.added.length,
    unreadable: unreadable,
    lines: _importLines(report),
  );
}

/// What an import came to, one line for each thing worth knowing.
List<String> _importLines(PersonaImportReport report) => [
  if (report.added.length == 1)
    'persona_imported_named'.tr(namedArgs: {'name': report.added.first.name})
  else if (report.added.isNotEmpty)
    'personas_imported_count'.plural(report.added.length),
  if (report.alreadyHere.length == 1)
    'persona_already_here'.tr(namedArgs: {'name': report.alreadyHere.first})
  else if (report.alreadyHere.isNotEmpty)
    'personas_already_here'.plural(report.alreadyHere.length),
  if (report.pictureMissing)
    'persona_picture_missing'.plural(report.added.length),
];

/// Saves [personas] to one file: a persona on its own in Tavo's layout, several
/// in that of SillyTavern's persona backup. True once it is saved.
Future<bool> exportPersonas(
  BuildContext context,
  List<Persona> personas,
) async {
  if (personas.isEmpty) return false;
  try {
    final withPictures = [
      for (final persona in personas) (persona, await _pictureOf(persona)),
    ];
    final (single, picture) = withPictures.first;
    final path = await FileExportService.export(
      data: const JsonEncoder.withIndent('  ').convert(
        personas.length == 1
            ? personaToFile(single, picture: picture)
            : personasToBackup(withPictures),
      ),
      filename: personas.length == 1
          ? '${_safeFileName(single.name)}.persona.json'
          : 'personas-${DateFormat('yyyy-MM-dd', 'en').format(DateTime.now())}.json',
      subfolder: 'personas',
    );
    if (path.isEmpty) return false; // The save dialog was closed.
    if (context.mounted) {
      GlazeToast.show(context, 'exported_to_path'.tr(args: [path]));
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      GlazeErrorDialog.show(
        context,
        e,
        prefix: 'error_export_failed_prefix'.tr(),
      );
    }
    return false;
  }
}

Future<Uint8List?> _pictureOf(Persona persona) async {
  final stored = persona.avatarPath;
  if (stored == null || stored.isEmpty) return null;
  try {
    final bytes = await File(
      resolveGlazeFilePath(stored) ?? stored,
    ).readAsBytes();
    return bytes.isEmpty ? null : bytes;
  } on FileSystemException {
    return null;
  }
}

String _safeFileName(String name) {
  final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
  return safe.isEmpty ? 'persona' : safe;
}
