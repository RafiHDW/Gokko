import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/import/persona_file.dart';
import '../../core/models/persona.dart';
import '../../core/services/file_export_service.dart';
import '../../core/services/persona_import_service.dart';
import '../../core/state/db_provider.dart';
import '../../core/state/folder_provider.dart';
import '../../core/utils/platform_paths.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../shared/widgets/glaze_toast.dart';
import 'persona_list_provider.dart';

/// Asks for persona files and saves what is in them, in [folderId] when that
/// folder is the one on screen.
Future<void> pickAndImportPersonas(
  BuildContext context,
  WidgetRef ref, {
  String? folderId,
}) async {
  final result = await FilePicker.pickFiles(
    type: Platform.isIOS ? FileType.any : FileType.custom,
    allowedExtensions: Platform.isIOS ? null : const ['json'],
    allowMultiple: true,
  );
  if (result == null || result.files.isEmpty || !context.mounted) return;
  await importPersonaFiles(context, ref, [
    for (final file in result.files)
      (
        name: file.name,
        read: () async => file.bytes ?? await File(file.path!).readAsBytes(),
      ),
  ], folderId: folderId);
}

typedef PersonaFileSource = ({String name, Future<Uint8List> Function() read});

Future<void> importPersonaFiles(
  BuildContext context,
  WidgetRef ref,
  List<PersonaFileSource> files, {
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
  if (!context.mounted) return;
  if (personas.isEmpty) {
    GlazeToast.show(
      context,
      'persona_import_none'.plural(
        unreadable.length,
        namedArgs: {'name': unreadable.first},
      ),
      isError: true,
      duration: 6000,
    );
    return;
  }

  try {
    final report = await PersonaImportService(
      ref.read(personaRepoProvider),
      () => ref.read(imageStorageProvider.future),
    ).save(personas);
    if (!context.mounted) return;
    if (folderId != null) {
      final folders = ref.read(folderRepoProvider);
      for (final persona in report.added) {
        await folders.addMember(folderId, persona.id);
      }
      if (!context.mounted) return;
    }
    ref.invalidate(personaListProvider);
    final lines = personaImportLines(report, unreadable: unreadable.length);
    GlazeToast.show(
      context,
      lines.join('\n'),
      duration: lines.length > 1 ? 6000 : 2500,
    );
  } catch (e) {
    if (!context.mounted) return;
    GlazeErrorDialog.show(
      context,
      e,
      prefix: 'error_import_failed_prefix'.tr(),
    );
  }
}

/// What an import came to, one line for each thing worth knowing.
List<String> personaImportLines(
  PersonaImportReport report, {
  int unreadable = 0,
}) => [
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
  if (unreadable > 0) 'persona_files_unreadable'.plural(unreadable),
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
