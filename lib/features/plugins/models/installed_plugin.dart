import '../services/plugin_localizer.dart';
import 'plugin_manifest.dart';
import 'plugin_settings_schema.dart';

/// Registry key of [InstalledPlugin.review].
const String kPluginReviewKey = 'reviewPermissions';

/// Registry key of [InstalledPlugin.linkHosts].
const String kPluginLinkHostsKey = 'linkHosts';

/// What was newly found in an installed plugin and waits for the user's
/// decision. All of it is off until then.
class PluginAccessReview {
  const PluginAccessReview({
    this.permissions = const {},
    this.hosts = const {},
  });

  static const none = PluginAccessReview();

  final Set<String> permissions;
  final Set<String> hosts;

  bool get isEmpty => permissions.isEmpty && hosts.isEmpty;
  bool get isNotEmpty => !isEmpty;

  PluginAccessReview without({
    Iterable<String> permissions = const [],
    Iterable<String> hosts = const [],
  }) => PluginAccessReview(
    permissions: this.permissions.difference(permissions.toSet()),
    hosts: this.hosts.difference(hosts.toSet()),
  );

  PluginAccessReview merge(PluginAccessReview other) => PluginAccessReview(
    permissions: {...permissions, ...other.permissions},
    hosts: {...hosts, ...other.hosts},
  );

  static PluginAccessReview parse(Object? raw) {
    if (raw is! Map) return none;
    Set<String> names(Object? v) => {if (v is List) ...v.whereType<String>()};
    return PluginAccessReview(
      permissions: names(raw['permissions']),
      hosts: names(raw['hosts']),
    );
  }

  Map<String, Object?> toJson() => {
    'permissions': permissions.toList(),
    'hosts': hosts.toList(),
  };
}

/// Registry key saying the user was told that a Tavo plugin's variables are
/// the chat's and the app's own. A plugin installed before that was so lacks
/// it, and has to be allowed again.
const String kPluginSharedVariablesKey = 'sharedVariables';

/// A plugin unpacked under `<data>/plugins/<id>/` plus its saved state.
class InstalledPlugin {
  const InstalledPlugin({
    required this.manifest,
    required this.directory,
    required this.enabled,
    required this.installedAt,
    this.config = const {},
    this.catalogs = const {},
    this.grants = const {},
    this.revoked = const {},
    this.networkHosts,
    this.blockedHosts = const {},
    this.localNetwork = false,
    this.linkHosts = const {},
    this.docked = true,
    this.hubSlug,
    this.hubDeclined = false,
    this.foundInCode = const {},
    this.hostsFoundInCode = const {},
    this.review = PluginAccessReview.none,
    this.dataRevision = 0,
    this.suspended = false,
  });

  final PluginManifest manifest;
  final String directory;
  final bool enabled;
  final int installedAt;

  /// User overrides of settings values, by schema key.
  final Map<String, Object?> config;

  /// Locale tag → flat catalog.
  final Map<String, Map<String, String>> catalogs;

  /// Asking permissions the user allowed for good (`PluginPermission` names).
  final Set<String> grants;

  /// Manifest permissions the user switched off.
  final Set<String> revoked;

  /// With `network` allowed: null for any host, else the listed-hosts mode
  /// and the hosts the user allowed besides the manifest's.
  final Set<String>? networkHosts;

  /// Manifest hosts the user switched off in the listed-hosts mode; the rest
  /// of the manifest's hosts are allowed.
  final Set<String> blockedHosts;

  /// With `network` allowed: whether the plugin may also reach devices on
  /// the user's own network (loopback, private and link-local addresses)
  /// and use unencrypted http/ws.
  final bool localNetwork;

  /// Hosts the user decided on when the plugin wanted to open a link there:
  /// true opens links without asking, false never opens them.
  final Map<String, bool> linkHosts;

  /// Whether its floating buttons go into the shared plugin button
  /// (`pluginDockProvider`); off, they stay where the plugin puts them.
  final bool docked;

  /// Whether it draws over the chat, where its floating buttons are.
  bool get hasChatPanels =>
      manifest.panels.any((x) => x.placement == PluginPanelPlacement.chat);

  /// Followed Hub page, either from a Hub install or explicit opt-in.
  final String? hubSlug;

  /// An explicit No survives file updates. Dismissal leaves this unset.
  final bool hubDeclined;

  bool get canOfferHubUpdates =>
      hubSlug == null &&
      !hubDeclined &&
      (manifest.author?.trim().isNotEmpty ?? false);

  /// Of a converted package's permissions, those its manifest does not name
  /// and that were read off its scripts instead.
  final Set<String> foundInCode;

  /// Of a converted package's hosts, those read off its scripts. The plugin
  /// never said it needs them, so unlike the hosts a manifest lists they are
  /// off until the user adds them to [networkHosts].
  final Set<String> hostsFoundInCode;

  /// What was found after the plugin was installed, or came with an update,
  /// and that the user has not decided on yet.
  final PluginAccessReview review;

  /// Any-address internet was allowed before [review]'s hosts were known. It
  /// is held to the hosts already approved until the user has looked at them.
  bool get networkAwaitsReview =>
      networkHosts == null &&
      review.hosts.isNotEmpty &&
      allows(PluginPermission.network);

  /// Bumped when the plugin's data is replaced or cleared, so its running
  /// frames start over on the new data. Not saved.
  final int dataRevision;

  /// Set while the plugin's data is being replaced or cleared: its frames
  /// are stopped and its calls refused, so nothing it still had running
  /// writes the old data back. Not saved.
  final bool suspended;

  /// The host rules the plugin may reach in the listed-hosts mode, or null
  /// for any host.
  Set<String>? get allowedHosts {
    final extra = networkHosts;
    if (extra == null && review.hosts.isEmpty) return null;
    return {
      for (final h in manifest.hosts)
        if (isManifestHostOn(h)) h,
      ...?extra,
    };
  }

  /// Whether [host], one of the manifest's, is switched on in the
  /// listed-hosts mode.
  bool isManifestHostOn(String host) {
    final extra = networkHosts;
    if (extra == null && review.hosts.contains(host)) return false;
    return hostsFoundInCode.contains(host)
        ? extra == null || extra.contains(host)
        : !blockedHosts.contains(host);
  }

  /// Whether the plugin may reach [host] at all.
  bool allowsHost(String host) {
    if (!allows(PluginPermission.network)) return false;
    final list = allowedHosts;
    return list == null || pluginHostAllowed(list, host);
  }

  String get id => manifest.id;

  /// Whether the manifest asks for [permission] and the user has not taken
  /// it away.
  bool allows(String permission) =>
      manifest.hasPermission(permission) && !revoked.contains(permission);

  InstalledPlugin copyWith({
    bool? enabled,
    Map<String, Object?>? config,
    Set<String>? grants,
    Set<String>? revoked,
    Set<String>? Function()? networkHosts,
    Set<String>? blockedHosts,
    bool? localNetwork,
    Map<String, bool>? linkHosts,
    bool? docked,
    int? dataRevision,
    bool? suspended,
    String? hubSlug,
    bool? hubDeclined,
    PluginAccessReview? review,
  }) => InstalledPlugin(
    manifest: manifest,
    directory: directory,
    enabled: enabled ?? this.enabled,
    installedAt: installedAt,
    config: config ?? this.config,
    catalogs: catalogs,
    grants: grants ?? this.grants,
    revoked: revoked ?? this.revoked,
    networkHosts: networkHosts == null ? this.networkHosts : networkHosts(),
    blockedHosts: blockedHosts ?? this.blockedHosts,
    localNetwork: localNetwork ?? this.localNetwork,
    linkHosts: linkHosts ?? this.linkHosts,
    docked: docked ?? this.docked,
    hubSlug: hubSlug ?? this.hubSlug,
    hubDeclined: hubDeclined ?? this.hubDeclined,
    foundInCode: foundInCode,
    hostsFoundInCode: hostsFoundInCode,
    review: review ?? this.review,
    dataRevision: dataRevision ?? this.dataRevision,
    suspended: suspended ?? this.suspended,
  );

  PluginLocalizer localizer(String requestedLocale) => PluginLocalizer(
    catalogs: catalogs,
    defaultLocale: manifest.defaultLocale,
    requestedLocale: requestedLocale,
  );

  /// Saved value, else schema default, for every keyed field — what
  /// `glaze.plugin.settings.all()` returns.
  Map<String, Object?> effectiveConfig(PluginLocalizer localizer) {
    final out = <String, Object?>{};
    for (final field in manifest.settings) {
      final key = field.key;
      if (key == null) continue;
      out[key] = config.containsKey(key)
          ? config[key]
          : defaultFor(field, localizer);
    }
    return out;
  }

  static Object? defaultFor(
    PluginSettingField field,
    PluginLocalizer localizer,
  ) {
    final d = field.defaultValue;
    return d is PluginText ? localizer.resolve(d) : d;
  }

  Map<String, Object?> toRecord() => {
    'id': id,
    'enabled': enabled,
    'installedAt': installedAt,
    'config': config,
    'grants': grants.toList(),
    'revoked': revoked.toList(),
    'networkHosts': networkHosts?.toList(),
    'blockedHosts': blockedHosts.toList(),
    'localNetwork': localNetwork,
    if (linkHosts.isNotEmpty) kPluginLinkHostsKey: linkHosts,
    if (!docked) 'dock': false,
    'hub': ?hubSlug,
    if (hubDeclined) 'hubDeclined': true,
    if (review.isNotEmpty) kPluginReviewKey: review.toJson(),
    if (manifest.compat == 'tavo') kPluginSharedVariablesKey: true,
  };
}
