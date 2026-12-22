import 'dart:convert';

import 'package:drift/drift.dart';

import '../app_db.dart';
import '../../models/api_config.dart';
import '../../application/sync_repo_interfaces.dart';
import '../../models/extra_request_parameter.dart';
import '../../llm/history_trim.dart';
import '../../llm/transport/endpoint_normalizer.dart';
import '../../services/credentials/credential_filter.dart';
import '../../services/credentials/secret_box.dart';

/// The API connections. Keys, and credentials in extra request parameters, are
/// sealed in the database (see [SecretBox]); everything outside this class
/// sees them in plain text.
class ApiConfigRepo implements SyncApiConfigStore {
  final AppDatabase _db;
  ApiConfigRepo(this._db);

  @override
  Future<List<ApiConfig>> getAll() async {
    final rows = await _db.select(_db.apiConfigs).get();
    return rows.map(_toModel).toList();
  }

  @override
  Future<ApiConfig?> getById(String id) async {
    final row = await (_db.select(
      _db.apiConfigs,
    )..where((t) => t.configId.equals(id))).getSingleOrNull();
    return row != null ? _toModel(row) : null;
  }

  /// [config] as [put] stores it, with its endpoints in canonical form. A
  /// sealed key from a device this one cannot read (an older version syncs
  /// it as it stands) counts as none.
  static ApiConfig persisted(ApiConfig config) => config.copyWith(
    apiKey: SecretBox.instance.open(config.apiKey) ?? '',
    embeddingApiKey: SecretBox.instance.open(config.embeddingApiKey) ?? '',
    extraRequestParameters: [
      for (final p in config.extraRequestParameters) _openParameter(p),
    ],
    endpoint: EndpointNormalizer.persistedLlmEndpoint(
      raw: config.endpoint,
      protocol: config.protocol,
      model: config.model,
      stream: config.stream,
      useResponsesApi: config.useResponsesApi,
    ),
    embeddingEndpoint: EndpointNormalizer.persistedEmbeddingEndpoint(
      config.embeddingEndpoint,
    ),
  );

  @override
  Future<void> put(ApiConfig config) async {
    final next = persisted(config);
    await _db.transaction(() async {
      var companion = _toCompanion(next);
      if (next.apiKey.isEmpty ||
          next.embeddingApiKey.isEmpty ||
          next.extraRequestParameters.any((p) => p.value.isEmpty)) {
        final row = await (_db.select(
          _db.apiConfigs,
        )..where((t) => t.configId.equals(next.id))).getSingleOrNull();
        if (row != null) companion = _keepLocked(companion, next, row);
      }
      await _db.into(_db.apiConfigs).insertOnConflictUpdate(companion);
    });
  }

  /// Keys in [row] that cannot be opened now show as empty; saving that back
  /// must not remove them. They stay as long as the address does.
  ApiConfigsCompanion _keepLocked(
    ApiConfigsCompanion next,
    ApiConfig config,
    ApiConfigRow row,
  ) {
    final box = SecretBox.instance;
    var out = next;
    if (CredentialFilter.originOf(config.endpoint) ==
        CredentialFilter.originOf(row.endpoint ?? '')) {
      if (config.apiKey.isEmpty && box.isLocked(row.apiKey)) {
        out = out.copyWith(apiKey: Value(row.apiKey));
      }
      if (box.holdsLocked(row.extraRequestParametersJson)) {
        final before = [
          for (final p
              in jsonDecode(row.extraRequestParametersJson) as List<dynamic>)
            if (p is Map && box.isLocked('${p['value']}')) p,
        ];
        out = out.copyWith(
          extraRequestParametersJson: Value(
            jsonEncode([
              for (final p
                  in jsonDecode(next.extraRequestParametersJson.value)
                      as List<dynamic>)
                (p as Map)['value'] == ''
                    ? before.where((b) => b['key'] == p['key']).firstOrNull ?? p
                    : p,
            ]),
          ),
        );
      }
    }
    if (config.embeddingApiKey.isEmpty &&
        box.isLocked(row.embeddingApiKey) &&
        CredentialFilter.originOf(config.embeddingEndpoint) ==
            CredentialFilter.originOf(row.embeddingEndpoint ?? '')) {
      out = out.copyWith(embeddingApiKey: Value(row.embeddingApiKey));
    }
    return out;
  }

  /// Connections with a key that cannot be opened on this device, by id.
  Future<Set<String>> lockedIds() async => {
    for (final row in await _db.select(_db.apiConfigs).get())
      if (SecretBox.instance.isLocked(row.apiKey) ||
          SecretBox.instance.isLocked(row.embeddingApiKey) ||
          SecretBox.instance.holdsLocked(row.extraRequestParametersJson))
        row.configId,
  };

  /// Stored connections whose keys cannot be opened, as they are, for putting
  /// back with [restoreLocked] after the table was replaced.
  Future<List<ApiConfigRow>> lockedRows() async {
    final ids = await lockedIds();
    if (ids.isEmpty) return const [];
    return (_db.select(
      _db.apiConfigs,
    )..where((t) => t.configId.isIn(ids))).get();
  }

  Future<void> restoreLocked(List<ApiConfigRow> rows) async {
    for (final row in rows) {
      final config = await getById(row.configId);
      if (config == null) {
        await _db.into(_db.apiConfigs).insert(row);
      } else {
        await _db
            .into(_db.apiConfigs)
            .insertOnConflictUpdate(
              _keepLocked(_toCompanion(config), config, row),
            );
      }
    }
  }

  /// The columns of `api_configs` that can hold a key.
  static const keyColumns = ['api_key', 'embedding_api_key', _parametersColumn];
  static const _parametersColumn = 'extra_request_parameters_json';

  /// [raw], the text stored in one of [keyColumns], with its keys sealed.
  static String sealColumn(String column, String raw) =>
      column == _parametersColumn
      ? sealParametersJson(raw)
      : SecretBox.instance.seal(raw);

  /// A stored list of extra request parameters with every value that may be a
  /// credential sealed.
  static String sealParametersJson(String json) {
    final Object? list;
    try {
      list = jsonDecode(json);
    } on FormatException {
      return json;
    }
    if (list is! List) return json;
    final sealed = jsonEncode([
      for (final p in list)
        p is Map && p['value'] is String && _isCredential(p)
            ? {...p, 'value': SecretBox.instance.seal(p['value'] as String)}
            : p,
    ]);
    return SecretBox.holdsSealed(sealed) ? sealed : json;
  }

  static bool _isCredential(Map<dynamic, dynamic> parameter) =>
      CredentialFilter.holdsCredentials('request_parameters', [parameter]);

  /// Switched off when it cannot be opened: left on, it would be sent empty.
  static ExtraRequestParameter _openParameter(ExtraRequestParameter p) {
    final value = SecretBox.instance.open(p.value);
    return value == null
        ? p.copyWith(value: '', enabled: false)
        : p.copyWith(value: value);
  }

  @override
  Future<void> delete(String id) async {
    await (_db.delete(
      _db.apiConfigs,
    )..where((t) => t.configId.equals(id))).go();
  }

  Future<void> putFromMap(Map<String, dynamic> m) async {
    final config = ApiConfig.fromJson(m);
    await put(config);
  }

  ApiConfig _toModel(ApiConfigRow c) => ApiConfig(
    id: c.configId,
    name: c.name,
    providerId: c.providerId,
    protocol: c.protocol,
    endpoint: c.endpoint ?? '',
    apiKey: SecretBox.instance.open(c.apiKey) ?? '',
    model: c.model ?? '',
    mode: c.mode,
    maxTokens: c.maxTokens,
    contextSize: c.contextSize,
    historyTrimMode: HistoryTrimMode.normalize(c.historyTrimMode),
    historyTrimTriggerPercent: c.historyTrimTriggerPercent,
    historyTrimStepPercent: c.historyTrimStepPercent,
    temperature: c.temperature,
    topP: c.topP,
    topK: c.topK,
    frequencyPenalty: c.frequencyPenalty,
    presencePenalty: c.presencePenalty,
    stream: c.stream,
    reasoningEffort: c.reasoningEffort ?? 'medium',
    requestReasoning: c.requestReasoning,
    useResponsesApi: c.useResponsesApi,
    showNativeReasoning: c.showNativeReasoning,
    reasoningHistoryCount: c.reasoningHistoryCount,
    excludeReasoningFromContextBudget: c.excludeReasoningFromContextBudget,
    reasoningTagStart: c.reasoningTagStart,
    reasoningTagEnd: c.reasoningTagEnd,
    embeddingUseSame: c.embeddingUseSame,
    embeddingEnabled: c.embeddingEnabled,
    embeddingEndpoint: c.embeddingEndpoint ?? '',
    embeddingApiKey: SecretBox.instance.open(c.embeddingApiKey) ?? '',
    embeddingModel: c.embeddingModel ?? '',
    embeddingMaxChunkTokens: c.embeddingMaxChunkTokens,
    embeddingRequestsPerMinute: c.embeddingRequestsPerMinute,
    embeddingLlmPresetId: c.embeddingLlmPresetId,
    omitTemperature: c.omitTemperature,
    omitTopP: c.omitTopP,
    omitTopK: c.omitTopK,
    omitFrequencyPenalty: c.omitFrequencyPenalty,
    omitPresencePenalty: c.omitPresencePenalty,
    omitReasoning: c.omitReasoning,
    omitReasoningEffort: c.omitReasoningEffort,
    cacheControlTtl: c.cacheControlTtl,
    cacheBreakpointMode: c.cacheBreakpointMode,
    sessionIdMode: c.sessionIdMode,
    promptPostProcessing: c.promptPostProcessing,
    firstChunkTimeoutMs: c.firstChunkTimeoutMs,
    firstChunkTimeoutOverridesNetwork: c.firstChunkTimeoutOverridesNetwork,
    useSystemInstruction: c.useSystemInstruction,
    tokenizer: c.tokenizer,
    toolCalling: c.toolCalling,
    disabledToolGroups: _decodeStringList(c.disabledToolGroupsJson),
    extraRequestParameters:
        (jsonDecode(c.extraRequestParametersJson) as List<dynamic>)
            .map(
              (value) => _openParameter(
                ExtraRequestParameter.fromJson(
                  Map<String, dynamic>.from(value as Map),
                ),
              ),
            )
            .toList(growable: false),
  );

  ApiConfigsCompanion _toCompanion(ApiConfig m) => ApiConfigsCompanion(
    configId: Value(m.id),
    name: Value(m.name),
    providerId: Value(m.providerId),
    protocol: Value(m.protocol),
    endpoint: Value(m.endpoint),
    apiKey: Value(SecretBox.instance.seal(m.apiKey)),
    model: Value(m.model),
    mode: Value(m.mode),
    maxTokens: Value(m.maxTokens),
    contextSize: Value(m.contextSize),
    historyTrimMode: Value(HistoryTrimMode.normalize(m.historyTrimMode)),
    historyTrimTriggerPercent: Value(m.historyTrimTriggerPercent),
    historyTrimStepPercent: Value(m.historyTrimStepPercent),
    temperature: Value(m.temperature),
    topP: Value(m.topP),
    topK: Value(m.topK),
    frequencyPenalty: Value(m.frequencyPenalty),
    presencePenalty: Value(m.presencePenalty),
    stream: Value(m.stream),
    reasoningEffort: Value(m.reasoningEffort),
    requestReasoning: Value(m.requestReasoning),
    useResponsesApi: Value(m.useResponsesApi),
    showNativeReasoning: Value(m.showNativeReasoning),
    includeLastReasoning: Value(m.reasoningHistoryCount != 0),
    reasoningHistoryCount: Value(m.reasoningHistoryCount),
    excludeReasoningFromContextBudget: Value(
      m.excludeReasoningFromContextBudget,
    ),
    reasoningTagStart: Value(m.reasoningTagStart),
    reasoningTagEnd: Value(m.reasoningTagEnd),
    embeddingUseSame: Value(m.embeddingUseSame),
    embeddingEnabled: Value(m.embeddingEnabled),
    embeddingEndpoint: Value(m.embeddingEndpoint),
    embeddingApiKey: Value(SecretBox.instance.seal(m.embeddingApiKey)),
    embeddingModel: Value(m.embeddingModel),
    embeddingMaxChunkTokens: Value(m.embeddingMaxChunkTokens),
    embeddingRequestsPerMinute: Value(m.embeddingRequestsPerMinute),
    embeddingLlmPresetId: Value(m.embeddingLlmPresetId),
    omitTemperature: Value(m.omitTemperature),
    omitTopP: Value(m.omitTopP),
    omitTopK: Value(m.omitTopK),
    omitFrequencyPenalty: Value(m.omitFrequencyPenalty),
    omitPresencePenalty: Value(m.omitPresencePenalty),
    omitReasoning: Value(m.omitReasoning),
    omitReasoningEffort: Value(m.omitReasoningEffort),
    cacheControlTtl: Value(m.cacheControlTtl),
    cacheBreakpointMode: Value(m.cacheBreakpointMode),
    sessionIdMode: Value(m.sessionIdMode),
    promptPostProcessing: Value(m.promptPostProcessing),
    firstChunkTimeoutMs: Value(m.firstChunkTimeoutMs),
    firstChunkTimeoutOverridesNetwork: Value(
      m.firstChunkTimeoutOverridesNetwork,
    ),
    useSystemInstruction: Value(m.useSystemInstruction),
    tokenizer: Value(m.tokenizer),
    toolCalling: Value(m.toolCalling),
    disabledToolGroupsJson: Value(jsonEncode(m.disabledToolGroups)),
    extraRequestParametersJson: Value(
      sealParametersJson(
        jsonEncode(
          m.extraRequestParameters.map((value) => value.toJson()).toList(),
        ),
      ),
    ),
  );

  static List<String> _decodeStringList(String json) {
    try {
      final decoded = jsonDecode(json);
      if (decoded is List) return decoded.whereType<String>().toList();
    } catch (_) {}
    return const [];
  }
}
