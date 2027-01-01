import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../app.dart';
import '../../core/diagnostics/app_log.dart';
import '../../core/services/backup/backup_cancel.dart';
import '../../core/services/backup/backup_storage.dart';
import '../../core/services/backup/library_replacement.dart';
import '../../core/services/backup/tavo_backup_importer.dart';
import '../../core/services/backup_service.dart';
import '../../core/services/onboarding_service.dart';
import '../../shared/shell/desktop/workspace/docked_pages_provider.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../../shared/widgets/sheet_view.dart';
import 'backup_provider.dart';
import 'backup_restore_review.dart';
import 'backup_stage.dart';
import 'backup_views.dart';

class BackupScreen extends ConsumerStatefulWidget {
  final bool fromOnboarding;

  /// A backup to start with. It is shown and asked about like one picked here;
  /// nothing is restored before the answer.
  final String? restorePath;
  @visibleForTesting
  final bool initialImportComplete;

  const BackupScreen({
    super.key,
    this.fromOnboarding = false,
    this.restorePath,
    this.initialImportComplete = false,
  });

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  static const int _totalStages = 5;

  /// The backup being written now.
  BackupPurpose? _exporting;
  bool get _isExporting => _exporting != null;
  bool _isImporting = false;
  late bool _importComplete = widget.initialImportComplete;

  /// The old library is gone for good, so stopping no longer brings it back.
  bool _hasReplaced = false;
  int _importStage = 0;
  String _importProgressText = '';

  /// Set when the last restore stopped before its end.
  ({
    bool cancelled,
    bool dataTouched,
    bool nothingToImport,
    String? reason,
    String? error,
  })?
  _stopped;

  /// What the last restore could not bring over.
  List<String> _skipped = const [];

  /// Names of the connections it left without the key they need.
  List<String> _missingKeys = const [];

  /// How far the current stage is, as `done/total`; empty when the importer
  /// does not say.
  String _importCountText = '';

  /// Reading a Tavo backup for the restore confirmation, which can take a
  /// while for a large one.
  bool _isInspecting = false;

  bool get _isBusy =>
      _isExporting || _isInspecting || (_isImporting && !_importComplete);

  bool get _canCancel => _isImporting && !_hasReplaced;

  @override
  void initState() {
    super.initState();
    if (widget.restorePath case final path?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_restoreAndDiscard(path));
      });
    }
  }

  /// A copy made for this restore goes afterwards. The user's own file stays:
  /// only what lies in the app's temp folders is deleted.
  Future<void> _restoreAndDiscard(String path) async {
    try {
      await _restoreFrom(path);
    } finally {
      await BackupTempFiles.discardPicked(path);
    }
  }

  void _blockClose() {
    GlazeToast.show(
      context,
      _isExporting ? 'exporting_data'.tr() : 'importing_data'.tr(),
      isError: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isBusy,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _blockClose();
      },
      child: SheetView(
        title: 'menu_backups'.tr(),
        showBack: true,
        fitContent: true,
        // The first page is a list to read from the top; the rest are a line or
        // two on how the restore goes.
        centerContent: _isInspecting || _isImporting || _importComplete,
        onBack: () {
          if (_isBusy) {
            _blockClose();
            return;
          }
          if (!popDockedPage(context)) {
            Navigator.of(context).pop();
          }
        },
        body: Builder(
          // Scrolls: large text makes even the start page taller than a phone.
          builder: (innerContext) => SingleChildScrollView(
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(innerContext)
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              // Only the new page: two stacked would make the sheet jump.
              layoutBuilder: (currentChild, _) =>
                  currentChild ?? const SizedBox.shrink(),
              child: _buildContent(innerContext),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    if (_isInspecting) {
      return BackupProgressView(
        key: const ValueKey('inspecting'),
        title: 'backup_checking_title'.tr(),
        stage: 'backup_checking_hint'.tr(),
        progress: null,
      );
    }
    if (_isImporting && !_importComplete) {
      return BackupProgressView(
        key: const ValueKey('progress'),
        title: 'importing_data'.tr(),
        stage: _importCountText.isEmpty
            ? _importProgressText
            : '$_importProgressText $_importCountText',
        progress: _importStage / _totalStages,
        onCancel: _canCancel ? _cancelImport : null,
        note: _canCancel ? null : 'backup_keep_open'.tr(),
      );
    }
    if (_importComplete) {
      return BackupDoneView(
        key: const ValueKey('complete'),
        skippedCount: _skipped.length,
        onShowSkipped: () =>
            GlazeErrorDialog.show(context, _skipped.join('\n')),
        missingKeys: _missingKeys,
        onAddKeys: () => _reloadApp(location: '/setup?section=api'),
        onReload: _reloadApp,
      );
    }
    final stopped = _stopped;
    if (stopped != null) {
      final error = stopped.error;
      return BackupStoppedView(
        key: const ValueKey('stopped'),
        cancelled: stopped.cancelled,
        dataTouched: stopped.dataTouched,
        nothingToImport: stopped.nothingToImport,
        reason: stopped.reason,
        onChooseFile: _triggerImport,
        onDetails: error == null
            ? null
            : () => GlazeErrorDialog.show(
                context,
                error,
                prefix: 'settings_err_failed'.tr(),
              ),
        onLeave: stopped.dataTouched
            ? _restartApp
            : () => setState(() => _stopped = null),
      );
    }
    return BackupHomeView(
      key: const ValueKey('normal'),
      exporting: _exporting,
      onExport: _performExport,
      onImport: _triggerImport,
      showExport: !widget.fromOnboarding,
    );
  }

  Future<void> _performExport(BackupPurpose purpose) async {
    setState(() => _exporting = purpose);
    try {
      final service = await ref.read(backupServiceProvider.future);
      final path = await service.exportBackup(
        includeApiKeys: purpose == BackupPurpose.personal,
      );

      if (path.isEmpty) return; // user cancelled the save dialog
      if (mounted) {
        GlazeToast.show(context, '${'msg_saved_to'.tr()} $path');
      }
    } catch (e) {
      if (mounted) {
        GlazeErrorDialog.show(context, e, prefix: 'settings_err_failed'.tr());
      }
    } finally {
      if (mounted) setState(() => _exporting = null);
    }
  }

  /// Extensions the picker offers, in sync with what `BackupService` accepts.
  static final List<String> _importExtensions = [
    'glz',
    'json',
    'zip',
    if (BackupService.tavoImportEnabled) 'tbk',
  ];

  Future<void> _triggerImport() async {
    await BackupTempFiles.sweep();
    final FilePickerResult? result;
    try {
      result = await FilePicker.pickFiles(
        type: Platform.isIOS ? FileType.any : FileType.custom,
        allowMultiple: false,
        allowedExtensions: Platform.isIOS ? null : _importExtensions,
      );
    } on PlatformException catch (e, st) {
      AppLog.error(e, st, context: 'Picking a backup failed');
      _stop(
        cancelled: false,
        // Android's picker reports a copy it could not finish this way.
        reason: e.code == 'unknown_path' ? 'backup_err_pick_failed'.tr() : null,
        error: '$e',
      );
      return;
    }
    final path = result?.files.firstOrNull?.path;
    if (path != null) await _restoreAndDiscard(path);
  }

  Future<void> _restoreFrom(String path) async {
    final service = await ref.read(backupServiceProvider.future);
    TavoBackupInspection? tavo;
    var fromNewerApp = false;
    if (mounted) setState(() => _isInspecting = true);
    try {
      fromNewerApp = await service.isBackupFromNewerApp(path);
      if (!fromNewerApp) tavo = await service.inspectTavoBackup(path);
    } catch (_) {
      // An unreadable backup fails the import itself, with the real error.
    } finally {
      if (mounted) setState(() => _isInspecting = false);
    }
    if (!mounted) return;
    final review = await _describe(path, fromNewerApp, tavo);
    while (true) {
      if (!mounted) return;
      final choice = await showBackupRestoreReview(
        context,
        review,
        // Nothing to save on a new install, or after a restore that has
        // already replaced part of it.
        offerBackup:
            !widget.fromOnboarding && !(_stopped?.dataTouched ?? false),
      );
      if (choice == BackupReviewChoice.restore) break;
      if (choice == null) {
        service.releaseInspectedTavo();
        return;
      }
      // Saved or not, the question comes back: the restore is still theirs
      // to start. This copy is for undoing the restore, so it keeps the keys.
      await _performExport(BackupPurpose.personal);
    }
    if (!mounted) return;

    final ext = path.split('.').last.toLowerCase();

    setState(() {
      _stopped = null;
      _isImporting = true;
      _importComplete = false;
      _hasReplaced = false;
      _importStage = 0;
      _importProgressText = 'backup_progress_preparing'.tr();
      _importCountText = '';
    });

    try {
      if (_importExtensions.contains(ext)) {
        setState(() {
          _importStage = 1;
          _importProgressText = 'backup_progress_reading'.tr();
        });
        final skipped = await service.importBackupFromFile(
          path,
          onProgress: (stage) {
            if (!mounted) return;
            setState(() {
              _importStage = (_importStage + 1).clamp(1, _totalStages - 1);
              _importProgressText = backupStageText(stage);
              _importCountText = '';
            });
          },
          onCount: (done, total) {
            if (!mounted) return;
            setState(() => _importCountText = '$done/$total');
          },
          onReplaced: () {
            if (mounted) setState(() => _hasReplaced = true);
          },
        );
        if (!mounted) return;
        setState(() {
          _skipped = skipped;
          _missingKeys = [
            for (final c in service.missingKeys)
              c.name.trim().isEmpty ? c.model : c.name.trim(),
          ];
          _importStage = _totalStages;
          _importComplete = true;
        });
      } else {
        throw FormatException('Unsupported file format: .$ext');
      }
    } on ImportCancelledException {
      _stop(cancelled: true);
    } on NothingToImportException catch (e) {
      _stop(cancelled: false, nothingToImport: true, error: '$e');
    } catch (e, st) {
      _stop(
        cancelled: false,
        reason: isOutOfSpace(e) ? 'backup_err_no_space'.tr() : null,
        error: '$e\n\n$st',
      );
    }
  }

  /// Leaves the progress page for one that says what state the data is in.
  void _stop({
    required bool cancelled,
    bool nothingToImport = false,
    String? reason,
    String? error,
  }) {
    if (!mounted) return;
    setState(() {
      _stopped = (
        cancelled: cancelled,
        // A pick that failed says nothing new about an earlier restore.
        dataTouched: _hasReplaced || (_stopped?.dataTouched ?? false),
        nothingToImport: nothingToImport,
        reason: reason,
        error: error,
      );
      _isImporting = false;
      _importComplete = false;
      _hasReplaced = false;
    });
  }

  Future<BackupReview> _describe(
    String path,
    bool fromNewerApp,
    TavoBackupInspection? tavo,
  ) async {
    FileStat? stat;
    try {
      stat = await File(path).stat();
    } on FileSystemException {
      // The restore itself reports a file it cannot read.
    }
    final found = stat != null && stat.type != FileSystemEntityType.notFound;
    return BackupReview(
      fileName: p.basename(path),
      bytes: found ? stat.size : null,
      modified: found ? stat.modified : null,
      fromNewerApp: fromNewerApp,
      tavo: tavo,
    );
  }

  Future<void> _cancelImport() async {
    final service = await ref.read(backupServiceProvider.future);
    service.cancelImport();
  }

  Future<void> _reloadApp({String? location}) async {
    if (widget.fromOnboarding) {
      await markOnboardingComplete();
    }
    await _restartApp(location: location);
  }

  Future<void> _restartApp({String? location}) async {
    if (!mounted) return;
    // On desktop Tools -> Backups, BackupScreen lives in a floating
    // DesktopWindow rather than a Navigator route; popping rootNav there
    // pops GoRouter's only shell page and blanks the app.
    if (!popDockedPage(context)) {
      final rootNav = Navigator.of(context, rootNavigator: true);
      if (rootNav.canPop()) {
        rootNav.pop();
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      GlazeApp.restartApp(location: location);
    });
  }
}
