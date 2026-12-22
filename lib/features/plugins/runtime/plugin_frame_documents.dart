import 'dart:convert';

/// The documents plugin frames are made of, and the policy that says what
/// each may load. Built here and never in the chat page: a document holds
/// the frame's own key (see [PluginFrames]), which the page must not see.
///
/// Plugins are the entries of the runtime payload
/// ([PluginRuntimePayloadBuilder]).
/// `test/webview_js/harness/plugin_app.js` holds the same rules for the
/// browser tests; `test/webview_js/corpus/plugin_documents.json` keeps the
/// two from drifting apart.
class PluginFrameDocuments {
  const PluginFrameDocuments({
    required this.sdk,
    this.compat = const {},
    this.rtcToken,
  });

  final String sdk;
  final Map<String, Object?> compat;
  final String? rtcToken;

  static const _loopbackSources =
      ' http://localhost:* http://127.0.0.1:* http://[::1]:*'
      ' ws://localhost:* ws://127.0.0.1:* ws://[::1]:*';

  static final _packageUrl = RegExp(
    r'^http://127\.0\.0\.1:\d+/plugins/([a-z0-9._-]+)/$',
  );
  static final _mediaOrigin = RegExp(
    r'^https?://(127\.0\.0\.1|localhost):\d+$',
  );
  static final _hostRule = RegExp(r'^(\*\.)?[a-z0-9.-]+$');

  static List<Map<String, Object?>> panelsOf(Map<String, Object?> plugin) => [
    if (plugin['panels'] case final List<Object?> panels)
      for (final p in panels)
        if (p is Map) Map<String, Object?>.from(p),
  ];

  static List<Map<String, Object?>> chatPanelsOf(Map<String, Object?> plugin) =>
      [
        for (final p in panelsOf(plugin))
          if (p['placement'] == 'chat') p,
      ];

  /// Main script and chat panels in one page.
  static bool isOnePage(Map<String, Object?> plugin) =>
      plugin['onePage'] == true && chatPanelsOf(plugin).isNotEmpty;

  static bool _localNetwork(Map<String, Object?> plugin) =>
      plugin['network'] != false &&
      plugin['network'] != null &&
      plugin['localNetwork'] == true;

  /// The plugin's package address when it is served.
  static String? packageOf(Map<String, Object?> plugin) {
    final base = plugin['package'];
    if (base is! String) return null;
    final match = _packageUrl.firstMatch(base);
    return match != null && match.group(1) == plugin['pluginId'] ? base : null;
  }

  /// The policy of [plugin]'s frames; null when nothing is restricted. The
  /// page puts the same one on the wrapper around a frame, which is what a
  /// frame's own navigations are checked against.
  static String? policyFor(Map<String, Object?> plugin) {
    final hosts = _reachable(
      plugin['network'],
      _localNetwork(plugin),
      packageOf(plugin),
    );
    if (hosts == null) return null;
    final outside = ' data: blob:$hosts';
    // App origins a frame may show pictures and sound from, nothing else.
    final media = [
      if (plugin['mediaOrigins'] case final List<Object?> origins)
        for (final o in origins)
          if (o is String && _mediaOrigin.hasMatch(o)) ' $o',
    ].join();
    final shown = '$outside$media';
    return "default-src 'none'; "
        "script-src 'unsafe-inline' 'unsafe-eval'$outside; "
        "style-src 'unsafe-inline'$outside; "
        'img-src$shown; media-src$shown; font-src$outside; '
        'worker-src$outside; frame-src$outside; '
        "connect-src ${hosts.isEmpty ? "'none'" : hosts.substring(1)}";
  }

  /// A plugin frame may load from outside only where its network setting
  /// says: `true` anywhere, a host list only there, otherwise nowhere.
  /// Without local network access only https/wss go out, which keeps the
  /// frame away from home devices (they rarely speak TLS), and listed hosts
  /// on the local network are dropped. A plugin's own package is always in
  /// reach, and only its own. '' for none; null when nothing is restricted.
  static String? _reachable(Object? network, bool local, String? package) {
    if (network == true && local) return null;
    if (network == true) {
      // Loopback stays reachable without the local network switch, plain
      // http included.
      return ' https: wss:$_loopbackSources';
    }
    final out = StringBuffer(package == null ? '' : ' $package');
    if (network is List) {
      for (final rule in network) {
        if (rule is! String || !_hostRule.hasMatch(rule)) continue;
        final host = rule.startsWith('*.') ? rule.substring(2) : rule;
        final loopback = _isLoopbackHost(host);
        if (!local && !loopback && _isLocalHost(host)) continue;
        for (final scheme
            in local || loopback
                ? const ['https', 'http', 'wss', 'ws']
                : const ['https', 'wss']) {
          out.write(' $scheme://$rule:*');
        }
      }
    }
    return out.toString();
  }

  static List<int>? _ipv4(String host) {
    final m = RegExp(r'^(\d+)\.(\d+)\.(\d+)\.(\d+)$').firstMatch(host);
    return m == null
        ? null
        : [for (var i = 1; i <= 4; i++) int.tryParse(m.group(i)!) ?? 256];
  }

  /// This same device, not a network: the local network switch is not about
  /// it.
  static bool _isLoopbackHost(String host) {
    if (host == 'localhost' || host.endsWith('.localhost')) return true;
    final v4 = _ipv4(host);
    return v4 != null && v4[0] == 127 && v4.every((x) => x <= 255);
  }

  /// Private and link-local addresses and the names that only resolve inside
  /// a network.
  static bool _isLocalHost(String host) {
    if (host == 'localhost' ||
        RegExp(
          r'\.(localhost|local|lan|home\.arpa|internal)$',
        ).hasMatch(host)) {
      return true;
    }
    final v4 = _ipv4(host);
    if (v4 == null) return false;
    final a = v4[0], b = v4[1];
    return a == 0 ||
        a == 10 ||
        a == 127 ||
        (a == 100 && b >= 64 && b < 128) ||
        (a == 169 && b == 254) ||
        (a == 172 && b >= 16 && b < 32) ||
        (a == 192 && b == 168) ||
        a >= 224;
  }

  /// What the SDK in the frame reads first; see `plugin_sdk.js`.
  Map<String, Object?> boot(
    Map<String, Object?> plugin,
    String kind, {
    required String channel,
    required Map<String, Object?> insets,
    required String frame,
    required String key,
    required bool relay,
    Map<String, Object?> extra = const {},
  }) {
    final network = plugin['network'];
    return {
      'pluginId': plugin['pluginId'],
      'kind': kind,
      'config': plugin['config'] ?? const <String, Object?>{},
      'i18n': plugin['i18n'],
      'channel': channel,
      'vars':
          plugin['vars'] ??
          const {'chat': <String, Object?>{}, 'global': <String, Object?>{}},
      'storage': plugin['storage'] ?? const <String, Object?>{},
      'storageQuota': plugin['storageQuota'] ?? 0,
      'methods': plugin['methods'] ?? const <Object?>[],
      'events': plugin['events'] ?? const <Object?>[],
      'insets': insets,
      'compat': plugin['compat'],
      'network': network == true || network is List ? network : false,
      'localNetwork': _localNetwork(plugin),
      'package': packageOf(plugin),
      // Only a plugin that may reach any host gets WebRTC back.
      'rtcToken': network == true ? rtcToken : null,
      'frame': frame,
      'key': key,
      'relay': relay,
      ...extra,
    };
  }

  /// The document of the main script's frame.
  String main(Map<String, Object?> plugin, Map<String, Object?> boot) =>
      scripts(plugin, boot, [
        {'name': 'main.js', 'source': '${plugin['main']}'},
      ]);

  /// A document that only runs [sources] (`{name, source}`), in order.
  String scripts(
    Map<String, Object?> plugin,
    Map<String, Object?> boot,
    List<Map<String, String>> sources,
  ) {
    final run = [
      for (final s in sources)
        'var s=document.createElement("script");s.textContent='
            '${_jsonForScript('${s['source']}\n//# sourceURL=plugin://'
            '${plugin['pluginId']}/${s['name']}')}'
            ';document.head.appendChild(s);',
    ].join();
    return '<!doctype html><html><head>${_head(plugin, boot)}</head><body>'
        '<script>(function(){document.currentScript.remove();$run})();'
        '</script></body></html>';
  }

  /// Panel HTML may be a full document or a bare snippet. The policy and the
  /// SDK go first either way, right after a leading doctype: anything the
  /// page has before its `<head>` would otherwise run unrestricted. The
  /// parser keeps them in the head the page's own `<html>`/`<head>` then
  /// join.
  String panel(
    Map<String, Object?> plugin,
    Map<String, Object?> boot,
    String html,
  ) {
    final head = _head(plugin, boot);
    if (!RegExp(
      r'<(html|head)(\s[^>]*)?>',
      caseSensitive: false,
    ).hasMatch(html)) {
      return '<!doctype html><html><head>$head</head><body>$html</body></html>';
    }
    final at =
        RegExp(
          r'^\s*<!doctype[^>]*>',
          caseSensitive: false,
        ).firstMatch(html)?.end ??
        0;
    return '${html.substring(0, at)}$head${html.substring(at)}';
  }

  /// The one page of a plugin whose main script and chat panels share it:
  /// the main script, then the panels' documents one after another.
  String onePage(Map<String, Object?> plugin, Map<String, Object?> boot) {
    final main = plugin['main'];
    return panel(
      plugin,
      boot,
      [
        if (main is String && main.isNotEmpty)
          _scriptTag(
            '$main\n//# sourceURL=plugin://${plugin['pluginId']}/'
            '${plugin['mainPath'] ?? 'main.js'}',
          ),
        for (final p in chatPanelsOf(plugin)) '${p['html'] ?? ''}',
      ].join(),
    );
  }

  String _head(Map<String, Object?> plugin, Map<String, Object?> boot) {
    final policy = policyFor(plugin);
    final layer = compat[plugin['compat']];
    return [
      if (policy != null)
        '<meta http-equiv="Content-Security-Policy" content="$policy">',
      '<meta charset="utf-8">',
      '<meta name="viewport" content="width=device-width, initial-scale=1.0, '
          'maximum-scale=1.0, user-scalable=no">',
      '<style>html,body{background:transparent!important;margin:0}</style>',
      '<script>window.__pluginBoot=${_bootJson(boot)};</script>',
      _scriptTag(sdk),
      if (layer is String) _scriptTag(layer),
    ].join();
  }

  static String _scriptTag(String source) =>
      '<script>${source.replaceAll(RegExp(r'</script', caseSensitive: false), r'<\/script')}</script>';

  /// Saved values by the map they were encoded from. A plugin may keep
  /// megabytes of them and have a panel under every message; each change
  /// brings a new map, so they are encoded once per change, not per frame.
  static final _encodedStorage = Expando<String>();

  static String _bootJson(Map<String, Object?> boot) {
    final fields = [
      for (final e in boot.entries)
        '${_jsonForScript(e.key)}:${switch (e.value) {
          final Map<Object?, Object?> storage when e.key == 'storage' => _encodedStorage[storage] ??= _jsonForScript(storage),
          final value => _jsonForScript(value),
        }}',
    ];
    return '{${fields.join(',')}}';
  }

  static String _jsonForScript(Object? value) => jsonEncode(value)
      .replaceAll('<', r'\u003c')
      .replaceAll('\u2028', r'\u2028')
      .replaceAll('\u2029', r'\u2029');
}
