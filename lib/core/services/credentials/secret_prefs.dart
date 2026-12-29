import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'credential_filter.dart';
import 'secret_box.dart';

/// Preferences that hold a login or a key. Read and write them only through
/// [getSecret] and [setSecret], so they are never stored as plain text where
/// the platform can prevent it.
extension SecretPrefs on SharedPreferences {
  /// Logins and keys: the whole value is sealed.
  static const logins = {
    'gz_sync_tokens',
    'gz_chub_api_key',
    'gz_janny_token',
    'gz_saucepan_token',
    'gz_cf_clearance_janitor',
    'gz_dc_user_token',
    'gz_dc_token',
    'gz_dc_device',
    'gz_imggen_api_key',
    'gz_embedding_key',
    'gz_swarm_token',
    'gz_images_openai_key',
    'gz_images_gemini_key',
    'gz_images_comfy_login',
    'gz_images_a1111_login',
    'gz_images_novelai_key',
    'gz_images_xai_key',
    'gz_images_openrouter_key',
    'gz_images_electronhub_key',
    'gz_images_routmy_key',
    'gz_images_naistera_key',
    'gz_images_tensorart_key',
    'gz_images_custom_key',
  };

  /// Settings documents (JSON) with a key among other fields: only the key
  /// is sealed, so a lost one does not take the settings along.
  static const documents = {'pipelineSettings', 'memorySettings'};

  static const all = {...logins, ...documents};

  /// The value of [key] in plain text; null when there is none or it cannot
  /// be opened on this device.
  String? getSecret(String key) {
    final raw = getString(key);
    if (raw == null) return null;
    return documents.contains(key)
        ? SecretBox.instance.openText(raw)
        : SecretBox.instance.open(raw);
  }

  Future<bool> setSecret(String key, String value) =>
      setString(key, sealedFor(key, value, getString(key)));

  /// [value] as it is stored under [key]. A key in [before] that cannot be
  /// opened, and that [value] therefore lacks, is kept.
  static String sealedFor(String key, String value, String? before) {
    final box = SecretBox.instance;
    if (!documents.contains(key)) return box.seal(value);
    final Object? json;
    try {
      json = jsonDecode(value);
    } on FormatException {
      return value;
    }
    var out = _sealFields('', json);
    if (before != null && box.holdsLocked(before)) {
      out = CredentialFilter.refill(key, out, jsonDecode(before));
    }
    final sealed = jsonEncode(out);
    return sealed == jsonEncode(json) ? value : sealed;
  }

  static Object? _sealFields(String name, Object? value) => switch (value) {
    Map() => {
      for (final e in value.entries)
        '${e.key}': _sealFields('${e.key}', e.value),
    },
    List() => [for (final e in value) _sealFields('', e)],
    String() when CredentialFilter.isSecretField(name) =>
      SecretBox.instance.seal(value),
    _ => value,
  };
}
