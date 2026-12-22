import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/llm/memory_book_api_config_resolver.dart';
import '../../../core/state/db_provider.dart';
import '../../../core/state/shared_prefs_provider.dart';
import '../../settings/api_list_provider.dart';

/// The work that starts by itself after a reply and costs a request.
enum AutoRunKind { summary, drafts }

/// What is known of the automatic runs that failed in one chat.
@immutable
class AutoRunBackoff {
  /// Failures since the last run that worked.
  final int failures;

  /// How many messages the chat has to hold before the next try.
  final int resumeAt;

  /// The connection and settings the runs failed with ([memorySetupId]).
  final String setup;

  /// The last failure, as the reader is told.
  final String reason;

  /// Failed tries per item, for a run that works through a queue: one item
  /// that never succeeds must not be paid for again and again between others
  /// that do.
  final Map<String, int> itemFailures;

  const AutoRunBackoff({
    this.failures = 0,
    this.resumeAt = 0,
    this.setup = '',
    this.reason = '',
    this.itemFailures = const {},
  });

  /// Messages the chat has to grow by after the first failure, the second, and
  /// so on. One failure more than there are waits stops the runs.
  static const waits = [10, 30];

  static int get maxFailures => waits.length + 1;

  bool get failing => failures > 0;

  /// Nothing starts by itself any more until the reader does something.
  bool get stopped => failures >= maxFailures;

  bool gaveUpOn(String item) => (itemFailures[item] ?? 0) >= maxFailures;

  Map<String, dynamic> toJson() => {
    'failures': failures,
    'resumeAt': resumeAt,
    'setup': setup,
    'reason': reason,
    if (itemFailures.isNotEmpty) 'items': itemFailures,
  };

  factory AutoRunBackoff.fromJson(Map<String, dynamic> json) => AutoRunBackoff(
    failures: (json['failures'] as num?)?.toInt() ?? 0,
    resumeAt: (json['resumeAt'] as num?)?.toInt() ?? 0,
    setup: json['setup'] as String? ?? '',
    reason: json['reason'] as String? ?? '',
    itemFailures: {
      for (final MapEntry(:key, :value)
          in (json['items'] as Map<String, dynamic>? ?? const {}).entries)
        if (value is num) key: value.toInt(),
    },
  );
}

/// Keeps automatic summaries and memory drafts from being paid for on every
/// reply while they fail: each failure in a row is followed by a longer wait,
/// and after [AutoRunBackoff.maxFailures] nothing starts by itself until a run
/// works, the reader starts one, or the connection or its settings change.
///
/// Kept in the preferences, so restarting the app does not start over.
class AutoRunBackoffNotifier
    extends AsyncNotifier<Map<String, AutoRunBackoff>> {
  static const prefsKey = 'autoRunBackoff';

  /// Chats that were deleted leave their record behind; the oldest go first.
  static const _maxRecords = 100;

  static String key(AutoRunKind kind, String sessionId) =>
      '${kind.name}/$sessionId';

  @override
  Future<Map<String, AutoRunBackoff>> build() async {
    final prefs = await ref.read(sharedPreferencesProvider.future);
    final raw = prefs.getString(prefsKey);
    if (raw == null) return const {};
    try {
      return {
        for (final MapEntry(:key, :value)
            in (jsonDecode(raw) as Map<String, dynamic>).entries)
          key: AutoRunBackoff.fromJson(value as Map<String, dynamic>),
      };
    } catch (e) {
      debugPrint('[autoRunBackoff] unreadable, starting afresh: $e');
      return const {};
    }
  }

  Future<AutoRunBackoff?> read(AutoRunKind kind, String sessionId) async =>
      (await future)[key(kind, sessionId)];

  /// Whether an automatic run may start in a chat of [messageCount] messages.
  /// [setup] is only worked out when something failed here before.
  Future<bool> mayRun(
    AutoRunKind kind,
    String sessionId, {
    required int messageCount,
    required Future<String> Function() setup,
  }) async {
    final record = await read(kind, sessionId);
    if (record == null) return true;
    if (record.setup != await setup()) {
      await clear(kind, sessionId);
      return true;
    }
    return !record.stopped && messageCount >= record.resumeAt;
  }

  /// Counts a failed run. [startOver] is for a run the reader started, or one
  /// that got somewhere before it failed: it counts as the first failure.
  Future<AutoRunBackoff> failed(
    AutoRunKind kind,
    String sessionId, {
    required int messageCount,
    required String setup,
    required String reason,
    bool startOver = false,
    String? item,
  }) async {
    final before = await read(kind, sessionId);
    final failures = (startOver ? 0 : before?.failures ?? 0) + 1;
    const waits = AutoRunBackoff.waits;
    final items = before?.itemFailures ?? const {};
    final record = AutoRunBackoff(
      failures: failures,
      resumeAt:
          messageCount +
          (failures <= waits.length ? waits[failures - 1] : waits.last),
      setup: setup,
      reason: reason,
      itemFailures: item == null
          ? items
          : {...items, item: (items[item] ?? 0) + 1},
    );
    await _put(key(kind, sessionId), record);
    return record;
  }

  /// A run worked. What is known of the other items of the queue stays.
  Future<void> succeeded(
    AutoRunKind kind,
    String sessionId, {
    String? item,
  }) async {
    final before = await read(kind, sessionId);
    if (before == null) return;
    final items = {...before.itemFailures}..remove(item);
    await _put(
      key(kind, sessionId),
      items.isEmpty
          ? null
          : AutoRunBackoff(setup: before.setup, itemFailures: items),
    );
  }

  Future<void> clear(AutoRunKind kind, String sessionId) =>
      _put(key(kind, sessionId), null);

  Future<void> _put(String key, AutoRunBackoff? record) async {
    final next = {...await future}..remove(key);
    if (record != null) next[key] = record;
    while (next.length > _maxRecords) {
      next.remove(next.keys.first);
    }
    if (!ref.mounted) return;
    state = AsyncData(next);
    final prefs = await ref.read(sharedPreferencesProvider.future);
    await prefs.setString(
      prefsKey,
      jsonEncode({for (final e in next.entries) e.key: e.value.toJson()}),
    );
  }
}

final autoRunBackoffProvider =
    AsyncNotifierProvider<AutoRunBackoffNotifier, Map<String, AutoRunBackoff>>(
      AutoRunBackoffNotifier.new,
    );

/// Names the connection summaries and memory drafts run on, together with the
/// settings in [also], so a change of either can be told. A short digest: it is
/// stored, and nothing of a key may be read back from it.
Future<String> memorySetupId(Ref ref, List<Object?> also) async {
  final slot = ref.read(pipelineSettingsProvider).memoryBookApi;
  final configs = await ref.read(apiListProvider.future);
  // An endpoint of the slot's own does not follow the chat's connection.
  final config = slot.generationSource == 'custom'
      ? null
      : MemoryBookApiConfigResolver(
          apiConfigs: configs,
          activeConfig: ref.read(activeApiConfigProvider),
        ).resolve(slot);
  return sha256
      .convert(utf8.encode([slot, config, ...also].join('\n')))
      .toString()
      .substring(0, 8);
}
