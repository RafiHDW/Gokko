import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/import/file_recognition.dart';
import '../../core/import/import_file.dart';
import '../../core/models/character.dart';
import '../../core/services/character_bulk_import_service.dart';
import '../../core/services/library_duplicates.dart';
import '../../core/state/db_provider.dart';
import '../../core/state/library_picture_cleanup_provider.dart';
import '../catalog/widgets/catalog_imported_toast.dart';
import '../duplicates/known_card_sheet.dart';
import '../file_import/file_import.dart';
import '../file_import/import_result.dart';
import 'character_import_persistence_provider.dart';
import 'widgets/import_progress_dialog.dart';

/// Opens the system file picker for character cards (`.png`, `.json`, `.charx`,
/// `.zip`) and imports the chosen files. Any that are something else go where
/// they belong.
Future<void> pickAndImportCharacterFiles(BuildContext context, WidgetRef ref) =>
    pickAndImport(
      context,
      ref,
      home: const ImportHome(FileKind.character),
      extensions: const ['png', 'json', 'charx', 'zip'],
    );

Future<ImportResult> saveCharacterFiles(
  BuildContext context,
  WidgetRef ref,
  List<ImportFile> files,
) => saveCharacters(context, ref, [
  for (final file in files)
    CharacterImportSource(
      name: file.name,
      path: file.path,
      openBytes: file.read,
    ),
]);

/// Imports cards and says how it went.
Future<int> runCharacterBulkImport(
  BuildContext context,
  WidgetRef ref,
  List<CharacterImportSource> sources,
) async {
  final result = await saveCharacters(context, ref, sources);
  if (context.mounted) {
    showImportMessage(
      context,
      result.lines,
      added: result.added,
      action: result.action,
    );
  }
  return result.added;
}

/// Runs a mass character import serially behind a progress dialog.
///
/// One card that is in the library already is asked about first. Several are
/// not stopped for each: the message at the end says how many were there.
Future<ImportResult> saveCharacters(
  BuildContext context,
  WidgetRef ref,
  List<CharacterImportSource> sources,
) async {
  if (sources.isEmpty) return const ImportResult();

  final service = await ref.read(characterBulkImportServiceFactoryProvider)();
  if (!context.mounted) return const ImportResult();

  final progress = ValueNotifier<CharacterBulkImportProgress>(
    CharacterBulkImportProgress(
      completed: 0,
      total: sources.length,
      imported: 0,
      failed: 0,
      currentName: sources.first.name,
    ),
  );
  var cancelled = false;
  var dialogOpen = false;
  var dialogClosed = false;
  final navigator = Navigator.of(context, rootNavigator: true);

  // A couple of cards import faster than a dialog can animate in; only put one
  // up for runs long enough to be worth showing.
  if (sources.length > 1) {
    dialogOpen = true;
    unawaited(
      showImportProgressDialog(
        context,
        progress: progress,
        onCancel: () => cancelled = true,
      ).whenComplete(() => dialogClosed = true),
    );
  }

  ImportChoice? choice;
  var alreadyHere = 0;
  Future<bool> Function(Character card) accept;
  if (sources.length == 1) {
    accept = (card) async {
      if (!context.mounted) return true;
      final picked = choice = await chooseImport(context, ref, card);
      // Reading the file has saved its picture already.
      if (!picked.import) await _dropPicture(ref, card);
      return picked.import;
    };
  } else {
    final known = KnownCards(await ref.read(characterRepoProvider).getAll());
    accept = (card) async {
      if (known.copiesOf(card).isNotEmpty) alreadyHere++;
      return true;
    };
  }

  CharacterBulkImportReport report;
  try {
    report = await service.run(
      sources,
      accept: accept,
      onProgress: (value) => progress.value = value,
      isCancelled: () => cancelled,
    );
  } finally {
    // Guarded: popping a dialog that is already gone would take the screen
    // underneath it with it.
    if (dialogOpen && !dialogClosed) navigator.pop();
    // The dialog is still animating out with a listener attached, so let it
    // finish before the notifier goes away.
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 400), progress.dispose),
    );
  }

  if (!context.mounted) return ImportResult(added: report.imported);
  if (choice case final choice?) {
    if (!choice.import) {
      choice.open(context);
      return const ImportResult();
    }
    if (report.lastImportedId case final id?) await choice.imported(ref, id);
    if (!context.mounted) return ImportResult(added: report.imported);
  }
  final noCard = report.noCard == 0
      ? null
      : 'import_no_card'.plural(report.noCard);
  if (report.imported > 0) {
    final summary = StringBuffer(
      '${'import_success'.tr()}: ${report.imported} '
      '${'count_characters'.plural(report.imported)}',
    );
    if (report.failed > 0) {
      final failed = 'import_failed_count'.tr(args: ['${report.failed}']);
      summary.write(' — $failed');
    }
    if (report.cancelled) summary.write(' (${'import_cancelled'.tr()})');
    final only = report.imported == 1 ? report.lastImportedId : null;
    return ImportResult(
      added: report.imported,
      lines: [
        summary.toString(),
        if (alreadyHere > 0) 'import_known_n'.plural(alreadyHere),
        ?noCard,
      ],
      action: only == null ? null : startChatAction(context, only),
    );
  }
  return ImportResult(
    lines: [
      if (report.cancelled)
        'import_cancelled'.tr()
      else if (report.failed > 0) ...[?report.lastError, ?noCard],
    ],
  );
}

/// Deletes the picture of a card that was read but not imported.
Future<void> _dropPicture(WidgetRef ref, Character card) async {
  final picture = card.avatarPath;
  if (picture == null) return;
  final cleanup = await ref.read(libraryPictureCleanupProvider.future);
  await cleanup.afterDeletion(avatars: [picture]);
}
