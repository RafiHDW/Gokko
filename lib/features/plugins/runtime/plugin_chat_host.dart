import 'dart:async';
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../../core/plugins/plugin_hooks.dart';
import '../../../core/state/active_selection_provider.dart';
import '../../../core/state/db_provider.dart';
import '../../../core/state/lorebook_provider.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/ui_scale.dart';
import '../../../shared/widgets/glaze_toast.dart';
import '../../chat/bridge/chat_bridge_controller.dart';
import '../../chat/bridge/chat_bridge_registry.dart';
import '../../chat/chat_provider.dart';
import '../../chat/chat_state.dart';
import '../compat/tavo/tavo_manifest_converter.dart';
import '../models/installed_plugin.dart';
import '../models/plugin_manifest.dart';
import '../providers/plugin_dock_provider.dart';
import '../providers/plugin_library_provider.dart';
import '../providers/plugin_network_log_provider.dart';
import 'api/chats_api.dart';
import 'api/files_api.dart';
import 'api/shapes.dart';
import 'chat_plugin_api_host.dart';
import 'plugin_bridge_service.dart';
import 'plugin_chat_runtime.dart';
import 'plugin_message_diff.dart';
import 'plugin_package_server.dart';
import 'plugin_runtime_payload.dart';
import 'plugin_request_capture.dart';
import 'plugin_variable_store.dart';
import 'tavo_shared_variables.dart';
import '../widgets/plugin_holes.dart';
import '../widgets/plugin_layer.dart';

/// The running plugin runtime of a chat, by character id; null while the
/// chat has no WebView bridge or no enabled plugins.
final pluginRuntimeRegistryProvider =
    StateProvider.family<PluginChatRuntime?, String>((ref, charId) => null);

const _sdkAsset = 'assets/chat_webview/plugins/plugin_sdk.js';
const _compatAssets = {
  kTavoCompat: 'assets/chat_webview/plugins/compat/tavo_compat.js',
};

/// Starts the enabled plugins inside the chat WebView of [charId] once its
/// bridge is published, and keeps them fed with chat/message events.
class PluginChatHost extends ConsumerStatefulWidget {
  const PluginChatHost({super.key, required this.charId, required this.child});

  final String charId;
  final Widget child;

  @override
  ConsumerState<PluginChatHost> createState() => _PluginChatHostState();
}

class _PluginChatHostState extends ConsumerState<PluginChatHost>
    with WidgetsBindingObserver {
  PluginChatRuntime? _runtime;
  ChatPluginApiHost? _host;
  int _epoch = 0;

  /// What each running plugin was started from ([_keyOf]), by id in order;
  /// null until the runtime is up.
  Map<String, String>? _running;

  /// Makes the entries of plugins that are started again on their own.
  Future<Map<String, Object?>> Function(List<InstalledPlugin> plugins)? _build;
  bool _updating = false;

  /// Plugins the user was told are too slow, each once.
  final _toldSlow = <String>{};
  String? _sessionId;
  Map<String, PluginMessageSignature> _snapshot = const {};
  String? _messagesKey;
  String? _locale;

  Map<String, Object?> _dockLook = const {};

  /// What `chat:updated` compares: the open chat's settings as last sent.
  String? _chatSignature;

  /// The open chat's variables as last sent to the Tavo plugins.
  Map<String, String>? _sharedChatVars;

  late final PluginHookRegistry _hooks;
  late final StateController<PluginChatRuntime?> _registry;
  late final PluginHoles _holes;

  @override
  void initState() {
    super.initState();
    // Captured up front: `ref` must not be used once the widget unmounts.
    _hooks = ref.read(pluginHookRegistryProvider);
    _registry = ref.read(pluginRuntimeRegistryProvider(widget.charId).notifier);
    _holes = ref.read(pluginHolesProvider(widget.charId));
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_restart());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final locale = context.locale.toLanguageTag();
    if (_locale != null && _locale != locale) {
      _locale = locale;
      unawaited(_pushLocalization());
    }
    _locale = locale;
    final look = _look(context);
    if (!mapEquals(_dockLook, look)) {
      _dockLook = look;
      _pushDock();
    }
  }

  /// The shared plugin button in the app's colours, corners and language.
  static Map<String, Object?> _look(BuildContext context) => {
    'surface': _css(context.cs.surfaceContainerHigh),
    'text': _css(context.cs.onSurface),
    'accent': _css(context.cs.primary),
    'radius': context.glazeBorderRadius(kGlazeCardRadius).topLeft.x,
    'windowRadius': context.glazeBorderRadius(kGlazeSheetRadius).topLeft.x,
    'name': 'plugins_title'.tr(),
    'still': MediaQuery.disableAnimationsOf(context),
  };

  static String _css(Color color) {
    final argb = color.withValues(alpha: 1).toARGB32();
    return '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The app may be closed from here on.
    if (state != AppLifecycleState.resumed) unawaited(_host?.flushStorage());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _epoch++;
    _detach();
    super.dispose();
  }

  void _detach() {
    final runtime = _runtime;
    unawaited(_host?.flushStorage());
    _runtime = null;
    _host = null;
    _running = null;
    _build = null;
    if (runtime == null) return;
    _hooks.unregister(widget.charId, runtime);
    final registry = _registry;
    // Deferred: providers may not be modified while the tree is unmounting.
    Future(() {
      if (registry.mounted && identical(registry.state, runtime)) {
        registry.state = null;
      }
    });
    runtime.bridge.onPluginActionFailed = null;
    runtime.bridge.onPluginHoles = null;
    runtime.layer?.onPluginHoles = null;
    _holes.clear();
    runtime.dispose();
  }

  /// Rebuilds every plugin frame from scratch: the page changed, or there was
  /// nothing running.
  Future<void> _restart() async {
    final epoch = ++_epoch;
    _detach();
    final bridge = ref.read(chatBridgeRegistryProvider(widget.charId));
    final plugins = ref.read(enabledPluginsProvider);
    if (bridge == null || plugins.isEmpty) return;
    // The chat screen lays the layer out for these plugins; they start once
    // its page is up.
    final wantsLayer = pluginsUseLayer(plugins);
    final layer = wantsLayer
        ? ref.read(pluginLayerRegistryProvider(widget.charId))
        : null;
    if (layer == null && wantsLayer) return;
    try {
      await _attach(bridge, layer, plugins, epoch);
    } catch (e) {
      debugPrint('[PluginChatHost] start failed: $e');
    }
  }

  String _name(InstalledPlugin plugin) =>
      plugin.localizer(_locale ?? 'en').resolve(plugin.manifest.name);

  Future<void> _attach(
    ChatBridgeController bridge,
    PluginLayerController? layer,
    List<InstalledPlugin> plugins,
    int epoch,
  ) async {
    final store = await ref.read(pluginStoreProvider.future);
    await pluginPackageServer.start(store.readPackageFile);
    final sdk = await rootBundle.loadString(_sdkAsset);
    final compat = {
      for (final e in _compatAssets.entries)
        e.key: await rootBundle.loadString(e.value),
    };
    final variables = await ref.read(pluginVariableStoreProvider.future);
    if (!mounted || epoch != _epoch) return;
    late final PluginChatRuntime runtime;
    final host = ChatPluginApiHost(
      ref: ref.read(pluginRefProvider),
      charId: widget.charId,
      store: store,
      variables: variables,
      contextResolver: () => mounted ? context : null,
      onVariablesChanged: (id, scope, root) =>
          runtime.pushVars(id, scope, root),
      onFilesChanged: (id, paths) => runtime.filesChanged(id, paths),
      onStorageChanged: (id, values) => runtime.storageChanged(id, values),
    );
    final library = ref.read(pluginLibraryProvider.notifier);
    final builder = PluginRuntimePayloadBuilder(store: store);
    // Reports come signed by the plugin's own frame (see [PluginFrames]).
    void onNetwork(Map<String, dynamic> report) => unawaited(
      ref
          .read(pluginNetworkLogProvider('${report['pluginId']}').notifier)
          .record('${report['host']}', blocked: report['blocked'] == true),
    );

    void onHttpRequest(Map<String, dynamic> report) =>
        recordFramePluginRequest('${report['pluginId']}', _sessionId, report);

    runtime = PluginChatRuntime(
      onNetwork: onNetwork,
      onHttpRequest: onHttpRequest,
      bridge: bridge,
      layer: layer,
      service: PluginBridgeService(
        host: host,
        // Read live: "always allow" answers land in the library without
        // restarting the frames.
        pluginById: (id) => ref
            .read(enabledPluginsProvider)
            .where((x) => x.id == id)
            .firstOrNull,
        pluginName: _name,
        text: (key) => key.tr(),
        onAlwaysAllow: library.allowAlways,
        onLinkAnswer: library.setLinkHost,
        onDeny: (id, permission) =>
            library.setPermission(id, permission, false),
      ),
      chatId: () => host.sessionId,
      fileHandlers: _fileHandlers(plugins, builder),
      onSlowPlugin: _onSlowPlugin,
      stageFile: (pluginId, name, bytes) async {
        final target = host
            .files(pluginId)
            .resolve(safeFileName(name, 'file'), scope: 'tmp', sessionId: null);
        await target.file.parent.create(recursive: true);
        await target.file.writeAsBytes(bytes, flush: true);
        return {
          'path': target.virtualPath,
          'name': name,
          'mimeType': pluginMimeType(name),
          'size': bytes.length,
        };
      },
      onCancelledSend: (message) {
        if (mounted && message != null && message.trim().isNotEmpty) {
          GlazeToast.show(context, message, isWarning: true);
        }
      },
    );
    Future<Map<String, Object?>> build(List<InstalledPlugin> plugins) {
      final sessionId = host.sessionId;
      return builder.build(
        plugins: plugins,
        locale: _locale ?? 'en',
        sdkSource: sdk,
        compatSources: compat,
        readVars: (plugin, scope) async => scope == 'chat' && sessionId == null
            ? <String, dynamic>{}
            : variables.read(
                plugin.id,
                pluginVariableScope(plugin.manifest.compat, scope),
                sessionId,
              ),
        dock: ref.read(pluginDockProvider),
        dockLook: _dockLook,
      );
    }

    final payload = await build(plugins);
    if (!mounted || epoch != _epoch) {
      runtime.dispose();
      return;
    }
    // Where the panels are, there their holes come from.
    if (layer == null) {
      bridge.onPluginHoles = _holes.update;
    } else {
      layer.onPluginHoles = _holes.update;
    }
    bridge.onPluginActionFailed = _onActionFailed;
    _runtime = runtime;
    _host = host;
    await runtime.setup(payload);
    if (!mounted || epoch != _epoch) return;
    _build = (plugins) async {
      final payload = await build(plugins);
      if (mounted) {
        runtime.fileHandlers = _fileHandlers(
          ref.read(enabledPluginsProvider),
          builder,
        );
      }
      return payload;
    };
    _running = {for (final x in plugins) x.id: _keyOf(x)};
    _hooks.register(widget.charId, runtime);
    _registry.state = runtime;
    // Switched while the frames were being set up.
    _pushDock();
    final state = ref.read(chatProvider(widget.charId)).value;
    final session = state?.session;
    _sessionId = session?.id;
    _snapshot = pluginMessageSignatures(session?.messages ?? const []);
    _messagesKey = null;
    _pushMessages(state);
    _pushGlobalVars(ref.read(globalVarsProvider));
    if (session != null) unawaited(_announce(runtime, session.id));
    // Anything changed while the frames were made.
    _onPlugins();
  }

  static List<PluginFileHandlerEntry> _fileHandlers(
    List<InstalledPlugin> plugins,
    PluginRuntimePayloadBuilder builder,
  ) => [
    for (final plugin in [...plugins]..sort((a, b) => a.id.compareTo(b.id)))
      // Attached files are staged in the plugin's files.
      if (plugin.allows(PluginPermission.files))
        for (final handler in plugin.manifest.fileHandlers)
          PluginFileHandlerEntry(
            pluginId: plugin.id,
            handler: handler,
            scripts: () => builder.fileHandlerScripts(plugin, handler),
          ),
  ];

  void _onActionFailed(Map<String, dynamic> failure) {
    if (!mounted) return;
    GlazeToast.show(
      context,
      failure['reason'] == 'missing-handler'
          ? 'plugins_action_missing'.tr()
          : 'plugins_action_failed'.tr(
              namedArgs: {
                'error': '${failure['message'] ?? failure['reason'] ?? '?'}',
              },
            ),
      isError: true,
    );
  }

  void _onSlowPlugin(String id) {
    if (!mounted || !_toldSlow.add(id)) return;
    final plugin = ref
        .read(enabledPluginsProvider)
        .where((x) => x.id == id)
        .firstOrNull;
    GlazeToast.show(
      context,
      'plugins_slow_send'.tr(
        namedArgs: {'name': plugin == null ? id : _name(plugin)},
      ),
      isWarning: true,
    );
  }

  /// Brings the running plugins in line with the enabled ones: only those
  /// that changed are stopped and started again.
  void _onPlugins() {
    final plugins = ref.read(enabledPluginsProvider);
    final runtime = _runtime;
    if (runtime == null ||
        _running == null ||
        plugins.isEmpty ||
        pluginsUseLayer(plugins) != (runtime.layer != null)) {
      unawaited(_restart());
      return;
    }
    if (_stopChanged(runtime, plugins) && !_updating) {
      unawaited(_startMissing(runtime));
    }
  }

  /// Stops the plugins that changed or went, before anything is awaited: a
  /// permission or address just taken away is out of reach at once. Whether
  /// some have to be started.
  bool _stopChanged(PluginChatRuntime runtime, List<InstalledPlugin> plugins) {
    final wanted = {for (final x in plugins) x.id: _keyOf(x)};
    final running = _running!;
    final stop = {
      for (final e in running.entries)
        if (wanted[e.key] != e.value) e.key,
    };
    running.removeWhere((id, _) => stop.contains(id));
    runtime.removePlugins(stop);
    return wanted.keys.any((id) => !running.containsKey(id));
  }

  Future<void> _startMissing(PluginChatRuntime runtime) async {
    _updating = true;
    try {
      while (mounted && identical(_runtime, runtime)) {
        final locale = _locale;
        final plugins = ref.read(enabledPluginsProvider);
        final missing = [
          for (final x in plugins)
            if (!_running!.containsKey(x.id)) x,
        ];
        if (missing.isEmpty) return;
        final payload = await _build!(missing);
        if (!mounted || !identical(_runtime, runtime)) return;
        // Changed again meanwhile: made anew from what they are now.
        final now = {
          for (final x in ref.read(enabledPluginsProvider)) x.id: _keyOf(x),
        };
        if (missing.any((x) => now[x.id] != _keyOf(x))) continue;
        _running!.addAll({for (final x in missing) x.id: _keyOf(x)});
        await runtime.addPlugins(payload, order: now.keys.toList());
        if (!mounted || !identical(_runtime, runtime)) return;
        if (locale != _locale) unawaited(_pushLocalization());
        final sessionId = _sessionId;
        if (sessionId != null) {
          unawaited(
            _announce(
              runtime,
              sessionId,
              only: {for (final x in missing) x.id},
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('[PluginChatHost] plugin restart failed: $e');
    } finally {
      _updating = false;
    }
  }

  Future<void> _pushLocalization() async {
    final runtime = _runtime;
    if (runtime == null) return;
    final locale = _locale ?? 'en';
    final store = await ref.read(pluginStoreProvider.future);
    final builder = PluginRuntimePayloadBuilder(store: store);
    await runtime.updateLocalization([
      for (final plugin in ref.read(enabledPluginsProvider))
        {
          'pluginId': plugin.id,
          'name': plugin
              .localizer(locale)
              .resolve(plugin.manifest.name, fallback: plugin.id),
          'i18n': plugin.catalogs.isEmpty
              ? null
              : plugin.localizer(locale).runtimeSnapshot(),
          'messageActions': await builder.messageActions(
            plugin,
            plugin.localizer(locale),
          ),
        },
    ]);
  }

  void _pushDock() => _runtime?.setDock(
    enabled: ref.read(pluginDockProvider),
    out: _undocked(ref.read(enabledPluginsProvider)),
    look: _dockLook,
  );

  static List<String> _undocked(List<InstalledPlugin>? plugins) => [
    for (final x in plugins ?? const <InstalledPlugin>[])
      if (!x.docked) x.id,
  ];

  void _pushMessages(ChatState? state) {
    final runtime = _runtime;
    final session = state?.session;
    if (runtime == null) return;
    final busy =
        state == null ||
        state.isGenerating ||
        state.isSendPending ||
        state.isPostGenRunning;
    final list = [
      for (final m in session?.messages ?? const [])
        {'id': m.id, 'role': m.role == 'user' ? 'user' : 'character'},
    ];
    final key = '${session?.id}|$busy|${list.map((m) => m['id']).join(',')}';
    if (key == _messagesKey) return;
    _messagesKey = key;
    runtime.setMessages(list, busy: busy, chatId: session?.id);
  }

  void _onChatState(ChatState? state) {
    final runtime = _runtime;
    final host = _host;
    if (runtime == null || host == null || state == null) return;
    _pushMessages(state);
    final session = state.session;
    if (session?.id != _sessionId) {
      final previous = _sessionId;
      _sessionId = session?.id;
      _chatSignature = null;
      _sharedChatVars = null;
      _snapshot = pluginMessageSignatures(session?.messages ?? const []);
      // The same names stand for this chat's own files now.
      runtime.filesChanged(null, const ['files/chat/']);
      if (previous != null) {
        runtime.dispatchEvent('chat:closed', {'chatId': previous});
      }
      if (session != null) unawaited(_announce(runtime, session.id));
      return;
    }
    if (session == null || state.isGenerating || state.isSendPending) return;
    unawaited(_checkChatUpdated());
    if (_sharedChatVars case final sent?
        when !sameSharedVariables(sent, session.sessionVars)) {
      _sharedChatVars = session.sessionVars;
      unawaited(_pushChatVars(host, session.id));
    }
    final changes = diffPluginMessages(_snapshot, session.messages);
    if (changes.isEmpty) return;
    _snapshot = pluginMessageSignatures(session.messages);
    final deleted = <String>{};
    for (final change in changes) {
      if (change.change == 'deleted') deleted.add(change.id);
      runtime.dispatchEvent('message:${change.change}', {
        'chatId': session.id,
        'change': change.change,
        'message': change.message == null
            ? {'id': change.id}
            : messageJson(
                change.message!,
                index: change.index,
                characterId: widget.charId,
              ),
      });
    }
    if (deleted.isNotEmpty) {
      unawaited(
        host.variables
            .forgetMessages(session.id, deleted)
            .catchError((Object _) {}),
      );
    }
  }

  /// Tells the Tavo plugins of chat variables something else changed: a
  /// `{{setvar}}` in the prompt, a deleted message. Read from the database,
  /// which is ahead of the chat's state while a plugin is writing.
  Future<void> _pushChatVars(ChatPluginApiHost host, String sessionId) async {
    try {
      final session = await ref.read(chatRepoProvider).getById(sessionId);
      if (!mounted || !identical(_host, host) || _sessionId != sessionId) {
        return;
      }
      if (session == null) return;
      host.pushSharedVariables(
        'chat',
        readSharedVariables({...session.sessionVars}),
      );
    } catch (e) {
      debugPrint('[PluginChatHost] chat variables not sent: ${e.runtimeType}');
    }
  }

  /// The same for the app's global variables.
  void _pushGlobalVars(Map<String, String> vars) =>
      _host?.pushSharedVariables('global', readSharedVariables({...vars}));

  /// Tells the frames, or those of the plugins [only], that the chat is open.
  Future<void> _announce(
    PluginChatRuntime runtime,
    String sessionId, {
    Set<String>? only,
  }) async {
    final host = _host;
    if (host == null) return;
    for (final plugin in ref.read(enabledPluginsProvider)) {
      if (only != null && !only.contains(plugin.id)) continue;
      if (!plugin.allows(PluginPermission.variables)) continue;
      try {
        if (plugin.manifest.compat == kTavoCompat) {
          // Reading moves what the plugin had to itself to the shared
          // variables; all of them are sent below, once that is done.
          await host.variables.read(
            plugin.id,
            PluginVariableStore.tavoChatScope,
            sessionId,
          );
          continue;
        }
        runtime.pushVars(
          plugin.id,
          'chat',
          await host.variables.read(plugin.id, 'chat', sessionId),
        );
      } catch (_) {
        // A session that vanished mid-switch has no variables to push.
      }
    }
    if (!mounted || !identical(_host, host) || _sessionId != sessionId) return;
    await _pushChatVars(host, sessionId);
    if (!mounted || !identical(_host, host) || _sessionId != sessionId) return;
    await host.adoptChatVariables();
    if (!mounted || !identical(_host, host) || _sessionId != sessionId) return;
    final session = ref.read(chatProvider(widget.charId)).value?.session;
    if (session == null || session.id != sessionId) return;
    _sharedChatVars = session.sessionVars;
    final Map<String, Object?> chat;
    try {
      chat = await chatJson(host, session, skipUnreadableLorebooks: true);
    } catch (e) {
      debugPrint('[PluginChatHost] chat:opened not sent: ${e.runtimeType}');
      return;
    }
    if (!identical(_runtime, runtime) || _sessionId != sessionId) return;
    final event = {'chatId': sessionId, 'chat': chat};
    if (only != null) {
      for (final id in only) {
        runtime.dispatchEvent('chat:opened', event, only: id);
      }
      return;
    }
    _chatSignature = _signature(chat);
    runtime.dispatchEvent('chat:opened', event);
  }

  /// The settings of a chat a change of which is worth a `chat:updated`;
  /// counts and times move with every message.
  static String _signature(Map<String, Object?> chat) => jsonEncode({
    for (final e in chat.entries)
      if (e.key != 'messageCount' && e.key != 'updatedAt') e.key: e.value,
  });

  /// Sends `chat:updated` when the open chat's name, persona, preset or
  /// lorebooks changed since it was last sent.
  Future<void> _checkChatUpdated() async {
    final runtime = _runtime;
    final host = _host;
    final sessionId = _sessionId;
    if (runtime == null || host == null || sessionId == null) return;
    if (_chatSignature == null) return;
    final session = ref.read(chatProvider(widget.charId)).value?.session;
    if (session == null || session.id != sessionId) return;
    final Map<String, Object?> chat;
    try {
      chat = await chatJson(host, session);
    } catch (_) {
      return;
    }
    if (!mounted || !identical(_runtime, runtime) || _sessionId != sessionId) {
      return;
    }
    final signature = _signature(chat);
    if (signature == _chatSignature) return;
    _chatSignature = signature;
    runtime.dispatchEvent('chat:updated', {'chatId': sessionId, 'chat': chat});
  }

  /// What the frames of a plugin are built from. Permissions that ask are
  /// checked on each call, so switching them needs no restart.
  static String _keyOf(InstalledPlugin x) => jsonEncode([
    x.installedAt,
    x.dataRevision,
    x.config,
    [
      for (final r in x.revoked.toList()..sort())
        if (!PluginPermission.asking.contains(r)) r,
    ],
    x.allowedHosts?.toList()?..sort(),
    x.localNetwork,
  ]);

  static String _runtimeKey(List<InstalledPlugin>? plugins) => [
    for (final x in plugins ?? const <InstalledPlugin>[]) '${x.id}${_keyOf(x)}',
  ].join('\n');

  @override
  Widget build(BuildContext context) {
    ref.listen(chatBridgeRegistryProvider(widget.charId), (prev, next) {
      if (!identical(prev, next)) unawaited(_restart());
    });
    ref.listen(pluginLayerRegistryProvider(widget.charId), (prev, next) {
      if (!identical(prev, next)) unawaited(_restart());
    });
    ref.listen(enabledPluginsProvider, (prev, next) {
      if (_runtimeKey(prev) != _runtimeKey(next)) {
        _onPlugins();
      } else if (!listEquals(_undocked(prev), _undocked(next))) {
        _pushDock();
      }
    });
    ref.listen(pluginDockProvider, (_, _) => _pushDock());
    ref.listen(
      chatProvider(widget.charId),
      (_, next) => _onChatState(next.value),
    );
    ref.listen(globalVarsProvider, (prev, next) {
      if (prev == null || !sameSharedVariables(prev, next)) {
        _pushGlobalVars(next);
      }
    });
    // The chat's persona, preset and lorebooks live outside its session.
    ref.listen(personaConnectionsProvider, (_, _) => _checkChatUpdated());
    ref.listen(presetConnectionsProvider, (_, _) => _checkChatUpdated());
    ref.listen(lorebookActivationsProvider, (_, _) => _checkChatUpdated());
    // A book turned global or bound to the character applies to the chat too.
    ref.listen(lorebooksProvider, (_, _) => _checkChatUpdated());
    return widget.child;
  }
}
