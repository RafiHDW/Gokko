import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Where [readStoredRegexList] puts a value of [key] it could not read.
String unreadableRegexListKey(String key) => '${key}_unreadable';

/// The list of scripts stored under [key]. A value that is no list at all is
/// set aside under a key of its own before the next save replaces it.
Future<List<dynamic>> readStoredRegexList(
  SharedPreferences prefs,
  String key,
) async {
  final raw = prefs.getString(key);
  if (raw == null || raw.isEmpty) return const [];
  try {
    return jsonDecode(raw) as List;
  } catch (_) {
    await prefs.setString(unreadableRegexListKey(key), raw);
    return const [];
  }
}
