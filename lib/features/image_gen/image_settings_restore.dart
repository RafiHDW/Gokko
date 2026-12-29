import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/credentials/credential_filter.dart';
import 'image_gen_settings.dart';
import 'image_service.dart';

/// The picture settings [backup] as they may be restored here.
///
/// A key [carried] by the backup comes with its address. One that is only on
/// this device keeps its own: the file may be somebody else's, and that key
/// would go to an address of theirs.
String restoredImageSettings(
  String backup,
  SharedPreferences prefs, {
  required Map<String, dynamic> carried,
}) {
  final json = _object(backup);
  if (json == null) return backup;
  final mine = _object(prefs.getString(ImageGenSettingsNotifier.settingsKey));
  for (final service in ImageService.values.where((s) => s.hasAddress)) {
    if (carried.containsKey(service.keyPref)) continue;
    if ((prefs.getString(service.keyPref) ?? '').isEmpty) continue;
    final restored = _of(service, json);
    if (restored == null) continue;
    final here = _of(service, mine) ?? const {};
    String origin(Map<dynamic, dynamic> at) =>
        CredentialFilter.originOf('${at['endpoint'] ?? service.endpoint}');
    if (origin(restored) == origin(here)) continue;
    for (final field in const ['endpoint', 'api', 'model']) {
      restored.remove(field);
      if (here[field] case final value?) restored[field] = value;
    }
  }
  return jsonEncode(json);
}

/// Where [service] is in the settings [json]. SwarmUI is at the top.
Map<dynamic, dynamic>? _of(ImageService service, Map<String, dynamic>? json) =>
    service == ImageService.swarm
    ? json
    : switch (json?['services']) {
        final Map<dynamic, dynamic> services =>
          switch (services[service.name]) {
            final Map<dynamic, dynamic> connection => connection,
            _ => null,
          },
        _ => null,
      };

Map<String, dynamic>? _object(String? raw) {
  if (raw == null) return null;
  try {
    final json = jsonDecode(raw);
    return json is Map<String, dynamic> ? json : null;
  } on FormatException {
    return null;
  }
}
