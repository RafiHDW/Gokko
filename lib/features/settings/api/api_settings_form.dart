import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/repositories/api_config_repo.dart';
import '../../../core/models/api_config.dart';
import '../../../core/state/db_provider.dart';
import '../../chat/state/cached_token_breakdown.dart';
import '../api_config_draft.dart';
import '../api_list_provider.dart';

/// The factory values every reset affordance of the API form restores.
///
/// A plain [ApiConfig] with nothing but an id carries every `@Default` the
/// model declares, so the numbers live in one place: the model.
const apiDefaults = ApiConfig(id: '');

/// The connection being edited: its text fields, its other values and the
/// debounced save.
///
/// [activeApiConfigProvider] stays the only answer to "which connection and
/// model is in use", for Setup and for chat. The form follows it, and an edit
/// is always written to the connection it was made on.
class ApiSettingsForm extends ChangeNotifier {
  ApiSettingsForm(this._container) {
    _open.add(this);
    for (final field in _fields) {
      field.addListener(_onTextChanged);
    }
  }

  /// The forms on screen: Setup's own, and one opened over a chat.
  static final _open = <ApiSettingsForm>{};

  /// [dropEditsOf] for every form, since the list a connection is deleted from
  /// need not be on the same screen as the form.
  static Future<void> dropAllEditsOf(Set<String> ids) =>
      Future.wait([for (final form in _open) form.dropEditsOf(ids)]);

  static const _debounce = Duration(milliseconds: 800);

  /// Saves go through the container rather than a `WidgetRef`: the flush on
  /// the way out finishes after the screen is unmounted.
  final ProviderContainer _container;

  final name = TextEditingController();
  final endpoint = TextEditingController();
  final apiKey = TextEditingController();
  final model = TextEditingController();
  final maxTokens = TextEditingController();
  final contextSize = TextEditingController();
  final firstChunkTimeout = TextEditingController();
  final reasoningHistoryCount = TextEditingController();

  List<TextEditingController> get _fields => [
    name,
    endpoint,
    apiKey,
    model,
    maxTokens,
    contextSize,
    firstChunkTimeout,
    reasoningHistoryCount,
  ];

  /// Everything the form holds besides the text fields.
  ApiConfig values = apiDefaults;

  /// The stored connection the form shows, as last loaded or saved.
  ApiConfig? _row;
  List<String> _texts = const [];
  Timer? _timer;
  bool _loading = false;
  bool _disposed = false;

  /// Saves run one after another, each reading the row the last one wrote.
  Future<void> _writes = Future.value();
  int _writing = 0;

  /// The connection the form is on, or null before one is loaded.
  String? get configId => _row?.id;

  /// Counts the rows loaded, so a field that keeps text of its own can start
  /// over when the form does.
  int get revision => _revision;
  int _revision = 0;

  bool get hasPendingEdit => _timer?.isActive ?? false;

  int get typedMaxTokens =>
      int.tryParse(maxTokens.text.trim()) ??
      _row?.maxTokens ??
      apiDefaults.maxTokens;

  /// The context size as the next save will store it: an unparsable field
  /// keeps the stored value, the same fallback [ApiConfigDraft] applies.
  int get typedContextSize =>
      int.tryParse(contextSize.text.trim()) ??
      _row?.contextSize ??
      apiDefaults.contextSize;

  // ── Following the active connection ──

  /// Shows [active]. Edits still pending on another connection are saved to
  /// that one first.
  void follow(ApiConfig? active) {
    if (active == null) {
      flush();
      _row = null;
      return;
    }
    if (active.id != _row?.id) {
      flush();
      _load(active);
      return;
    }
    // Saved on another surface, such as the sheet opened from a chat. An edit
    // in progress here is merged with it when it is saved.
    if (active == _row || hasPendingEdit || _writing > 0) return;
    _load(active);
  }

  void _load(ApiConfig config) {
    _row = config;
    _revision++;
    final draft = ApiConfigDraft.fromConfig(config);
    _loading = true;
    void show(TextEditingController field, String text) {
      // Setting the text moves the caret, so an unchanged field is left alone.
      if (field.text != text) field.text = text;
    }

    show(name, draft.name);
    show(endpoint, draft.endpoint);
    show(apiKey, draft.apiKey);
    show(model, draft.model);
    show(maxTokens, draft.maxTokens);
    show(contextSize, draft.contextSize);
    show(firstChunkTimeout, draft.firstChunkTimeoutSeconds);
    show(reasoningHistoryCount, draft.reasoningHistoryCount);
    values = draft.values;
    _texts = [for (final field in _fields) field.text];
    _loading = false;
    notifyListeners();
  }

  // ── Editing ──

  /// Changes a value and saves it with the typing debounce, or [now] for a
  /// pick from a list.
  void edit(ApiConfig Function(ApiConfig values) change, {bool now = false}) {
    values = change(values);
    notifyListeners();
    _schedule();
    if (now) flush();
  }

  /// Switches the protocol and drops what the new one cannot carry.
  void setProtocol(String protocol) => edit(
    (v) => ApiConfigDraft.normalizeValues(
      v.copyWith(protocol: protocol),
    ).copyWith(sessionIdMode: v.sessionIdMode),
    now: true,
  );

  ApiConfig _recommendedAdvanced(ApiConfig v) => ApiConfigDraft.normalizeValues(
    v.copyWith(
      firstChunkTimeoutOverridesNetwork:
          apiDefaults.firstChunkTimeoutOverridesNetwork,
      historyTrimMode: apiDefaults.historyTrimMode,
      historyTrimTriggerPercent: apiDefaults.historyTrimTriggerPercent,
      historyTrimStepPercent: apiDefaults.historyTrimStepPercent,
      tokenizer: apiDefaults.tokenizer,
      cacheControlTtl: apiDefaults.cacheControlTtl,
      cacheBreakpointMode: apiDefaults.cacheBreakpointMode,
      sessionIdMode: apiDefaults.sessionIdMode,
      excludeReasoningFromContextBudget:
          apiDefaults.excludeReasoningFromContextBudget,
      useSystemInstruction: apiDefaults.useSystemInstruction,
      // The address is a field of its own; the session id depends on it.
      endpoint: endpoint.text.trim(),
    ),
  ).copyWith(endpoint: v.endpoint);

  static final _recommendedTimeout =
      '${apiDefaults.firstChunkTimeoutMs ~/ 1000}';
  static final _recommendedReasoningCount =
      '${apiDefaults.reasoningHistoryCount}';

  /// Whether the Advanced section is already what [resetAdvanced] makes it.
  bool get advancedIsRecommended =>
      firstChunkTimeout.text.trim() == _recommendedTimeout &&
      reasoningHistoryCount.text.trim() == _recommendedReasoningCount &&
      ApiConfigDraft.normalizeValues(values) == _recommendedAdvanced(values);

  /// Puts the Advanced section back on the recommended values. The message
  /// layout and the extra parameters stay: a server that needed them still
  /// does, and would refuse the next message without them.
  void resetAdvanced() {
    firstChunkTimeout.text = _recommendedTimeout;
    reasoningHistoryCount.text = _recommendedReasoningCount;
    edit(_recommendedAdvanced, now: true);
  }

  void setModel(String id) {
    model.text = id;
    flush();
  }

  /// A controller also notifies when only the caret moves.
  void _onTextChanged() {
    if (_loading) return;
    final texts = [for (final field in _fields) field.text];
    if (const ListEquality<String>().equals(texts, _texts)) return;
    _texts = texts;
    _schedule();
  }

  void _schedule() {
    if (_loading || _row == null) return;
    _timer?.cancel();
    _timer = Timer(_debounce, _save);
  }

  // ── Saving ──

  /// Saves a pending edit now instead of after the debounce.
  void flush() {
    if (!hasPendingEdit) return;
    _timer!.cancel();
    _save();
  }

  /// Drops a pending edit of a connection that is being deleted, so the save
  /// cannot write the row back, and waits for one already running.
  Future<void> dropEditsOf(Set<String> ids) async {
    if (!ids.contains(_row?.id)) return;
    _timer?.cancel();
    try {
      await _writes;
    } catch (_) {
      // Reported by the save itself.
    }
  }

  ApiConfigDraft _draft(ApiConfig row) => ApiConfigDraft(
    values: values,
    name: name.text,
    endpoint: endpoint.text,
    apiKey: apiKey.text,
    model: model.text,
    maxTokens: maxTokens.text,
    contextSize: contextSize.text,
    firstChunkTimeoutSeconds: firstChunkTimeout.text,
    reasoningHistoryCount: reasoningHistoryCount.text,
    // Embeddings have a screen and a list of their own; this form never
    // writes them.
    embeddingEndpoint: row.embeddingEndpoint,
    embeddingApiKey: row.embeddingApiKey,
    embeddingModel: row.embeddingModel,
    embeddingMaxChunkTokens: row.embeddingMaxChunkTokens.toString(),
    embeddingRequestsPerMinute: row.embeddingRequestsPerMinute.toString(),
  );

  void _save() {
    final row = _row;
    if (row == null) return;
    // Read before any await: the fields go away with the screen.
    final edited = ApiConfigRepo.persisted(_draft(row).applyLlmTo(row));
    if (edited == row) return;
    _row = edited;
    _writing++;
    _writes = _enqueue(_writes, row, edited);
    unawaited(_writes);
  }

  Future<void> _enqueue(
    Future<void> previous,
    ApiConfig before,
    ApiConfig edited,
  ) async {
    try {
      await previous;
    } catch (_) {
      // Already reported by the save that failed; this one still runs.
    }
    try {
      await _write(before, edited);
    } catch (_) {
      // Nothing was stored, so the next save has to carry these edits again.
      if (_row == edited) _row = before;
      rethrow;
    } finally {
      _writing--;
    }
    // Another surface may have changed the connection during the write.
    if (!_disposed) follow(_container.read(activeApiConfigProvider));
  }

  Future<void> _write(ApiConfig before, ApiConfig edited) async {
    final list = _container.read(apiListProvider.notifier);
    final current = await _container
        .read(apiConfigRepoProvider)
        .getById(before.id);
    // Deleted while the edit was pending.
    if (current == null) return;
    final updated = current == before
        ? edited
        : mergeApiConfigEdits(before: before, edited: edited, current: current);
    await list.put(updated);
    // [follow] must not see the list from before this save.
    await _container.read(apiListProvider.future);
    // The window and the trim mode decide which messages survive into the
    // prompt, so every cached breakdown taken under the old values is stale.
    if (updated.contextBudgetSignature != current.contextBudgetSignature) {
      _container.invalidate(cachedTokenBreakdownProvider);
    }
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    flush();
    _disposed = true;
    _open.remove(this);
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }
}

/// Puts the fields changed between [before] and [edited] on top of [current],
/// a newer version of the same row saved by another surface.
@visibleForTesting
ApiConfig mergeApiConfigEdits({
  required ApiConfig before,
  required ApiConfig edited,
  required ApiConfig current,
}) {
  Map<String, dynamic> plain(ApiConfig config) =>
      jsonDecode(jsonEncode(config.toJson())) as Map<String, dynamic>;
  const same = DeepCollectionEquality();
  final old = plain(before);
  final merged = plain(current);
  plain(edited).forEach((key, value) {
    if (!same.equals(old[key], value)) merged[key] = value;
  });
  return ApiConfig.fromJson(merged);
}
