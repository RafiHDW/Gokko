import 'dart:convert';

/// The JSON object in [text], for a change that writes the whole object back.
///
/// Throws a [FormatException] when there is something else in it: taken as
/// empty, it would be replaced by the few values the change adds.
Map<String, dynamic> decodeStoredVariables(String? text) {
  if (text == null || text.isEmpty) return <String, dynamic>{};
  final decoded = jsonDecode(text);
  if (decoded is Map) return Map<String, dynamic>.from(decoded);
  throw const FormatException('The stored variables are not a JSON object');
}
