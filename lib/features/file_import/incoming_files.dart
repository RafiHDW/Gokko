import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/diagnostics/app_log.dart';
import '../../core/import/import_file.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import 'file_import.dart';

/// Files handed to the app from outside, waiting for their turn. They can come
/// before the app is ready for them, or while earlier ones are still coming in.
final incomingFilesProvider = NotifierProvider<IncomingFiles, List<ImportFile>>(
  IncomingFiles.new,
);

class IncomingFiles extends Notifier<List<ImportFile>> {
  @override
  List<ImportFile> build() => const [];

  void add(Iterable<ImportFile> files) => state = [...state, ...files];

  List<ImportFile> takeAll() {
    final files = state;
    state = const [];
    return files;
  }
}

/// Imports [incomingFilesProvider] batch by batch, one at a time.
class IncomingFilesImporter {
  final WidgetRef _ref;

  /// A context that stays while pages come and go under it.
  final BuildContext? Function() _context;
  ProviderSubscription<List<ImportFile>>? _subscription;
  bool _busy = false;

  IncomingFilesImporter(this._ref, this._context);

  void start() =>
      _subscription ??= _ref.listenManual(incomingFilesProvider, (_, files) {
        if (files.isNotEmpty) _importAll();
      }, fireImmediately: true);

  Future<void> _importAll() async {
    if (_busy) return;
    _busy = true;
    try {
      // Not inside the notification that brought them.
      await Future<void>.value();
      while (true) {
        final context = _context();
        if (context == null || !context.mounted) return;
        final files = _ref.read(incomingFilesProvider.notifier).takeAll();
        if (files.isEmpty) return;
        try {
          await importFiles(context, _ref, files, openList: true);
        } catch (e, st) {
          AppLog.error(e, st, context: 'Importing files failed');
          if (!context.mounted) return;
          GlazeErrorDialog.show(
            context,
            e,
            prefix: 'error_import_failed_prefix'.tr(),
          );
        }
      }
    } finally {
      _busy = false;
    }
  }
}
