import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
// ignore: implementation_imports
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/shared/widgets/glaze_toast.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/services/backup/backup_cancel.dart';
import 'package:glaze_flutter/core/services/backup/library_replacement.dart';
import 'package:glaze_flutter/core/services/backup/tavo_backup_importer.dart';
import 'package:glaze_flutter/core/services/backup_service.dart';
import 'package:glaze_flutter/features/backup/backup_provider.dart';
import 'package:glaze_flutter/features/backup/backup_screen.dart';

import 'support.dart';

/// Hands the screen a file without opening a dialog.
class _Picker extends FilePickerPlatform {
  _Picker(this.path);

  final String path;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    dynamic Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
    bool cancelUploadOnWindowBlur = true,
  }) async =>
      FilePickerResult([PlatformFile(name: 'copy.glz', size: 3, path: path)]);
}

/// Records what the screen asks for; touches no data.
class _FakeBackups implements BackupService {
  final exports = <bool>[];
  @override
  List<ApiConfig> missingKeys = const [];
  var imports = 0;
  var released = 0;
  TavoBackupInspection? tavo;
  bool newer = false;

  void Function(String stage)? onStage;
  void Function()? onReplaced;
  Completer<List<String>> import = Completer();

  @override
  Future<String> exportBackup({required bool includeApiKeys}) async {
    exports.add(includeApiKeys);
    return 'C:/copies/glaze.glz';
  }

  @override
  Future<bool> isBackupFromNewerApp(String filePath) async => newer;

  @override
  Future<TavoBackupInspection?> inspectTavoBackup(String filePath) async =>
      tavo;

  @override
  void releaseInspectedTavo() => released++;

  @override
  void cancelImport() => import.completeError(const ImportCancelledException());

  @override
  Future<List<String>> importBackupFromFile(
    String filePath, {
    void Function(String stage)? onProgress,
    void Function(int done, int total)? onCount,
    void Function(BackupFormat format)? onDetected,
    void Function()? onReplaced,
  }) {
    imports++;
    onStage = onProgress;
    this.onReplaced = onReplaced;
    import = Completer();
    return import.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _FakeBackups backups;
  late Directory dir;

  setUpAll(setUpK8);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    backups = _FakeBackups();
    dir = Directory.systemTemp.createTempSync('k8_backup');
    final file = File('${dir.path}/my copy.glz')..writeAsStringSync('abc');
    file.setLastModifiedSync(DateTime(2026, 5, 4));
    FilePickerPlatform.instance = _Picker(file.path);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(412, 840),
    double textScale = 1,
    Brightness brightness = Brightness.dark,
    Locale locale = const Locale('en'),
    bool onboarding = false,
  }) => pumpK8(
    tester,
    BackupScreen(fromOnboarding: onboarding),
    overrides: [backupServiceProvider.overrideWith((ref) async => backups)],
    size: size,
    textScale: textScale,
    brightness: brightness,
    locale: locale,
  );

  testWidgets('every backup asks who it is for', (tester) async {
    await pump(tester);
    final before = (await SharedPreferences.getInstance()).getKeys();
    // The words that make each choice an informed one.
    expect(find.textContaining('Do not share it'), findsOneWidget);
    expect(find.textContaining('Leaves out your API keys'), findsOneWidget);
    await preview('backup-home-412');
    await tapText(tester, 'To share');
    expect(backups.exports, [false]);
    await tapText(tester, 'For me');
    expect(backups.exports, [false, true]);
    // Nothing is remembered between backups.
    expect((await SharedPreferences.getInstance()).getKeys(), before);
    await closeK8(tester);
  });

  testWidgets('a restore says which connections need their key', (
    tester,
  ) async {
    backups.missingKeys = const [
      ApiConfig(id: 'a', name: 'My OpenRouter'),
      ApiConfig(id: 'b', name: 'Work'),
    ];
    await pump(tester);
    await tapText(tester, 'Import backup');
    await tapText(tester, 'Replace and restore');
    backups.import.complete(const []);
    await settle(tester);
    expect(find.textContaining('My OpenRouter, Work'), findsOneWidget);
    expect(find.text('Add API keys'), findsOneWidget);
    await preview('backup-missing-keys-412');
    await closeK8(tester);
  });

  testWidgets('a restore names the file and waits for a yes', (tester) async {
    await pump(tester);
    await tapText(tester, 'Import backup');
    expect(find.text('my copy.glz'), findsOneWidget);
    await preview('backup-review-412');
    await tapText(tester, 'Cancel');
    expect(backups.imports, 0);
    expect(backups.released, 1);

    // Saving first leads back to the same question.
    await tapText(tester, 'Import backup');
    await tapText(tester, 'Back up the current data first');
    // The copy that undoes the restore keeps the keys.
    expect(backups.exports, [true]);
    expect(backups.imports, 0);
    expect(find.text('my copy.glz'), findsOneWidget);
    // The "backup saved" toast sits over the sheet's buttons; close it.
    GlazeToast.hide();
    await settle(tester);

    await tapText(tester, 'Replace and restore');
    expect(backups.imports, 1);
    expect(find.text('Cancel'), findsOneWidget);
    backups.onStage!('Importing characters...');
    await settle(tester);
    expect(find.text('Cancel'), findsOneWidget);
    backups.onReplaced!();
    await settle(tester);
    expect(find.text('Cancel'), findsNothing);
    expect(find.textContaining('Keep the app open'), findsOneWidget);
    await preview('backup-progress-412');
    backups.import.complete(['Character a.png: broken']);
    await settle(tester);
    expect(find.text('Restore Complete'), findsOneWidget);
    expect(find.textContaining('1 item in the file'), findsOneWidget);
    await preview('backup-done-412');
    await tapText(tester, 'Show what was skipped');
    expect(find.textContaining('a.png: broken'), findsOneWidget);
    await closeK8(tester);
  });

  testWidgets('a stopped restore says what state the data is in', (
    tester,
  ) async {
    await pump(tester);
    await tapText(tester, 'Import backup');
    await tapText(tester, 'Replace and restore');
    await tapText(tester, 'Cancel');
    expect(find.text('Nothing in the app was changed.'), findsOneWidget);

    await tapText(tester, 'Choose a file');
    await tapText(tester, 'Replace and restore');
    backups.onStage!('Clearing existing data...');
    backups.import.completeError(const FormatException('cut short'));
    await settle(tester);
    expect(find.text('Nothing in the app was changed.'), findsOneWidget);

    await tapText(tester, 'Choose a file');
    await tapText(tester, 'Replace and restore');
    backups.import.completeError(const NothingToImportException());
    await settle(tester);
    expect(find.textContaining('could not read anything'), findsOneWidget);

    await tapText(tester, 'Choose a file');
    await tapText(tester, 'Replace and restore');
    backups.onReplaced!();
    backups.import.completeError(const FormatException('cut short'));
    await settle(tester);
    expect(find.textContaining('already been replaced'), findsOneWidget);
    expect(find.text('Reload'), findsOneWidget);
    await preview('backup-failed-412');
    // What is left is not worth saving over a good copy.
    await tapText(tester, 'Choose a file');
    expect(find.text('Back up the current data first'), findsNothing);
    await closeK8(tester);
  });

  testWidgets('a Tavo backup lists what it does not bring', (tester) async {
    backups.tavo = const TavoBackupInspection(
      info: TavoBackupInfo(appVersion: '9.9', databaseFormat: 7),
      skipped: [
        TavoSkipped(TavoSkippedKind.groupChats, names: ['The caravan']),
        TavoSkipped(TavoSkippedKind.attachments, count: 4),
      ],
    );
    await pump(tester);
    await tapText(tester, 'Import backup');
    expect(find.textContaining('Tavo 9.9'), findsOneWidget);
    expect(find.textContaining('The caravan'), findsOneWidget);
    expect(find.textContaining('message attachments: 4'), findsOneWidget);
    await preview('backup-tavo-412');
    await closeK8(tester);
  });

  testWidgets('it holds on a small phone, large text and desktop', (
    tester,
  ) async {
    for (final (name, size, scale, light, ru) in [
      ('320', k8Sizes[0], 1.0, false, false),
      ('1280', k8Sizes[2], 1.0, false, false),
      ('ru-light-2x', k8Sizes[1], 2.0, true, true),
    ]) {
      await pump(
        tester,
        size: size,
        textScale: scale,
        brightness: light ? Brightness.light : Brightness.dark,
        locale: Locale(ru ? 'ru' : 'en'),
      );
      expect(tester.takeException(), isNull);
      await preview('backup-home-$name');
      await closeK8(tester);
    }
  });
}
