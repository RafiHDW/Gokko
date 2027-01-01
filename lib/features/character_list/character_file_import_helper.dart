import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../../core/models/character.dart';
import '../../core/services/character_bulk_import_service.dart';
import '../../core/services/library_duplicates.dart';
import '../../core/state/db_provider.dart';
import '../../core/state/library_picture_cleanup_provider.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../catalog/widgets/catalog_imported_toast.dart';
import '../duplicates/known_card_sheet.dart';
import 'character_import_persistence_provider.dart';
import 'widgets/import_progress_dialog.dart';

/// Opens the system file picker for character cards (`.png`, `.json`, `.charx`,
/// `.zip`) and imports the chosen files. Returns the number of characters
/// imported (0 if cancelled or none succeeded).
Future<int> pickAndImportCharacterFiles(
  BuildContext context,
  WidgetRef ref,
) async {
  final result = await FilePicker.pickFiles(
    type: Platform.isIOS ? FileType.any : FileType.custom,
    allowedExtensions: Platform.isIOS
        ? null
        : const ['png', 'json', 'charx', 'zip'],
    allowMultiple: true,
    // Deliberately NOT `withData: true`: the picker would load every selected
    // file into memory before returning, and a few hundred cards blow the heap
    // before a single one is parsed. The runner reads them one at a time from
    // disk instead (bytes remain the fallback for a pathless pick).
    withData: false,
  );
  if (!context.mounted) return 0;
  if (result == null || result.files.isEmpty) return 0;

  final sources = <CharacterImportSource>[];
  for (final file in result.files) {
    final path = file.path;
    final bytes = file.bytes;
    if (path != null && path.isNotEmpty) {
      sources.add(CharacterImportSource(name: file.name, path: path));
    } else if (bytes != null) {
      sources.add(
        CharacterImportSource(name: file.name, openBytes: () async => bytes),
      );
    }
  }
  if (sources.isEmpty) return 0;

  return runCharacterBulkImport(context, ref, sources);
}

/// Imports files delivered by the desktop drop target.
Future<int> importDroppedCharacterFiles(
  BuildContext context,
  WidgetRef ref,
  List<String> paths,
) => runCharacterBulkImport(context, ref, [
  for (final filePath in paths)
    CharacterImportSource(name: path.basename(filePath), path: filePath),
]);

/// Runs a mass character import serially behind a progress dialog.
///
/// One card that is in the library already is asked about first. Several are
/// not stopped for each: the message at the end says how many were there.
Future<int> runCharacterBulkImport(
  BuildContext context,
  WidgetRef ref,
  List<CharacterImportSource> sources,
) async {
  if (sources.isEmpty) return 0;

  final service = await ref.read(characterBulkImportServiceFactoryProvider)();
  if (!context.mounted) return 0;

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

  if (!context.mounted) return report.imported;
  if (choice case final choice?) {
    if (!choice.import) {
      choice.open(context);
      return 0;
    }
    if (report.lastImportedId case final id?) await choice.imported(ref, id);
    if (!context.mounted) return report.imported;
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
    if (alreadyHere > 0) {
      summary.write('\n${'import_known_n'.plural(alreadyHere)}');
    }
    if (report.cancelled) summary.write(' (${'import_cancelled'.tr()})');
    if (noCard != null) summary.write('\n$noCard');
    final only = report.imported == 1 ? report.lastImportedId : null;
    GlazeToast.show(
      context,
      summary.toString(),
      duration: only == null && noCard == null ? 2500 : 5000,
      action: only == null ? null : startChatAction(context, only),
    );
  } else if (report.cancelled) {
    GlazeToast.show(context, 'import_cancelled'.tr());
  } else if (report.failed > 0) {
    GlazeToast.show(
      context,
      [?report.lastError, ?noCard].join('\n'),
      duration: 5000,
    );
  }
  return report.imported;
}

/// Deletes the picture of a card that was read but not imported.
Future<void> _dropPicture(WidgetRef ref, Character card) async {
  final picture = card.avatarPath;
  if (picture == null) return;
  final cleanup = await ref.read(libraryPictureCleanupProvider.future);
  await cleanup.afterDeletion(avatars: [picture]);
}
