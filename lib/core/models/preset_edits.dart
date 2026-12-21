import 'dart:convert';

import 'package:collection/collection.dart';

import 'preset.dart';

/// [stored] with only the fields an editor changed: those that differ between
/// [before], the preset as the editor opened it, and [after], the preset as
/// the editor shows it now.
///
/// Every other field keeps its stored value, so a field the editor does not
/// know about, or one changed elsewhere while it was open, survives its save.
Preset applyPresetEdits(
  Preset stored, {
  required Preset before,
  required Preset after,
}) {
  const same = DeepCollectionEquality();
  final was = before.toJson();
  final edits = {
    for (final MapEntry(:key, :value) in after.toJson().entries)
      if (!same.equals(was[key], value)) key: value,
  };
  if (edits.isEmpty) return stored;
  return Preset.fromJson(
    jsonDecode(jsonEncode({...stored.toJson(), ...edits}))
        as Map<String, dynamic>,
  );
}
