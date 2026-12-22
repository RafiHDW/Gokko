import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../db/repositories/api_config_repo.dart';
import '../../llm/transport/llm_protocol.dart';
import '../../models/api_config.dart';
import '../../models/extra_request_parameter.dart';
import 'credential_filter.dart';

/// The credentials of API connections: taken out before a connection leaves
/// without keys, and kept on this device when one arrives without them.
abstract final class ConnectionKeys {
  static ApiConfig strip(ApiConfig config) => config.copyWith(
    apiKey: '',
    embeddingApiKey: '',
    endpoint: CredentialFilter.stripUrl(config.endpoint),
    embeddingEndpoint: CredentialFilter.stripUrl(config.embeddingEndpoint),
    extraRequestParameters: [
      for (final p in config.extraRequestParameters)
        ExtraRequestParameter.fromJson(
          CredentialFilter.stripParameter(p.toJson()),
        ),
    ],
  );

  static bool holdsKeys(ApiConfig config) => strip(config) != config;

  /// [incoming] with each gap filled from the connection of the same id in
  /// [local]. A key follows only to the host it was used with.
  ///
  /// `kept` are connections of this device whose key found no place: the
  /// arriving connection of that id goes to another host, or, with
  /// [keepMissing], there is none. They are to be stored next to the others.
  static ({List<ApiConfig> connections, List<ApiConfig> kept}) merge(
    List<ApiConfig> incoming,
    List<ApiConfig> local, {
    required bool keepMissing,
  }) {
    final mine = {for (final c in local) c.id: ApiConfigRepo.persisted(c)};
    final connections = <ApiConfig>[];
    final kept = <ApiConfig>[];
    final ids = <String>{};
    for (final raw in incoming) {
      final next = ApiConfigRepo.persisted(raw);
      ids.add(next.id);
      final own = mine[next.id];
      connections.add(own == null ? next : _fill(next, own));
      if (own != null && _strands(next, own)) kept.add(_copyOf(own));
    }
    if (keepMissing) {
      for (final own in mine.values) {
        if (!ids.contains(own.id) && holdsKeys(own)) kept.add(own);
      }
    }
    return (
      connections: connections,
      kept: [
        for (final c in kept)
          if (!ids.contains(c.id)) c,
      ],
    );
  }

  static ApiConfig _fill(ApiConfig next, ApiConfig own) {
    var out = next;
    if (_llmOrigin(next) == _llmOrigin(own)) {
      out = out.copyWith(
        apiKey: next.apiKey.isEmpty ? own.apiKey : next.apiKey,
        endpoint: CredentialFilter.refillUrl(next.endpoint, own.endpoint),
        extraRequestParameters: [
          for (final p in next.extraRequestParameters)
            ExtraRequestParameter.fromJson(
              CredentialFilter.refillParameter(p.toJson(), [
                for (final o in own.extraRequestParameters)
                  if (o.key == p.key) o.toJson(),
              ]),
            ),
        ],
      );
    }
    if (_embeddingOrigin(next) == _embeddingOrigin(own)) {
      out = out.copyWith(
        embeddingApiKey: next.embeddingApiKey.isEmpty
            ? own.embeddingApiKey
            : next.embeddingApiKey,
        embeddingEndpoint: CredentialFilter.refillUrl(
          next.embeddingEndpoint,
          own.embeddingEndpoint,
        ),
      );
    }
    return out;
  }

  /// Whether taking [next] would lose a key of [own]: it arrived without
  /// one, for another host.
  static bool _strands(ApiConfig next, ApiConfig own) {
    if (!holdsKeys(own)) return false;
    final bare = strip(own);
    final llm =
        own.apiKey.isNotEmpty ||
        own.endpoint != bare.endpoint ||
        own.extraRequestParameters.toString() !=
            bare.extraRequestParameters.toString();
    final embedding =
        own.embeddingApiKey.isNotEmpty ||
        own.embeddingEndpoint != bare.embeddingEndpoint;
    return llm && next.apiKey.isEmpty && _llmOrigin(next) != _llmOrigin(own) ||
        embedding &&
            next.embeddingApiKey.isEmpty &&
            _embeddingOrigin(next) != _embeddingOrigin(own);
  }

  /// The same id every time, so repeating the restore adds no second copy.
  static ApiConfig _copyOf(ApiConfig own) {
    final origin = '${_llmOrigin(own)} ${_embeddingOrigin(own)}';
    final tag = sha256.convert(utf8.encode(origin)).toString().substring(0, 8);
    return own.copyWith(id: '${own.id}-$tag');
  }

  static String _llmOrigin(ApiConfig c) =>
      c.protocol == LlmProtocol.openrouter || c.endpoint.trim().isEmpty
      ? 'protocol:${c.protocol}'
      : CredentialFilter.originOf(c.endpoint);

  static String _embeddingOrigin(ApiConfig c) =>
      c.embeddingEndpoint.trim().isEmpty
      ? 'llm:${_llmOrigin(c)}'
      : CredentialFilter.originOf(c.embeddingEndpoint);

  /// Connections that cannot work until the user adds a key, among [ids]
  /// known to have had one; without that list (older backups), those with an
  /// address outside this computer and no key.
  static List<ApiConfig> missingKeys(
    List<ApiConfig> connections, {
    Set<String>? ids,
  }) => [
    for (final c in connections)
      if (ids != null
          ? ids.contains(c.id) && !holdsKeys(c)
          : c.apiKey.isEmpty &&
                c.embeddingApiKey.isEmpty &&
                !_isLocal(c.endpoint) &&
                (c.endpoint.isNotEmpty || c.protocol == LlmProtocol.openrouter))
        c,
  ];

  static final _localHost = RegExp(
    r'^https?://(?:localhost|127\.|10\.|192\.168\.|172\.(?:1[6-9]|2\d|3[01])\.|\[?::1|[^/.:]+(?:[:/]|$)|[^/:]+\.local(?:[:/]|$))',
  );

  static bool _isLocal(String endpoint) => _localHost.hasMatch(endpoint);
}
