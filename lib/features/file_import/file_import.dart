import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/diagnostics/app_log.dart';
import '../../core/import/file_recognition.dart';
import '../../core/import/import_file.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../character_list/character_file_import_helper.dart';
import '../character_list/chat_file_import.dart';
import '../lorebooks/lorebook_file_import.dart';
import '../menu/menu_actions.dart';
import '../personas/persona_file_actions.dart';
import '../plugins/screens/plugins_screen.dart';
import '../presets/preset_file_import.dart';
import '../regex/regex_file_import.dart';
import '../settings/theme_file_import.dart';
import 'import_questions.dart';
import 'import_result.dart';
import 'open_imported.dart';

/// The list an import button belongs to.
class ImportHome {
  final FileKind kind;

  /// The folder on screen, which files of this [kind] go into.
  final String? folderId;

  /// How the list saves files of its [kind], where it does so its own way.
  final Future<ImportResult?> Function(List<ImportFile> files)? save;

  const ImportHome(this.kind, {this.folderId, this.save});
}

/// Asks for files and imports them, each to where it belongs.
Future<void> pickAndImport(
  BuildContext context,
  WidgetRef ref, {
  required ImportHome home,
  required List<String> extensions,
  bool allowMultiple = true,
}) async {
  final FilePickerResult? result;
  try {
    result = await FilePicker.pickFiles(
      // iOS knows none of these extensions.
      type: Platform.isIOS ? FileType.any : FileType.custom,
      allowedExtensions: Platform.isIOS ? null : extensions,
      allowMultiple: allowMultiple,
    );
  } on PlatformException catch (e, st) {
    AppLog.error(e, st, context: 'Picking files to import failed');
    return;
  }
  if (result == null || !context.mounted) return;
  await importFiles(context, ref, [
    for (final file in result.files) ?ImportFile.picked(file),
  ], home: home);
}

/// The order things are saved in: a chat needs its character first.
const _saved = [
  FileKind.character,
  FileKind.persona,
  FileKind.lorebook,
  FileKind.preset,
  FileKind.theme,
  FileKind.regex,
  FileKind.chat,
];

/// Imports [files], each to where its contents belong, and says so in one
/// message. What cannot be told apart is asked about; what Gokko does not know
/// is left alone.
///
/// From a list's own button that list is the [home]. With [openList] the list
/// of what came in opens, unless it is more than one kind or a chat is open.
Future<void> importFiles(
  BuildContext context,
  WidgetRef ref,
  List<ImportFile> files, {
  ImportHome? home,
  bool openList = false,
}) async {
  if (files.isEmpty) return;
  final byKind = <FileKind, List<ImportFile>>{};
  for (final file in files) {
    FileKind kind;
    try {
      kind = await recognizeFile(file);
    } on FileSystemException {
      kind = FileKind.unknown;
    }
    (byKind[kind] ??= []).add(file);
  }
  if (!context.mounted) return;
  final cards = await _settleUnclear(context, byKind, home?.kind);
  if (!context.mounted) return;

  Future<ImportResult?> save(FileKind kind, List<ImportFile> files) {
    final folderId = kind == home?.kind ? home?.folderId : null;
    if (kind == home?.kind) {
      if (home?.save case final save?) return save(files);
    }
    return switch (kind) {
      FileKind.character => saveCharacterFiles(context, ref, files),
      FileKind.persona => savePersonaFiles(
        ref,
        files: files,
        cards: cards,
        folderId: folderId,
      ),
      FileKind.lorebook => saveLorebookFiles(ref, files),
      FileKind.preset => savePresetFiles(ref, files),
      FileKind.theme => saveThemeFiles(ref, files, folderId: folderId),
      FileKind.regex => saveRegexFiles(context, ref, files),
      _ => saveChatFiles(context, ref, files),
    };
  }

  final results = <FileKind, ImportResult>{};
  Object? failure;
  for (final kind in _saved) {
    final ofKind = byKind[kind] ?? const [];
    if (ofKind.isEmpty && (kind != FileKind.persona || cards.isEmpty)) continue;
    try {
      final result = await save(kind, ofKind);
      if (result != null) results[kind] = result;
    } catch (e, st) {
      AppLog.error(e, st, context: 'Importing ${kind.name} files failed');
      failure ??= e;
    }
    if (!context.mounted) return;
  }
  final added = [
    for (final MapEntry(:key, :value) in results.entries)
      if (value.added > 0) key,
  ];
  final only = added.length == 1 ? added.single : null;
  void openOnly() {
    if (results[only]?.route case final route?) {
      context.go(route);
    } else {
      openImportedList(context, only!);
    }
  }

  final isHome = only == home?.kind;
  final opensNow = only != null && openList && !isInChat(context);
  if (opensNow) openOnly();
  showImportMessage(
    context,
    [
      for (final MapEntry(:key, :value) in results.entries)
        for (final (i, line) in value.lines.indexed)
          i == 0 && added.length > 1 ? _withList(key, line) : line,
      ..._leftOut(byKind, results.values),
    ],
    added: added.length,
    action: only == null
        ? null
        : results[only]!.action ??
              (isHome || opensNow
                  ? null
                  : ToastAction(
                      label: 'notification_open'.tr(),
                      onTap: () {
                        if (context.mounted) openOnly();
                      },
                    )),
  );
  if (failure != null) {
    GlazeErrorDialog.show(
      context,
      failure,
      prefix: 'error_import_failed_prefix'.tr(),
    );
  }
  for (final result in results.values) {
    await result.followUp?.call(context);
    if (!context.mounted) return;
  }

  var installed = 0;
  for (final file in byKind[FileKind.plugin] ?? const <ImportFile>[]) {
    if (await installPluginFile(context, ref, file)) installed++;
    if (!context.mounted) return;
  }
  if (installed > 0 && added.isEmpty && openList && !isInChat(context)) {
    openImportedList(context, FileKind.plugin);
  }
  // Nothing is replaced yet: the page says what is in it and asks first.
  if (byKind[FileKind.backup] case [ImportFile(:final path?)]) {
    await openBackupsSheet(context, restorePath: path);
  }
}

/// [line] with the list it is about, where the line alone does not tell.
String _withList(FileKind kind, String line) => switch (kind) {
  FileKind.persona => '${'menu_personas'.tr()}: $line',
  FileKind.lorebook => '${'menu_lorebooks'.tr()}: $line',
  FileKind.preset => '${'tab_presets'.tr()}: $line',
  _ => line,
};

/// Sorts the files that can be a persona as well as a character. The list the
/// files were picked for decides, or else the user. Returns the cards that
/// come in as personas.
Future<List<ImportFile>> _settleUnclear(
  BuildContext context,
  Map<FileKind, List<ImportFile>> byKind,
  FileKind? home,
) async {
  final either = byKind.remove(FileKind.personaOrCharacter);
  if (either != null) {
    final kind = home == FileKind.persona || home == FileKind.character
        ? home
        : await askPersonaOrCharacter(context, either);
    if (kind != null) (byKind[kind] ??= []).addAll(either);
  }
  final cards = byKind[FileKind.character];
  if (home != FileKind.persona || cards == null || !context.mounted) {
    return const [];
  }
  final kind = await askPersonaOrCharacter(context, cards);
  if (kind != FileKind.character) byKind.remove(FileKind.character);
  return kind == FileKind.persona ? cards : const [];
}

/// A line for the files nothing was done with, by reason.
List<String> _leftOut(
  Map<FileKind, List<ImportFile>> byKind,
  Iterable<ImportResult> results,
) {
  final unreadable = [
    for (final file in byKind[FileKind.unknown] ?? const <ImportFile>[])
      file.name,
    for (final result in results) ...result.unreadable,
  ];
  final workflows = byKind[FileKind.workflow];
  final pluginData = byKind[FileKind.pluginData];
  final backups = byKind[FileKind.backup];
  return [
    if (unreadable.isNotEmpty)
      'import_file_unknown'.plural(
        unreadable.length,
        namedArgs: {'name': unreadable.first},
      ),
    if (workflows != null)
      'import_file_workflow'.tr(namedArgs: {'name': workflows.first.name}),
    if (pluginData != null)
      'import_file_plugin_data'.tr(namedArgs: {'name': pluginData.first.name}),
    if (backups != null && backups.length > 1) 'import_file_backups'.tr(),
  ];
}
