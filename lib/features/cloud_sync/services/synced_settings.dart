import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/services/credentials/credential_filter.dart';
import '../../../core/services/credentials/secret_prefs.dart';

/// The preferences that travel with the `local_storage` entry under
/// [payloadKey]: what the user chose anywhere in the app that is not already
/// an entry, or part of the payload, of its own.
///
/// Left out on purpose is what belongs to one device: window and panel sizes,
/// logins, what was asked or shown once, counters, the scene backgrounds drawn
/// here, and the sync's own state.
abstract final class SyncedSettings {
  static const payloadKey = 'settings';

  static const _keys = {
    // What is selected.
    'activePresetId',
    'activePersonaId',
    'activeApiConfigId',
    'activeEmbeddingConfigId',
    'theme_active_preset',
    'theme_follow_system',
    'theme_light_preset',
    'theme_dark_preset',
    // Connected to characters and chats, and variables.
    'personaConnections',
    'presetConnections',
    'globalVars',
    // Order of the lists.
    'presetOrder',
    'presetListSortMode',
    'presetListManualOrder',
    'apiPresetListSortMode',
    'apiPresetListManualOrder',
    'personaListSortMode',
    'personaListManualOrder',
    'lorebookListSortMode',
    'lorebookListManualOrder',
    'themePresetListSortMode',
    'themePresetListManualOrder',
    // Memory, summaries, lorebooks, pictures.
    'memorySettings',
    'lorebookSettings',
    'summaryCompaction',
    'summaryPromptSelection',
    'summaryPreamble',
    'summaryCustomPrompts',
    'summaryCustomMergePrompts',
    'summaryCustomShortenPrompts',
    _imageGen,
    'feature_studio_enabled',
    'gz_recent_models',
    'themeEditorCustomColorHistory',
    // The catalogue.
    'gz_catalog_provider',
    'gz_catalog_enabled',
    'gz_disabled_third_party_providers',
    'gz_blur_nsfw_images',
  };
  static const _prefixes = ['gz_catalog_filters_', 'gz_catalog_sort_'];

  static const _imageGen = 'gz_image_gen';

  /// Where an image service is, seen from one device. SwarmUI's is at the top
  /// of the settings, the others are each under their name in [_imageServices].
  static const _imageAddress = 'endpoint';
  static const _imageServices = 'services';

  static bool holds(String key) =>
      _keys.contains(key) || _prefixes.any(key.startsWith);

  /// The settings as they are uploaded; null when none was ever changed, so
  /// an untouched install keeps the hash it had before these were synced.
  static Map<String, dynamic>? read(
    SharedPreferences prefs, {
    required bool includeKeys,
  }) {
    final out = <String, dynamic>{};
    for (final key in prefs.getKeys().where(holds).toList()..sort()) {
      var value = SecretPrefs.documents.contains(key)
          ? prefs.getSecret(key)
          : prefs.get(key);
      if (key == _imageGen && value is String) {
        value = _withAddresses(value, null);
      }
      out[key] = switch (value) {
        null => null,
        final List<Object?> list => [for (final e in list) '$e'],
        final String text when !includeKeys => CredentialFilter.strip(
          key,
          text,
        ),
        _ => value,
      };
      if (out[key] == null) out.remove(key);
    }
    return out.isEmpty ? null : out;
  }

  /// Stores pulled [settings]. A null value removes the setting here; one that
  /// is not mentioned stays as it is.
  static Future<void> apply(
    SharedPreferences prefs,
    Map<String, dynamic> settings,
  ) async {
    for (final MapEntry(:key, :value) in settings.entries) {
      if (!holds(key)) continue;
      switch (value) {
        case null:
          await prefs.remove(key);
        case final bool on:
          await prefs.setBool(key, on);
        case final int number:
          await prefs.setInt(key, number);
        case final double number:
          await prefs.setDouble(key, number);
        case final List<dynamic> list:
          await prefs.setStringList(key, [for (final e in list) '$e']);
        case final String text when key == _imageGen:
          final mine = prefs.getString(key);
          await prefs.setString(
            key,
            _withAddresses(_refill(key, text, mine), mine),
          );
        case final String text when SecretPrefs.documents.contains(key):
          await prefs.setSecret(key, _refill(key, text, prefs.getSecret(key)));
        case final String text:
          final mine = prefs.get(key);
          await prefs.setString(
            key,
            _refill(key, text, mine is String ? mine : null),
          );
      }
    }
  }

  static String _refill(String key, String incoming, String? local) =>
      CredentialFilter.refill(key, incoming, local)! as String;

  static Map<String, dynamic>? _object(String? raw) {
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      return json is Map<String, dynamic> ? json : null;
    } on FormatException {
      return null;
    }
  }

  /// The image settings [raw] with the addresses of [local], or none. A service
  /// [raw] does not know stays as it is in [local].
  static String _withAddresses(String raw, String? local) {
    final json = _object(raw);
    if (json == null) return raw;
    final mine = _object(local);
    final services = json[_imageServices];
    final myServices = mine?[_imageServices];
    return jsonEncode({
      ..._at(json, mine),
      if (services is Map || myServices is Map)
        _imageServices: {
          if (myServices is Map) ...myServices,
          if (services is Map)
            for (final MapEntry(:key, :value) in services.entries)
              key: value is Map
                  ? _at(value, myServices is Map ? myServices[key] : null)
                  : value,
        },
    });
  }

  static Map<String, dynamic> _at(Map<dynamic, dynamic> service, Object? mine) {
    final address = mine is Map ? mine[_imageAddress] : null;
    return {
      for (final MapEntry(:key, :value) in service.entries)
        if (key != _imageAddress) '$key': value,
      _imageAddress: ?address,
    };
  }
}
