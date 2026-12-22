import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../shared/theme/theme_preset.dart';
import '../../../shared/theme/theme_preset_storage.dart';
import '../../db/app_db.dart';
import '../image_storage_service.dart';
import 'backup_helpers.dart';

class JsPresetImporter extends BackupHelpers {
  final AppDatabase db;
  final ImageStorageService imageStorage;

  /// What could not be brought over, for the end of the restore.
  final List<String> skipped = [];

  JsPresetImporter(this.db, this.imageStorage);

  Future<void> importPresets(
    Map<String, dynamic> kv,
    Map<String, dynamic> ls,
  ) async {
    final presetList = <Map<String, dynamic>>[];

    for (final source in [kv, ls]) {
      final sillyCradleRaw = source['silly_cradle_presets'];
      if (sillyCradleRaw == null) continue;

      Map<String, dynamic> presetsMap;
      if (sillyCradleRaw is String) {
        try {
          presetsMap = jsonDecode(sillyCradleRaw) as Map<String, dynamic>;
        } catch (_) {
          continue;
        }
      } else if (sillyCradleRaw is Map<String, dynamic>) {
        presetsMap = sillyCradleRaw;
      } else {
        continue;
      }

      var inner = presetsMap['presets'];
      if (inner is Map<String, dynamic>) {
        for (final entry in inner.entries) {
          if (entry.value is Map<String, dynamic>) {
            presetList.add(entry.value as Map<String, dynamic>);
          }
        }
      } else if (inner is List) {
        for (final p in inner) {
          if (p is Map<String, dynamic>) presetList.add(p);
        }
      } else {
        for (final entry in presetsMap.entries) {
          final v = entry.value;
          if (v is Map<String, dynamic> && v.containsKey('name')) {
            presetList.add(v);
          }
        }
      }
    }

    if (presetList.isEmpty) return;

    for (final presetJson in presetList) {
      try {
        final preset = mapJsPreset(presetJson);
        await db
            .into(db.presets)
            .insertOnConflictUpdate(
              PresetsCompanion.insert(
                presetId: preset.id,
                name: preset.name,
                dataJson: jsonEncode(preset.toJson()),
              ),
            );
      } catch (e) {
        skipped.add('Preset ${presetJson['name']}: $e');
      }
    }
  }

  Future<void> importTheme(
    Map<String, dynamic> ls,
    Map<String, dynamic> kv,
  ) async {
    final prefs = await SharedPreferences.getInstance();

    final themeState = ls['gz_theme_state'];
    if (themeState is String) {
      try {
        final theme = jsonDecode(themeState) as Map<String, dynamic>;
        final accent = theme['accent'] as String?;
        if (accent != null && accent.isNotEmpty) {
          final clean = accent.replaceFirst('#', '');
          await prefs.setString('theme_accent', clean);
        }
        final isDark = theme['dark'] as bool?;
        if (isDark != null) {
          await prefs.setInt('theme_mode', isDark ? 2 : 0);
        }
        final chatLayout = theme['chatLayout'] as String?;
        if (chatLayout != null && chatLayout.isNotEmpty) {
          await prefs.setString('chatLayout', chatLayout);
        }
      } catch (_) {}
    }

    final presetsRaw = ls['gz_theme_presets'] ?? kv['gz_theme_presets'];
    List<dynamic>? presetsList;
    if (presetsRaw is String) {
      try {
        presetsList = jsonDecode(presetsRaw) as List<dynamic>;
      } catch (_) {}
    } else if (presetsRaw is List) {
      presetsList = presetsRaw;
    }

    if (presetsList == null || presetsList.isEmpty) return;

    final activeId =
        (ls['gz_theme_active_preset'] ??
                kv['gz_theme_active_preset'] ??
                'default')
            .toString();
    final storage = await ThemePresetStorage.create();
    final compat = storage.savedChoices;
    final imported = <ThemePreset>[];

    for (final p in presetsList) {
      if (p is! Map<String, dynamic>) continue;
      try {
        final preset = compat.decode(p);
        imported.add(preset);
      } catch (e) {
        skipped.add('Theme ${p['name']}: $e');
      }
    }

    if (imported.isNotEmpty) {
      await storage.saveAll(imported);

      final active = imported.firstWhere(
        (p) => p.id == activeId,
        orElse: () => imported.first,
      );
      await storage.setActive(active.id);

      final accent = active.accentColor;
      if (accent.isNotEmpty) {
        final clean = accent.replaceFirst('#', '');
        await prefs.setString('theme_accent', clean);
      }
    }
  }
}
