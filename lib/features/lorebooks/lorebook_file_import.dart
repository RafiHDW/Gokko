import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/import/import_file.dart';
import '../../core/import/st_lorebook_importer.dart';
import '../../core/models/lorebook.dart';
import '../../core/state/lorebook_provider.dart';
import '../file_import/import_result.dart';
import 'lorebook_import_use.dart';

/// Saves the lorebooks in [files], switched off, and asks afterwards where to
/// use them. [onSingle] gets the id of a lorebook that came in on its own.
Future<ImportResult> saveLorebookFiles(
  WidgetRef ref,
  List<ImportFile> files, {
  void Function(String id)? onSingle,
}) async {
  final books = ref.read(lorebooksProvider.notifier);
  // Written in chunks, one transaction and one list refresh each, instead of
  // reloading the whole list for every file.
  const chunkSize = 20;
  final pending = <Lorebook>[];
  final ids = <String>[];
  final unreadable = <String>[];
  STLorebookImportResult? first;
  var skippedEntries = 0;

  Future<void> flush() async {
    if (pending.isEmpty) return;
    await books.putAll(List.of(pending));
    ids.addAll([for (final book in pending) book.id]);
    pending.clear();
  }

  for (final file in files) {
    try {
      final read = importSTLorebook(
        jsonDecode(utf8.decode(await file.read())) as Map<String, dynamic>,
        nameOverride: file.name,
      );
      pending.add(read.lorebook);
      first ??= read;
      skippedEntries += read.skippedCount;
    } catch (_) {
      unreadable.add(file.name);
    }
    if (pending.length >= chunkSize) await flush();
    // Hand the frame back between files so the list keeps painting.
    await Future<void>.delayed(Duration.zero);
  }
  await flush();

  return ImportResult(
    added: ids.length,
    unreadable: unreadable,
    lines: [
      if (ids.length == 1)
        'lorebook_imported'.tr(
          args: [first!.lorebook.name, '${first.entryCount}'],
        )
      else if (ids.isNotEmpty)
        'lorebooks_imported_count'.plural(ids.length),
      if (skippedEntries > 0) 'lorebook_entries_skipped'.plural(skippedEntries),
    ],
    followUp: ids.isEmpty
        ? null
        : (context) async {
            if (ids.length == 1) onSingle?.call(ids.single);
            await askWhereToUseLorebooks(context, ref, ids);
          },
  );
}
