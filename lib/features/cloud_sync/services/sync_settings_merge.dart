import 'dart:convert';

import '../../../core/services/credentials/credential_filter.dart';
import '../sync_models.dart';
import 'sync_serialization.dart';
import 'synced_settings.dart';

/// Combines the settings of two devices one by one.
///
/// They travel as one entry, so without this a theme picked on the phone would
/// undo a sort order picked on the laptop. Each setting is compared with the
/// value both sides last held. One changed on both sides stays as it is here,
/// or takes the cloud's, as the caller says. Without a common value (the first
/// sync) the cloud's counts, and collections are added together.
class SyncSettingsMerge {
  static const _stateKey = 'settings';
  static final _entryKey = entryKey('local_storage', 'local_storage');

  /// Hash of each setting both sides last held.
  Map<String, String> _bases = {};

  void load(SyncManifest previous) {
    final state = previous.localState[_stateKey];
    // Without the entry (a cleared history), nothing is agreed on either.
    _bases = state is Map && previous.entries.containsKey(_entryKey)
        ? {for (final e in state.entries) '${e.key}': '${e.value}'}
        : {};
  }

  Map<String, dynamic> saveInto(Map<String, dynamic> localState) => {
    ...localState,
    _stateKey: _bases,
  };

  /// [payload] is in the cloud now.
  void uploaded(Map<String, dynamic> payload) => _bases = _hashes(payload);

  /// The payload to store here for the file [cloud], and whether something of
  /// [here] stays that the cloud does not have.
  ({Map<String, dynamic> payload, bool keptLocal}) merge({
    required Map<String, dynamic> here,
    required Map<String, dynamic> cloud,
    required bool keepBothChanged,
  }) {
    final mine = _flatten(here);
    final theirs = _flatten(cloud);
    // A version that does not know them says nothing about these settings.
    final knowsSettings = cloud[SyncedSettings.payloadKey] is Map;
    final knowsLayout = cloud[SyncSerialization.chatLayoutKey] is Map;
    final out = <String, Object?>{};
    var keptLocal = false;
    for (final key in {...theirs.keys, ...mine.keys}) {
      final has = theirs.containsKey(key);
      final local = _hash(key, mine[key]);
      final remote = _hash(key, theirs[key]);
      final base = _bases[key];
      final bool takeCloud;
      if (local == remote) {
        // At most a credential differs, and nothing says whose is newer.
        final name = key.split(_sep).last;
        takeCloud =
            has &&
            (!keepBothChanged ||
                !CredentialFilter.holdsCredentials(name, mine[key]));
        out[key] = takeCloud ? theirs[key] : mine[key];
        continue;
      }
      if (!has &&
          !_isKnown(key, settings: knowsSettings, layout: knowsLayout)) {
        takeCloud = false;
      } else if (!has && base == null) {
        // The layout has always been taken over as a whole.
        takeCloud =
            !keepBothChanged && key.startsWith(SyncSerialization.chatLayoutKey);
      } else if (base == null) {
        takeCloud = true;
      } else if (remote == base) {
        takeCloud = false;
      } else if (local == base) {
        takeCloud = true;
      } else {
        takeCloud = !keepBothChanged;
      }
      if (takeCloud) {
        out[key] = theirs[key];
      } else {
        out[key] = mine[key];
        keptLocal = true;
      }
    }
    _bases = _hashes(cloud);
    return (payload: _build(out, cloud, here), keptLocal: keptLocal);
  }

  static bool _isKnown(
    String key, {
    required bool settings,
    required bool layout,
  }) => switch (key.split(_sep).first) {
    SyncedSettings.payloadKey => settings,
    SyncSerialization.chatLayoutKey => layout,
    // A newer version may have dropped it, an older one never had it.
    _ => false,
  };

  // ── One value per setting ──

  static const _sep = '\u0001';

  /// Marks what [_flatten] took apart, so that [_build] can put it back.
  static const _object = 'o:';
  static const _list = 'l:';
  static const _order = '#order';

  /// Lists of things with an id, each of them compared on its own.
  static const _lists = {
    SyncSerialization.globalRegexScriptsKey,
    SyncSerialization.studioRegexScriptsKey,
    'summaryCustomPrompts',
    'summaryCustomMergePrompts',
    'summaryCustomShortenPrompts',
  };

  /// Objects whose parts are settings, or connections, of their own.
  static const _objects = {
    'globalVars',
    'personaConnections',
    'presetConnections',
    'lorebookSettings',
    'summaryPromptSelection',
    'summaryPreamble',
    'summaryCompaction',
    'gz_image_gen',
  };

  static Map<String, Object?> _flatten(Map<String, dynamic> payload) {
    final out = <String, Object?>{};
    for (final MapEntry(:key, :value) in payload.entries) {
      if (key.startsWith('__')) continue;
      switch (key) {
        case SyncSerialization.keylessPipelineSettingsKey:
          out[SyncSerialization.pipelineSettingsKey] = value;
        case SyncSerialization.appSettingsKey ||
                SyncSerialization.chatLayoutKey ||
                SyncedSettings.payloadKey
            when value is Map:
          for (final e in value.entries) {
            _flattenValue('$key$_sep${e.key}', '${e.key}', e.value, out);
          }
        default:
          _flattenValue(key, key, value, out);
      }
    }
    return out;
  }

  static void _flattenValue(
    String path,
    String name,
    Object? value,
    Map<String, Object?> out,
  ) {
    if (value is String && (_lists.contains(name) || _objects.contains(name))) {
      final Object? json;
      try {
        json = jsonDecode(value);
      } on FormatException {
        out[path] = value;
        return;
      }
      if (json is List && _lists.contains(name) && _allHaveIds(json)) {
        out['$path$_sep$_list$_order'] = [for (final e in json) e['id']];
        for (final item in json) {
          out['$path$_sep$_list${item['id']}'] = item;
        }
        return;
      }
      if (json is Map && _objects.contains(name)) {
        void add(String at, Map<dynamic, dynamic> object) {
          for (final e in object.entries) {
            final next = '$at$_sep$_object${e.key}';
            final inner = e.value;
            if (inner is Map && inner.isNotEmpty) {
              add(next, inner);
            } else if (inner is! Map) {
              out[next] = inner;
            }
          }
        }

        add(path, json);
        return;
      }
    }
    out[path] = value;
  }

  static bool _allHaveIds(List<dynamic> list) {
    final ids = <String>{};
    return list.every((e) {
      final id = e is Map ? e['id'] : null;
      return id is String && id.isNotEmpty && id != _order && ids.add(id);
    });
  }

  /// The payload [values] are the settings of. A setting one side has and the
  /// outcome lacks comes out as null, which removes it.
  static Map<String, dynamic> _build(
    Map<String, Object?> values,
    Map<String, dynamic> cloud,
    Map<String, dynamic> here,
  ) {
    final top = <String, dynamic>{};
    // Text built from parts: path to its object or list.
    final objects = <String, Map<String, dynamic>>{};
    final lists = <String, Map<String, dynamic>>{};
    final orders = <String, List<Object?>>{};

    void put(String path, Object? value) {
      final parts = path.split(_sep);
      if (parts.length == 1) {
        top[path] = value;
      } else {
        (top[parts[0]] ??= <String, dynamic>{})[parts[1]] = value;
      }
    }

    for (final MapEntry(key: path, :value) in values.entries) {
      final parts = path.split(_sep);
      final split = parts.indexWhere(
        (p) => p.startsWith(_object) || p.startsWith(_list),
      );
      if (split <= 0) {
        put(path, value);
        continue;
      }
      final owner = parts.sublist(0, split).join(_sep);
      if (parts[split].startsWith(_list)) {
        final id = parts[split].substring(_list.length);
        final items = lists[owner] ??= {};
        if (id == _order) {
          orders[owner] = value is List ? value : const [];
        } else if (value != null) {
          items[id] = value;
        }
        continue;
      }
      var at = objects[owner] ??= {};
      if (value == null) continue;
      for (final part in parts.sublist(split, parts.length - 1)) {
        at =
            (at[part.substring(_object.length)] ??= <String, dynamic>{})
                as Map<String, dynamic>;
      }
      at[parts.last.substring(_object.length)] = value;
    }
    for (final e in objects.entries) {
      put(e.key, jsonEncode(e.value));
    }
    for (final e in lists.entries) {
      final order = orders[e.key] ?? const [];
      put(
        e.key,
        jsonEncode([
          for (final id in order) ?e.value[id],
          for (final item in e.value.entries)
            if (!order.contains(item.key)) item.value,
        ]),
      );
    }
    return {'__localStorage': true, ...top};
  }

  // ── Comparing ──

  static Map<String, String> _hashes(Map<String, dynamic> payload) => {
    for (final e in _flatten(payload).entries) e.key: _hash(e.key, e.value),
  };

  /// Without credentials: whether they are synced can differ between devices.
  static String _hash(String path, Object? value) {
    if (value == null) return '';
    final name = path.split(_sep).last;
    return SyncSerialization.computeSyncHash(
      value is String ? CredentialFilter.strip(name, value) : value,
    ).substring(0, 16);
  }
}
