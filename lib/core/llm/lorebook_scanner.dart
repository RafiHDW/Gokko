import '../models/character.dart';
import '../models/chat_message.dart';
import '../models/lorebook.dart';
import 'lorebook_scan_engine.dart';
import 'lorebook_timed_state.dart';

export 'lorebook_scan_engine.dart' show lorebookScanSourceBuilds;

class ScannedEntry {
  final String id;
  final String comment;
  final String content;
  final String position;
  final int order;
  final String lorebookName;
  final String lorebookId;
  final bool constant;
  final int? maxInjectedEntries;

  /// The entry opts out of the entry caps: it is never cut by the per-book or
  /// the global budget, and it does not spend a slot other entries could use.
  final bool ignoreBudget;

  const ScannedEntry({
    required this.id,
    required this.comment,
    required this.content,
    required this.position,
    required this.order,
    required this.lorebookName,
    required this.lorebookId,
    required this.constant,
    this.maxInjectedEntries,
    this.ignoreBudget = false,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'comment': comment,
    'content': content,
    'position': position,
    'order': order,
    'lorebookName': lorebookName,
    'lorebookId': lorebookId,
    'constant': constant,
    'maxInjectedEntries': maxInjectedEntries,
    'ignoreBudget': ignoreBudget,
  };

  factory ScannedEntry.fromJson(Map<String, dynamic> json) => ScannedEntry(
    id: json['id'] as String,
    comment: json['comment'] as String,
    content: json['content'] as String,
    position: json['position'] as String,
    order: json['order'] as int,
    lorebookName: json['lorebookName'] as String,
    lorebookId: json['lorebookId'] as String,
    constant: json['constant'] as bool,
    maxInjectedEntries: json['maxInjectedEntries'] as int?,
    ignoreBudget: json['ignoreBudget'] as bool? ?? false,
  );
}

/// The entries that go into a request, constants first, each half by order.
/// [timedState] is where the chat stands with its timers; left out, it is read
/// from [history].
List<ScannedEntry> scanLorebooks({
  required List<ChatMessage> history,
  required Character? char,
  required String textToScan,
  required String? chatId,
  required List<Lorebook> lorebooks,
  required LorebookGlobalSettings globalSettings,
  required LorebookActivations activations,
  LorebookTimedState? timedState,
  bool applyPerBookLimits = true,
}) => scannedEntriesOf(
  runLorebookScan(
    history: history,
    char: char,
    textToScan: textToScan,
    chatId: chatId,
    lorebooks: lorebooks,
    globalSettings: globalSettings,
    activations: activations,
    timedState: timedState,
    rolls: const RandomLorebookScanRolls(),
  ),
  applyPerBookLimits: applyPerBookLimits,
);

/// The constant and key-matched entries of a finished scan. Entries only the
/// vector search found are not among them: they are merged in separately.
List<ScannedEntry> scannedEntriesOf(
  List<LorebookCandidate> candidates, {
  bool applyPerBookLimits = true,
}) {
  final active = [
    for (final candidate in candidates)
      if (candidate.activated && candidate.source != LorebookHitSource.vector)
        _toScanned(candidate),
  ]..sort((a, b) => a.order.compareTo(b.order));

  // Constant entries do not count toward any cap.
  final constantEntries = active.where((e) => e.constant).toList();
  var triggeredEntries = active.where((e) => !e.constant).toList();
  if (applyPerBookLimits) {
    triggeredEntries = applyLorebookPerBookLimits(triggeredEntries);
  }

  // Do not apply the global entry cap here. Hybrid keyword/vector merge needs
  // the full keyword-activated set so keyword hits can dedupe matching vector
  // hits even when they overflow the final keyword slot budget.
  return [...constantEntries, ...triggeredEntries];
}

List<ScannedEntry> applyLorebookPerBookLimits(List<ScannedEntry> entries) {
  final lorebookCounts = <String, int>{};
  final filtered = <ScannedEntry>[];
  for (final entry in entries) {
    final limit = entry.maxInjectedEntries;
    // An entry that ignores the budget is neither cut by the book's cap nor
    // counted against it, so it cannot push a normal entry out either.
    if (limit != null && !entry.ignoreBudget) {
      final count = lorebookCounts[entry.lorebookId] ?? 0;
      if (count >= limit) continue;
      lorebookCounts[entry.lorebookId] = count + 1;
    }
    filtered.add(entry);
  }
  return filtered;
}

ScannedEntry _toScanned(LorebookCandidate c) => ScannedEntry(
  id: c.entry.id,
  comment: c.entry.comment,
  content: c.entry.content,
  position: c.entry.position,
  order: c.entry.order,
  lorebookName: c.lorebookName,
  lorebookId: c.lorebookId,
  constant: c.entry.constant,
  maxInjectedEntries: c.maxInjectedEntries,
  ignoreBudget: c.entry.ignoreBudget,
);
