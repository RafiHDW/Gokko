import 'package:flutter/foundation.dart';

import '../models/installed_plugin.dart';
import '../models/plugin_manifest.dart';
import 'api/characters_api.dart';
import 'api/chats_api.dart';
import 'api/commands_api.dart';
import 'api/files_api.dart';
import 'api/generation_api.dart';
import 'api/lorebooks_api.dart';
import 'api/memory_api.dart';
import 'api/messages_api.dart';
import 'api/net_api.dart';
import 'api/personas_api.dart';
import 'api/presets_api.dart';
import 'api/regex_api.dart';
import 'api/themes_api.dart';
import 'api/ui_api.dart';
import 'api/variables_api.dart';
import 'plugin_api.dart';
import 'plugin_link.dart';

/// Every bridged `glaze.*` method. The SDK only exposes the ones a plugin's
/// manifest asks for, and [PluginBridgeService.dispatch] checks each call
/// against what the user allowed.
final Map<String, PluginMethod> pluginMethodRegistry = Map.unmodifiable({
  ...variablesApi(),
  ...messagesApi(),
  ...chatsApi(),
  ...charactersApi(),
  ...personasApi(),
  ...presetsApi(),
  ...lorebooksApi(),
  ...regexApi(),
  ...memoryApi(),
  ...themesApi(),
  ...filesApi(),
  ...generationApi(),
  ...netApi(),
  ...uiApi(),
  ...commandsApi(),
  'events.subscribe': const PluginMethod(_subscribe, internal: true),
});

/// The permission each kind of hook or notification needs.
const Map<String, String> pluginEventPermissions = {
  'send': PluginPermission.composer,
  'generation': PluginPermission.generate,
  'chat': PluginPermission.messages,
  'message': PluginPermission.messages,
};

/// Kinds of hooks and notifications [plugin] receives.
List<String> pluginEventsFor(InstalledPlugin plugin) => [
  for (final e in pluginEventPermissions.entries)
    if (plugin.allows(e.value)) e.key,
];

/// The SDK asks when a plugin subscribes to a kind of event it is not
/// allowed: the check refuses it, which tells the user.
Future<Object?> _subscribe(PluginCall c) async {
  final permission = pluginEventPermissions[c.arg(0)];
  if (permission == null) {
    throw const PluginApiError('invalid_arguments', 'Unknown event kind');
  }
  await c.require(permission);
  return true;
}

/// Methods [plugin] sees: those with no permission plus those whose
/// permission its manifest lists. One the user switched off stays, so a call
/// is refused with a toast rather than failing as a missing function.
List<String> pluginMethodsFor(InstalledPlugin plugin) => [
  for (final e in pluginMethodRegistry.entries)
    if (!e.value.internal && _exposed(e.value, plugin)) e.key,
];

bool _exposed(PluginMethod method, InstalledPlugin plugin) {
  final permission = method.permission;
  if (permission != null) return plugin.manifest.hasPermission(permission);
  return method.exposedBy.isEmpty ||
      method.exposedBy.any(plugin.manifest.hasPermission);
}

/// Dispatches `{pluginId, method, params, messageId?}` requests that
/// [PluginFrames] has traced to one of the plugin's frames.
///
/// Result envelope: `{ok: true, result}` or
/// `{ok: false, error: {code, message}}`.
class PluginBridgeService {
  PluginBridgeService({
    required this.host,
    required this.pluginById,
    required this.pluginName,
    required this.text,
    required this.onAlwaysAllow,
    required this.onDeny,
    required this.onLinkAnswer,
  });

  final PluginApiHost host;

  /// Looks up an *enabled* plugin; a disabled or unknown id is rejected.
  /// Read on every check, so answers saved meanwhile count.
  final InstalledPlugin? Function(String id) pluginById;
  final String Function(InstalledPlugin plugin) pluginName;

  /// Resolves a translation key to the user's language.
  final String Function(String key) text;

  /// Persists "always allow" for a permission that asks.
  final Future<void> Function(String pluginId, String permission) onAlwaysAllow;

  /// Persists "deny": the permission is switched off.
  final Future<void> Function(String pluginId, String permission) onDeny;

  /// Persists whether the plugin may open links to a host.
  final Future<void> Function(String pluginId, String host, bool allowed)
  onLinkAnswer;

  final Map<String, Set<String>> _allowed = {};
  Future<void> _consentQueue = Future.value();

  /// Plugins with a link waiting for an answer, and those just told no.
  final Set<String> _asksForLink = {};
  final Map<String, DateTime> _linkRefused = {};
  static const _linkPause = Duration(seconds: 5);

  Future<Map<String, dynamic>> dispatch(Map<String, dynamic> request) async {
    final pluginId = request['pluginId'];
    final method = request['method'];
    if (pluginId is! String || method is! String) {
      return _error('invalid_request', 'Malformed plugin request');
    }
    final plugin = pluginById(pluginId);
    if (plugin == null) {
      return _error('permission_denied', 'Plugin "$pluginId" is not enabled');
    }
    try {
      final result = await _invoke(
        plugin,
        method,
        request['params'],
        request['messageId'] as String?,
      );
      return {'ok': true, 'result': result};
    } on PluginApiError catch (e) {
      return _error(e.code, e.message);
    } on ArgumentError catch (e) {
      return _error('invalid_arguments', '${e.message}');
    } on StateError catch (e) {
      return _error('operation_failed', e.message);
    } catch (e) {
      debugPrint('[PluginBridge] $pluginId $method failed: $e');
      return _error('operation_failed', e.toString());
    }
  }

  Future<Object?> _invoke(
    InstalledPlugin plugin,
    String method,
    Object? params,
    String? messageId,
  ) async {
    final entry = pluginMethodRegistry[method];
    if (entry == null) {
      throw PluginApiError('unknown_method', 'Unknown method $method');
    }
    if (entry.permission case final permission?) {
      await _require(plugin, permission, entry.summary);
    }
    return entry.run(
      PluginCall(
        plugin: plugin,
        pluginName: pluginName(plugin),
        host: host,
        method: method,
        params: params,
        messageId: messageId,
        requirePermission: (permission, summary) =>
            _require(plugin, permission, summary),
        invoker: (m, p) => _invoke(plugin, m, p, messageId),
        openLink: (link) => _openLink(plugin, link),
      ),
    );
  }

  /// What the plugin tried, for the consent sheet.
  String _action(String permission, String? summary) {
    final key = pluginActionKey(permission, summary);
    final described = text(key);
    return described == key && summary == null ? permission : described;
  }

  /// Lets the call through when the plugin may use [permission]; one that
  /// asks shows the consent sheet unless the user allowed it for good. A
  /// plugin that was refused is not asked again: it gets a toast and an
  /// entry in its history instead.
  Future<void> _require(
    InstalledPlugin plugin,
    String permission,
    String? summary,
  ) async {
    void refuse({bool shown = true}) {
      host.denied(
        plugin.id,
        pluginName(plugin),
        pluginActionKey(permission, summary),
        permission: permission,
        shown: shown,
      );
      throw PluginApiError(
        'permission_denied',
        'This needs the "$permission" permission',
      );
    }

    void grant() => host.allowed(
      plugin.id,
      pluginActionKey(permission, summary),
      permission,
    );

    final live = pluginById(plugin.id) ?? plugin;
    if (!live.allows(permission)) refuse();
    if (!PluginPermission.asking.contains(permission)) return grant();

    final run = _consentQueue.then((_) async {
      final current = pluginById(plugin.id) ?? plugin;
      if (!current.allows(permission)) refuse();
      if (current.grants.contains(permission) ||
          (_allowed[plugin.id]?.contains(permission) ?? false)) {
        return grant();
      }
      final answer = await host.ui.consent(
        pluginName: pluginName(current),
        permission: permission,
        summary: _action(permission, summary),
      );
      switch (answer) {
        case null:
          // Dismissed: not allowed this time, and asked again next time.
          host.denied(
            plugin.id,
            pluginName(plugin),
            pluginActionKey(permission, summary),
            permission: permission,
            shown: false,
          );
          throw const PluginApiError('user_denied', 'The user declined');
        case PluginConsentAnswer.deny:
          await onDeny(plugin.id, permission);
          refuse(shown: false);
        case PluginConsentAnswer.once:
          grant();
        case PluginConsentAnswer.always:
          (_allowed[plugin.id] ??= {}).add(permission);
          await onAlwaysAllow(plugin.id, permission);
          grant();
      }
    });
    _consentQueue = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// Opens [link] in the browser when the user lets [plugin]. An address can
  /// carry anything the plugin knows, so this holds whether or not it has
  /// internet access. One question at a time, and none right after a no.
  Future<void> _openLink(InstalledPlugin plugin, PluginLink link) async {
    const permission = 'link';
    const action = 'plugins_consent_open_link';
    bool? remembered() =>
        (pluginById(plugin.id) ?? plugin).linkHosts[link.host];
    Never refuse({bool shown = false}) {
      host.denied(
        plugin.id,
        pluginName(plugin),
        action,
        permission: permission,
        shown: shown,
      );
      throw const PluginApiError('user_denied', 'The link was not opened');
    }

    Future<void> open() {
      host.allowed(plugin.id, action, permission);
      return host.ui.openUrl('${link.uri}');
    }

    final known = remembered();
    if (known != null) return known ? open() : refuse(shown: true);
    final refused = _linkRefused[plugin.id];
    if (refused != null && DateTime.now().difference(refused) < _linkPause) {
      refuse();
    }
    if (!_asksForLink.add(plugin.id)) {
      throw const PluginApiError('busy', 'Another link waits for an answer');
    }
    final run = _consentQueue.then((_) async {
      if (pluginById(plugin.id) == null) refuse();
      final answer = await host.ui.confirmLink(
        pluginName: pluginName(plugin),
        link: link,
      );
      switch (answer) {
        case null || PluginLinkAnswer.deny:
          _linkRefused[plugin.id] = DateTime.now();
          refuse();
        case PluginLinkAnswer.never:
          await onLinkAnswer(plugin.id, link.host, false);
          refuse();
        case PluginLinkAnswer.always:
          await onLinkAnswer(plugin.id, link.host, true);
          await open();
        case PluginLinkAnswer.once:
          await open();
      }
    });
    _consentQueue = run.then((_) {}, onError: (_) {});
    try {
      await run;
    } finally {
      _asksForLink.remove(plugin.id);
    }
  }

  static Map<String, dynamic> _error(String code, String message) => {
    'ok': false,
    'error': {'code': code, 'message': message},
  };
}
