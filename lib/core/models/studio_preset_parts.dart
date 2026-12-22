import 'dart:convert';

import 'studio_agent_codec.dart';
import 'studio_preset_codec.dart';

/// The parts of a Studio preset this build cannot read, such as those a newer
/// version of the app wrote.
///
/// [StudioPresetCodec.decodePreset] answers them with blanks. A copy another
/// device reads carries them as raw JSON under [key], next to the blanks, so
/// that versions that do not know [key] still get a preset they can read.
abstract final class StudioPresetParts {
  static const key = 'unreadableParts';

  static final Map<String, void Function(Object? value)> _readers = {
    'blocks': (value) => value as List,
    'agents': (value) => StudioAgentCodec.decodeAgentsJson(jsonEncode(value)),
    'agentEnabled': (value) => value as Map,
    'runtime': (value) => StudioPresetCodec.checkRuntimeJson(jsonEncode(value)),
  };

  static Iterable<String> get names => _readers.keys;

  static bool isReadable(String name, Object? value) {
    try {
      _readers[name]!(value);
      return true;
    } on Object {
      return false;
    }
  }

  /// The parts of [json] this build cannot read. One that is left out is not
  /// among them.
  static Map<String, Object?> unreadableIn(Map<String, dynamic> json) => {
    for (final name in names)
      if (json[name] case final value? when !isReadable(name, value))
        name: value,
  };

  /// [json] with what it carries under [key] in the place it belongs.
  static Map<String, dynamic> inPlace(Map<String, dynamic> json) => {
    for (final e in json.entries)
      if (e.key != key) e.key: e.value,
    if (json[key] case final Map<dynamic, dynamic> parts)
      for (final name in names) name: ?parts[name],
  };
}
