import 'dart:convert';

/// Takes credentials out of settings that leave the device without keys, and
/// puts this device's own back when such settings arrive.
///
/// The one place that decides what a credential is: "To share" backups and
/// cloud sync with keys off both go through it, so they cannot disagree.
///
/// What it takes out leaves a gap in the same place (an empty string, null,
/// or an extra request parameter that is switched off). [strip] of something
/// already stripped changes nothing, so two devices holding the same
/// settings with different keys produce the same bytes.
abstract final class CredentialFilter {
  // ── Names ───────────────────────────────────────────────────────────────

  static String _norm(String name) =>
      name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  static const _secretSuffixes = [
    'apikey',
    'apisecret',
    'accesskey',
    'secretkey',
    'privatekey',
    'accesstoken',
    'refreshtoken',
    'authtoken',
    'sessiontoken',
    'bearertoken',
    'clientsecret',
    'password',
    'passphrase',
  ];

  static const _secretNames = {
    'idtoken',
    'usertoken',
    'devicetoken',
    'token',
    'secret',
    'authorization',
    'cookie',
    'cookies',
    'credential',
    'credentials',
    'bearer',
  };

  /// Whether a field holds a credential: `apiKey`, `generationApiKey`,
  /// `refresh_token`... `maxTokens`, `tokenizer` or a lorebook entry's
  /// `keys` are not credentials.
  static bool isSecretField(String name) {
    final n = _norm(name);
    return _secretNames.contains(n) || _secretSuffixes.any(n.endsWith);
  }

  /// A list of `{key, value, enabled}` added to requests by the user.
  static bool _isParameters(String name) =>
      _norm(name).contains('requestparameters');

  /// Free text or a map merged into requests: nothing says which part is a
  /// credential, so all of it is treated as one.
  static bool _isRequestExtras(String name) {
    final n = _norm(name);
    return n.endsWith('headers') ||
        n.endsWith('includebody') ||
        n.endsWith('extrabody');
  }

  static bool _isAddress(String name) {
    final n = _norm(name);
    return const [
      'endpoint',
      'url',
      'uri',
      'proxy',
      'host',
      'server',
    ].any(n.endsWith);
  }

  // ── Values ──────────────────────────────────────────────────────────────

  static final _keyPrefix = RegExp(
    r'(?:^|[^A-Za-z0-9])(?:sk|pk|rk|xai|gsk|hf|ghp|key|nvapi|tgp)[-_]'
    r'[A-Za-z0-9_-]{8,}|AIza[A-Za-z0-9_-]{16,}|eyJ[A-Za-z0-9_-]{16,}',
  );
  static final _scheme = RegExp(
    r'\b(?:bearer|basic)\s+\S',
    caseSensitive: false,
  );
  static final _longRun = RegExp(r'[A-Za-z0-9_]{32,}');

  /// Whether [value] looks like a key whatever it is called.
  static bool looksSecret(String value) =>
      _keyPrefix.hasMatch(value) ||
      _scheme.hasMatch(value) ||
      _longRun.hasMatch(value);

  /// Request parameters whose text values are ordinary options. The text of
  /// any other parameter is treated as a credential: its name is the user's.
  static const _plainParameters = {
    'effort',
    'format',
    'reasoning',
    'reasoningeffort',
    'reasoningformat',
    'responseformat',
    'servicetier',
    'thinking',
    'thinkinglevel',
    'type',
    'verbosity',
    'summary',
    'provider',
    'order',
    'only',
    'ignore',
    'sort',
    'route',
    'transforms',
    'quantizations',
    'datacollection',
    'model',
    'models',
    'plugins',
    'stop',
    'toolchoice',
    'truncation',
    'include',
    'modalities',
    'mode',
    'category',
    'threshold',
    'safetysettings',
    'cachecontrol',
    'ttl',
    'chattemplatekwargs',
    'samplers',
    'samplerorder',
    'grammar',
  };

  static bool _parameterIsSecret(String key, String value) {
    if (value.trim().isEmpty) return false;
    if (isSecretField(key)) return true;
    Object? parsed;
    try {
      parsed = jsonDecode(value);
    } on FormatException {
      parsed = value;
    }
    return _leafIsSecret(key, parsed);
  }

  static bool _leafIsSecret(String name, Object? value) => switch (value) {
    String() =>
      value.isNotEmpty &&
          (!_plainParameters.contains(_norm(name)) || looksSecret(value)),
    Map() => value.entries.any(
      (e) =>
          (isSecretField('${e.key}') &&
              e.value != null &&
              e.value is! bool &&
              e.value != '') ||
          _leafIsSecret('${e.key}', e.value),
    ),
    List() => value.any((e) => _leafIsSecret(name, e)),
    _ => false,
  };

  // ── Addresses ───────────────────────────────────────────────────────────

  static final _url = RegExp(
    r'^(\s*(?:[A-Za-z][A-Za-z0-9+.-]*://)?)(?:([^/?#@]*)@)?([^?#]*)(\?[^#]*)?(#.*)?$',
    dotAll: true,
  );

  static const _plainQuery = {
    'apiversion',
    'version',
    'alt',
    'beta',
    'stream',
    'format',
  };

  /// [url] without credentials: no user name and password, no path segment
  /// that is a key, and query values only of parameters known to be harmless.
  static String stripUrl(String url, {Set<String>? removed}) {
    final m = _url.firstMatch(url);
    if (m == null || !_isWebAddress(m)) return url;
    final userInfo = m[2];
    if (userInfo != null && userInfo.isNotEmpty) {
      removed?.add(userInfo);
      for (final part in userInfo.split(':')) {
        if (part.isNotEmpty) removed?.add(part);
      }
    }
    final parts = m[3]!.split('/');
    final cloudflare = parts.first.endsWith('cloudflare.com');
    final path = <String>[parts.first];
    for (final segment in parts.skip(1)) {
      if (_segmentIsSecret(segment, cloudflare: cloudflare)) {
        removed?.add(segment);
      } else {
        path.add(segment);
      }
    }
    var query = m[4] ?? '';
    if (query.length > 1) {
      query =
          '?${query.substring(1).split('&').map((pair) {
            final i = pair.indexOf('=');
            final name = i < 0 ? '' : pair.substring(0, i);
            final value = pair.substring(i + 1);
            if (value.isEmpty) return pair;
            if (_plainQuery.contains(_norm(name)) && !looksSecret(value)) {
              return pair;
            }
            removed
              ?..add(value)
              ..add(_decodeQuery(value));
            return i < 0 ? '' : '$name=';
          }).where((pair) => pair.isNotEmpty).join('&')}';
      if (query == '?') query = '';
    }
    final fragment = m[5];
    if (fragment != null && fragment.length > 1) {
      removed?.add(fragment.substring(1));
    }
    return '${m[1]}${path.join('/')}$query';
  }

  /// Not a file path, a `data:` image or an empty field.
  static bool _isWebAddress(RegExpMatch m) {
    final scheme = m[1]!.trim().toLowerCase();
    if (!const {
      '',
      'http://',
      'https://',
      'ws://',
      'wss://',
    }.contains(scheme)) {
      return false;
    }
    final host = m[3]!.split('/').first;
    return host.isNotEmpty && !host.startsWith('data:');
  }

  static String _decodeQuery(String value) {
    try {
      return Uri.decodeQueryComponent(value);
    } catch (_) {
      return value;
    }
  }

  static final _hex32 = RegExp(r'^[a-f0-9]{32}$');
  static final _mixedRun = RegExp(
    r'(?=[A-Za-z0-9]*[0-9])(?=[A-Za-z0-9]*[A-Za-z])[A-Za-z0-9]{20,}',
  );
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$',
    caseSensitive: false,
  );

  static bool _segmentIsSecret(String segment, {required bool cloudflare}) {
    // Cloudflare's account id: needed in the address, and not a credential.
    if (cloudflare && _hex32.hasMatch(segment)) return false;
    return _uuid.hasMatch(segment) ||
        _mixedRun.hasMatch(segment) ||
        looksSecret(segment);
  }

  /// Scheme, host and port of [url], for telling one provider from another.
  static String originOf(String url) {
    final m = _url.firstMatch(url.trim());
    if (m == null) return url.trim();
    return '${m[1]}${m[3]!.split('/').first}'.toLowerCase();
  }

  /// [incoming] with the credentials [stripUrl] took out put back from
  /// [local]. Only between addresses on the same host.
  static String refillUrl(String incoming, String local) {
    if (incoming == local) return incoming;
    if (originOf(incoming) != originOf(local)) return incoming;
    if (stripUrl(local) == incoming) return local;
    final a = _url.firstMatch(incoming);
    final b = _url.firstMatch(local);
    if (a == null || b == null) return incoming;
    final values = {
      for (final pair in (b[4] ?? '').replaceFirst('?', '').split('&'))
        if (pair.contains('=')) pair.substring(0, pair.indexOf('=')): pair,
    };
    final query = (a[4] ?? '')
        .replaceFirst('?', '')
        .split('&')
        .map(
          (pair) => pair.endsWith('=')
              ? values[pair.substring(0, pair.length - 1)] ?? pair
              : pair,
        )
        .join('&');
    final userInfo = a[2] ?? b[2];
    return '${a[1]}${userInfo == null ? '' : '$userInfo@'}${a[3]}'
        '${query.isEmpty ? '' : '?$query'}';
  }

  // ── Strip ───────────────────────────────────────────────────────────────

  /// [value] of the field [name] without credentials. Text that is a JSON
  /// document is looked into and keeps its original form when nothing in it
  /// changed. Everything taken out is added to [removed].
  static Object? strip(String name, Object? value, {Set<String>? removed}) {
    if (value == null || value is bool) return value;
    if (isSecretField(name) || _isRequestExtras(name)) {
      if (value is num && !isSecretField(name)) return value;
      _collect(value, removed);
      return value is String ? '' : null;
    }
    if (value is Map) {
      return <String, dynamic>{
        for (final e in value.entries)
          '${e.key}': strip('${e.key}', e.value, removed: removed),
      };
    }
    if (value is List) {
      final parameters = _isParameters(name);
      return [
        for (final e in value)
          parameters && e is Map
              ? stripParameter(Map<String, dynamic>.from(e), removed: removed)
              : strip('', e, removed: removed),
      ];
    }
    if (value is! String) return value;
    if (_isAddress(name)) return stripUrl(value, removed: removed);
    final json = _tryDecode(value);
    if (json == null) return value;
    final stripped = jsonEncode(strip(name, json, removed: removed));
    return stripped == jsonEncode(json) ? value : stripped;
  }

  /// An extra request parameter, emptied and switched off when it carries a
  /// credential: left on, it would send an empty one.
  static Map<String, dynamic> stripParameter(
    Map<String, dynamic> parameter, {
    Set<String>? removed,
  }) {
    final key = '${parameter['key'] ?? ''}';
    final value = parameter['value'];
    final text = value is String || value == null
        ? '${value ?? ''}'
        : jsonEncode(value);
    if (!_parameterIsSecret(key, text)) return parameter;
    removed?.add(text);
    _collect(_tryDecode(text), removed);
    return {...parameter, 'value': '', 'enabled': false};
  }

  static void _collect(Object? value, Set<String>? removed) {
    if (removed == null) return;
    switch (value) {
      case String():
        if (value.isEmpty) return;
        removed.add(value);
        final json = _tryDecode(value);
        if (json != null) _collect(json, removed);
      case Map():
        for (final v in value.values) {
          _collect(v, removed);
        }
      case List():
        for (final v in value) {
          _collect(v, removed);
        }
    }
  }

  // ── Refill ──────────────────────────────────────────────────────────────

  /// [incoming] with the gaps [strip] left filled from [local].
  ///
  /// A key only goes back to where it came from: list items are paired by
  /// their id (or by being the same apart from the key), never by position,
  /// and when the address next to a key differs, this device's address and
  /// key are kept together. With [keepMissing], list items that hold a
  /// credential here and are missing from [incoming] are kept too.
  static Object? refill(
    String name,
    Object? incoming,
    Object? local, {
    bool keepMissing = false,
  }) {
    if (local == null) return incoming;
    if (isSecretField(name) || _isRequestExtras(name)) {
      return _isBlank(incoming) ? local : incoming;
    }
    if (incoming is Map && local is Map) {
      return _refillMap(incoming, local, keepMissing);
    }
    if (incoming is List && local is List) {
      return _isParameters(name)
          ? _refillParameters(incoming, local)
          : _refillList(name, incoming, local, keepMissing);
    }
    if (incoming is String && local is String) {
      if (_isAddress(name)) return refillUrl(incoming, local);
      final a = _tryDecode(incoming);
      final b = _tryDecode(local);
      if (a == null || b == null) return incoming;
      final filled = jsonEncode(refill(name, a, b, keepMissing: keepMissing));
      return filled == jsonEncode(a) ? incoming : filled;
    }
    return incoming;
  }

  static Map<String, dynamic> _refillMap(
    Map<dynamic, dynamic> incoming,
    Map<dynamic, dynamic> local,
    bool keepMissing,
  ) {
    final out = <String, dynamic>{
      for (final e in incoming.entries) '${e.key}': e.value,
    };
    final mine = <String, dynamic>{
      for (final e in local.entries) '${e.key}': e.value,
    };
    final secrets = {...out.keys, ...mine.keys}.where(isSecretField).toList();
    final done = <String>{};
    for (final key in secrets) {
      done.add(key);
      if (!_isBlank(out[key]) || _isBlank(mine[key])) continue;
      final addresses = _addressesOf(key, {
        ...out.keys,
        ...mine.keys,
      }, only: secrets.length == 1);
      final same = addresses.every((a) => _sameAddress(a, out[a], mine[a]));
      out[key] = mine[key];
      if (same) continue;
      // Another provider's address: this device's key stays with its own.
      for (final a in {...addresses, ..._modelsOf(key, mine.keys)}) {
        done.add(a);
        if (mine.containsKey(a)) out[a] = mine[a];
      }
    }
    for (final key in out.keys.toList()) {
      if (done.contains(key)) continue;
      out[key] = refill(key, out[key], mine[key], keepMissing: keepMissing);
    }
    return out;
  }

  /// The fields that say where the credential [secret] is sent:
  /// `generationEndpoint` for `generationApiKey`. A map with one credential
  /// also counts its plain `provider`.
  static Set<String> _addressesOf(
    String secret,
    Set<String> fields, {
    required bool only,
  }) {
    final prefix = _prefixOf(secret);
    return {
      for (final f in fields)
        if (_isAddress(f) &&
                (_norm(f).startsWith(prefix) && (prefix.isNotEmpty || only)) ||
            _norm(f) == '${prefix}endpoint' ||
            only && const {'provider', 'providerid'}.contains(_norm(f)))
          f,
    };
  }

  static Iterable<String> _modelsOf(String secret, Iterable<String> fields) {
    final model = '${_prefixOf(secret)}model';
    return fields.where((f) => _norm(f) == model);
  }

  static String _prefixOf(String secret) {
    final n = _norm(secret);
    for (final s in _secretSuffixes) {
      if (n.endsWith(s)) return n.substring(0, n.length - s.length);
    }
    return '';
  }

  static bool _sameAddress(String name, Object? a, Object? b) {
    final x = '${a ?? ''}'.trim();
    final y = '${b ?? ''}'.trim();
    if (!_isAddress(name)) return x == y;
    return originOf(x) == originOf(y);
  }

  static List<dynamic> _refillList(
    String name,
    List<dynamic> incoming,
    List<dynamic> local,
    bool keepMissing,
  ) {
    Object? idOf(Object? item) => item is Map ? item['id'] : null;
    final byId = {
      for (final item in local)
        if (idOf(item) != null) idOf(item): item,
    };
    // Items without an id pair up with one that is the same without its key.
    final byContent = <String, List<Object?>>{};
    for (final item in local) {
      if (idOf(item) != null) continue;
      (byContent[jsonEncode(strip('', item))] ??= []).add(item);
    }
    final used = <Object?>{};
    final out = <dynamic>[];
    for (final item in incoming) {
      final id = idOf(item);
      if (id != null) {
        used.add(id);
        out.add(refill('', item, byId[id], keepMissing: keepMissing));
        continue;
      }
      final same = byContent[jsonEncode(item)];
      out.add(same == null || same.isEmpty ? item : same.removeAt(0));
    }
    if (keepMissing) {
      for (final item in local) {
        final id = idOf(item);
        if (id == null || used.contains(id)) continue;
        if (holdsCredentials('', item)) out.add(item);
      }
    }
    return out;
  }

  static List<dynamic> _refillParameters(
    List<dynamic> incoming,
    List<dynamic> local,
  ) {
    final mine = <String, List<Map<String, dynamic>>>{};
    for (final item in local.whereType<Map<dynamic, dynamic>>()) {
      (mine['${item['key']}'] ??= []).add(Map<String, dynamic>.from(item));
    }
    return [
      for (final item in incoming)
        item is Map
            ? refillParameter(
                Map<String, dynamic>.from(item),
                mine['${item['key']}'] ?? const [],
              )
            : item,
    ];
  }

  /// The one of [local] that [incoming] was before [stripParameter], or
  /// [incoming] itself.
  static Map<String, dynamic> refillParameter(
    Map<String, dynamic> incoming,
    List<Map<String, dynamic>> local,
  ) {
    if ('${incoming['value'] ?? ''}'.isNotEmpty) return incoming;
    for (final mine in local) {
      if (holdsCredentials('request_parameters', [mine])) return mine;
    }
    return incoming;
  }

  /// Whether [strip] takes anything out of [value].
  static bool holdsCredentials(String name, Object? value) {
    final removed = <String>{};
    strip(name, value, removed: removed);
    return removed.isNotEmpty;
  }

  static bool _isBlank(Object? v) =>
      v == null ||
      (v is String && v.isEmpty) ||
      (v is List && v.isEmpty) ||
      (v is Map && v.isEmpty);

  static Object? _tryDecode(String raw) {
    final s = raw.trimLeft();
    if (!s.startsWith('{') && !s.startsWith('[')) return null;
    try {
      final v = jsonDecode(s);
      return v is Map || v is List ? v : null;
    } on FormatException {
      return null;
    }
  }
}

/// Replaces this device's own keys wherever else they turn up in text that
/// is about to leave: a key pasted into a chat, or quoted in an error.
class KnownKeyRedactor {
  KnownKeyRedactor(Iterable<String> removed)
    : _keys =
          removed
              .map((k) => k.trim())
              .where(
                (k) =>
                    k.length >= 16 &&
                    !k.contains(RegExp(r'\s')) &&
                    k.contains(RegExp('[0-9]')),
              )
              // As they appear inside JSON text.
              .map((k) => jsonEncode(k))
              .map((k) => k.substring(1, k.length - 1))
              .toSet()
              .toList()
            ..sort((a, b) => b.length.compareTo(a.length));

  static const placeholder = '[key removed]';

  final List<String> _keys;

  String apply(String jsonText) {
    var out = jsonText;
    for (final key in _keys) {
      if (out.contains(key)) out = out.replaceAll(key, placeholder);
    }
    return out;
  }
}
