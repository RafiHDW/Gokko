import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db/app_db.dart';
import '../db/repositories/api_config_repo.dart';
import '../diagnostics/app_log.dart';
import '../models/api_config.dart';
import 'backup/backup_cancel.dart';
import 'backup/backup_exporter.dart';
import 'backup/backup_storage.dart';
import 'backup/backup_sync_history.dart';
import 'backup/flutter_backup_importer.dart';
import 'backup/js_backup_importer.dart';
import 'backup/st_backup_importer.dart';
import 'backup/tavo_backup_importer.dart';
import 'credentials/connection_keys.dart';
import 'credentials/secret_migration.dart';
import 'image_storage_service.dart';

/// Decoded backup envelope routed to a specific importer.
enum BackupFormat { legacyJsonGlaze, flutterZip, sillyTavernZip, tavoZip }

class BackupService {
  /// Master switch for Tavo (`.tbk`) backup import. Turning it off hides the
  /// format in the UI and stops detection here, so a Tavo archive is rejected
  /// as an unsupported ZIP.
  ///
  /// Deliberately `final` rather than `const` so neither branch is treated as
  /// dead code by the analyzer.
  static final bool tavoImportEnabled = true;

  static const _zipMagic = [0x50, 0x4B, 0x03, 0x04];
  static const _legacyV1JsonGlazeMaxBytes = 4;

  final AppDatabase _db;
  final ImageStorageService _imageStorage;
  final _CancelFlag _cancelFlag = _CancelFlag();
  late final ImportCancellationToken _cancel = ImportCancellationToken.wrap(
    isCancelled: _cancelFlag.isCancelled,
    check: _cancelFlag.check,
  );

  BackupService(this._db, ImageStorageService _imageStorage)
    : _imageStorage = _imageStorage;

  /// Writes a backup and returns where, or '' when the reader cancelled.
  /// [includeApiKeys] has no default: without it the file is safe to share,
  /// with it anyone who has the file can use the keys.
  Future<String> exportBackup({required bool includeApiKeys}) => BackupExporter(
    _db,
    _imageStorage,
    includeApiKeys: includeApiKeys,
  ).export();

  /// Connections the last restore left without the key they need.
  List<ApiConfig> get missingKeys => _missingKeys;
  List<ApiConfig> _missingKeys = const [];

  /// Cancels an in-flight import. The importer checks the flag at every
  /// major stage (before each table wipe and between batches).
  void cancelImport() => _cancelFlag.cancel();

  /// Imports a backup from a file path. Streamed — the file is never read
  /// fully into memory.
  ///
  /// [onProgress] is called with a human-readable stage label.
  /// [onDetected] (optional) is called once with the detected format,
  /// useful for UI to show a stage-specific label.
  /// [onCount] (optional) reports how far the current stage is, where the
  /// importer can tell.
  /// [onReplaced] (optional) is called once the old library is gone for good.
  /// Until then a failure or a cancel leaves it as it was, and from then on a
  /// cancel is ignored.
  ///
  /// Returns what the backup held but could not be brought over, one line per
  /// item.
  Future<List<String>> importBackupFromFile(
    String filePath, {
    void Function(String stage)? onProgress,
    void Function(int done, int total)? onCount,
    void Function(BackupFormat format)? onDetected,
    void Function()? onReplaced,
  }) async {
    _cancelFlag.reset();
    // Flushed line by line: when the system kills the app halfway, the last
    // line of the log has to say which stage it was in.
    void log(String message) {
      AppLog.info('Restore: $message');
      AppLog.flush();
    }

    try {
      final megabytes = await File(filePath).length() / (1024 * 1024);
      log('${megabytes.toStringAsFixed(1)} MB');
      final skipped = await _import(
        filePath,
        onProgress: (stage) {
          log(stage);
          onProgress?.call(stage);
        },
        onCount: onCount,
        onDetected: (format) {
          log(format.name);
          onDetected?.call(format);
        },
        onReplaced: () {
          _cancelFlag.reset();
          onReplaced?.call();
        },
      );
      log('finished, ${skipped.length} skipped');
      return skipped;
    } on ImportCancelledException {
      log('cancelled');
      rethrow;
    } catch (e, st) {
      AppLog.error(describeBackupError(e), st, context: 'Restore failed');
      rethrow;
    }
  }

  Future<List<String>> _import(
    String filePath, {
    required void Function(String stage) onProgress,
    required void Function(BackupFormat format) onDetected,
    required void Function() onReplaced,
    void Function(int done, int total)? onCount,
  }) async {
    var skipped = const <String>[];
    _missingKeys = const [];
    final format = await _detectFormat(filePath);
    onDetected(format);
    switch (format) {
      case BackupFormat.sillyTavernZip:
        final result = await StBackupImporter(_db, _imageStorage, _cancel)
            .importFromFile(
              filePath,
              onProgress: onProgress,
              onReplaced: onReplaced,
            );
        skipped = result.errors;
        break;
      case BackupFormat.tavoZip:
        final data = await _takeInspectedTavo(filePath);
        final result = await TavoBackupImporter(_db, _imageStorage, _cancel)
            .importFromFile(
              filePath,
              data: data,
              onProgress: onProgress,
              onCount: onCount,
              onReplaced: onReplaced,
            );
        skipped = result.errors;
        break;
      case BackupFormat.flutterZip:
        final importer = FlutterBackupImporter(_db, _imageStorage, _cancel);
        await importer.importFromZipFile(
          filePath,
          onProgress: onProgress,
          onReplaced: onReplaced,
        );
        _missingKeys = importer.missingKeys;
        skipped = importer.skipped;
        break;
      case BackupFormat.legacyJsonGlaze:
        skipped = await _importLegacyJsonGlaze(
          filePath,
          onProgress: onProgress,
          onReplaced: onReplaced,
        );
        break;
    }
    if (format != BackupFormat.flutterZip) {
      _missingKeys = ConnectionKeys.missingKeys(
        await ApiConfigRepo(_db).getAll(),
      );
    }
    // What the file brought was written as plain text.
    await SecretMigration(_db).run();
    await _db.purgeRetiredAgenticMicroMemory();
    return skipped;
  }

  /// What [filePath] is and what of it will not come over, when it is a Tavo
  /// backup, so the UI can say so before the restore clears anything; null
  /// for any other file.
  ///
  /// The decoded backup is kept for the restore that follows, so it is not
  /// read twice; [releaseInspectedTavo] drops it when there is no restore.
  Future<TavoBackupInspection?> inspectTavoBackup(String filePath) async {
    releaseInspectedTavo();
    if (!tavoImportEnabled) return null;
    try {
      if (await _detectFormat(filePath) != BackupFormat.tavoZip) return null;
    } on FormatException {
      return null;
    }
    final stat = await File(filePath).stat();
    final data = await TavoBackupData.load(filePath);
    _inspectedTavo = (filePath, stat.size, stat.modified, data);
    return TavoBackupInspection.fromData(data);
  }

  /// Whether [filePath] is a Glaze backup written by a newer app version, so
  /// the UI can warn that part of it may be lost before the restore starts.
  Future<bool> isBackupFromNewerApp(String filePath) async {
    try {
      if (await _detectFormat(filePath) != BackupFormat.flutterZip) {
        return false;
      }
    } catch (_) {
      return false;
    }
    return FlutterBackupImporter.isFromNewerApp(filePath);
  }

  /// The backup [inspectTavoBackup] decoded last, with the size and time
  /// stamp of the file it was decoded from.
  (String, int, DateTime, TavoBackupData)? _inspectedTavo;

  void releaseInspectedTavo() => _inspectedTavo = null;

  /// The inspected backup when it is still the file at [filePath], unchanged;
  /// null otherwise. Released either way: a restore uses it once.
  Future<TavoBackupData?> _takeInspectedTavo(String filePath) async {
    final cached = _inspectedTavo;
    _inspectedTavo = null;
    if (cached == null) return null;
    final (path, size, modified, data) = cached;
    if (path != filePath) return null;
    final stat = await File(filePath).stat();
    return stat.size == size && stat.modified == modified ? data : null;
  }

  Future<BackupFormat> _detectFormat(String filePath) async {
    final raf = await File(filePath).open();
    try {
      final header = await raf.read(_legacyV1JsonGlazeMaxBytes);
      if (header.length >= 4 &&
          header[0] == _zipMagic[0] &&
          header[1] == _zipMagic[1] &&
          header[2] == _zipMagic[2] &&
          header[3] == _zipMagic[3]) {
        return await _detectZipFormat(filePath);
      }
      if (header.isNotEmpty && header[0] == 0x7B) {
        return BackupFormat.legacyJsonGlaze;
      }
      throw const FormatException('Unsupported backup file format');
    } finally {
      await raf.close();
    }
  }

  Future<BackupFormat> _detectZipFormat(String filePath) async {
    final input = InputFileStream(filePath);
    try {
      final archive = ZipDecoder().decodeStream(input);
      return formatOfArchive(archive) ??
          (throw const FormatException(
            'ZIP is neither a SillyTavern nor a Gokko or Glaze backup',
          ));
    } finally {
      await input.close();
    }
  }

  /// Which app's backup [archive] is, or null when it is none.
  static BackupFormat? formatOfArchive(Archive archive) {
    // Before the others: a Gokko backup carries plugin files under names
    // the user does not choose, which can look like another app's.
    if (_hasGlazeManifest(archive)) return BackupFormat.flutterZip;
    if (tavoImportEnabled && TavoBackupData.findDatabase(archive) != null) {
      return BackupFormat.tavoZip;
    }
    return StBackupImporter.rootOf(archive) == null
        ? null
        : BackupFormat.sillyTavernZip;
  }

  Future<List<String>> _importLegacyJsonGlaze(
    String filePath, {
    void Function(String stage)? onProgress,
    void Function()? onReplaced,
  }) async {
    onProgress?.call('Reading legacy backup...');
    final raf = await File(filePath).open();
    final builder = BytesBuilder(copy: false);
    try {
      const chunk = 1 << 20; // 1 MB
      while (true) {
        _cancel.check();
        final dst = Uint8List(chunk);
        final n = await raf.readInto(dst);
        if (n <= 0) break;
        if (n == chunk) {
          builder.add(dst);
        } else {
          builder.add(Uint8List.sublistView(dst, 0, n));
        }
      }
    } finally {
      await raf.close();
    }
    final bytes = builder.toBytes();
    onProgress?.call('Parsing legacy backup...');
    final jsonString = utf8.decode(bytes, allowMalformed: true);
    final data = jsonDecode(jsonString) as Map<String, dynamic>;
    onProgress?.call('Importing legacy backup...');
    final isGlazeBackup =
        data['_isGlazeBackup'] == true ||
        data.containsKey('tables') ||
        data.containsKey('characters');
    if (!isGlazeBackup) {
      throw const FormatException(
        'Legacy backup is not a valid Gokko or Glaze file. Please re-export from the source app.',
      );
    }
    if (data['_source'] == 'flutter') {
      // Old Glaze Flutter v1 monolith. Refused by policy — tell the user
      // to re-export from a v2 build.
      throw const FormatException(
        'Old Glaze backup format detected. Please re-export from the source app to continue.',
      );
    }
    final skipped = await JsBackupImporter(
      _db,
      _imageStorage,
      _cancel,
    ).import(data, onProgress: onProgress, onReplaced: onReplaced);
    await _deleteOrphanedSessions();
    await _applyPreferences(data);
    return skipped;
  }

  Future<void> _applyPreferences(Map<String, dynamic> data) async {
    final prefs = await SharedPreferences.getInstance();
    final prefsData = data['preferences'] as Map<String, dynamic>?;
    if (prefsData != null) {
      final themeKeys = prefs.getKeys().where(
        (k) => k.startsWith('gz_theme_') || k.startsWith('glaze_theme_'),
      );
      for (final k in themeKeys) {
        await prefs.remove(k);
      }
      for (final entry in prefsData.entries) {
        if (BackupSyncHistory.deviceLocal(entry.key)) continue;
        final v = entry.value;
        if (v is bool) {
          await prefs.setBool(entry.key, v);
        } else if (v is int) {
          await prefs.setInt(entry.key, v);
        } else if (v is double) {
          await prefs.setDouble(entry.key, v);
        } else if (v is String) {
          await prefs.setString(entry.key, v);
        }
      }
    }
    final lsData = data['localStorage'] as Map<String, dynamic>?;
    if (lsData != null) {
      final personaConnsRaw = lsData['gz_persona_connections'];
      if (personaConnsRaw != null) {
        try {
          final parsed = personaConnsRaw is String
              ? jsonDecode(personaConnsRaw) as Map<String, dynamic>
              : personaConnsRaw as Map<String, dynamic>;
          final conns = <String, dynamic>{
            'character': parsed['character'] ?? <String, dynamic>{},
            'chat': parsed['chat'] ?? <String, dynamic>{},
          };
          await prefs.setString('personaConnections', jsonEncode(conns));
        } catch (_) {}
      }
    }
  }

  static bool _hasGlazeManifest(Archive archive) {
    final entry = archive.findFile('manifest.json');
    if (entry == null) return false;
    try {
      final manifest = jsonDecode(utf8.decode(entry.readBytes()!));
      return manifest is Map &&
          (manifest['_isGlazeBackup'] == true ||
              manifest['schemaVersion'] is int);
    } catch (_) {
      return false;
    }
  }

  Future<void> _deleteOrphanedSessions() async {
    final charIds = (await _db.select(_db.characters).get())
        .map((r) => r.charId)
        .toSet();
    if (charIds.isEmpty) return;

    final sessions = await _db.select(_db.chatSessions).get();
    final orphanIds = sessions
        .where((s) => !charIds.contains(s.characterId))
        .map((s) => s.sessionId)
        .toList();
    if (orphanIds.isEmpty) return;

    await _db.transaction(() async {
      for (final sid in orphanIds) {
        await (_db.delete(
          _db.chatSessions,
        )..where((t) => t.sessionId.equals(sid))).go();
        await (_db.delete(
          _db.memoryBookRows,
        )..where((t) => t.sessionId.equals(sid))).go();
        await (_db.delete(
          _db.chatSummaries,
        )..where((t) => t.sessionId.equals(sid))).go();
      }
    });
  }
}

/// Cancellation flag shared between the service and importers.
class _CancelFlag {
  bool _cancelled = false;

  bool isCancelled() => _cancelled;

  void cancel() => _cancelled = true;

  void reset() => _cancelled = false;

  /// Throws [ImportCancelledException] if cancellation was requested.
  void check() {
    if (_cancelled) {
      throw const ImportCancelledException();
    }
  }
}
