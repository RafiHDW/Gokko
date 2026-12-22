import '../models/character.dart';
import '../models/chat_message.dart';
import '../models/lorebook.dart';
import 'glaze_matcher.dart';
import 'lorebook_limits.dart';
import 'lorebook_scan_engine.dart';
import 'lorebook_timed_state.dart';

/// Why an activated entry still did not make it into the prompt.
enum CoverageCutOff {
  /// The global `maxInjectedEntries` (or `vectorTopK`) budget ran out.
  budget,

  /// The entry's own lorebook hit its per-book `maxInjectedEntries` cap first
  /// — the same cut `applyLorebookPerBookLimits` makes in the real scan.
  bookLimit,
}

class CoverageEntry {
  final String id;
  final String comment;
  final String content;
  final String position;
  final int order;
  final String lorebookName;
  final String lorebookId;
  final bool constant;
  final bool activated;
  final List<String> matchedKeys;
  final List<String> matchedSecondaryKeys;
  final int? matchMessageIndex;
  final CoverageCutOff? cutOff;

  /// Which recursion pass activated the entry. 1 is the ordinary first pass;
  /// anything higher means the entry was only reached because an earlier
  /// entry's content was fed back into the scan text.
  final int recursionPass;

  /// The entry did not match on this turn but is still held active by its
  /// `sticky` window.
  final bool stickyHeld;

  /// The entry fired recently and its `cooldown` window suppresses it.
  final bool onCooldown;

  /// The chat is still shorter than the entry's `delay`.
  final bool delayed;

  /// The entry matched, but another entry of its inclusion group is taken.
  final bool lostGroup;

  /// The entry's chance in percent when its group is drawn at random. The
  /// preview shows the heaviest entry as taken; the request draws its own.
  final int? groupChance;

  const CoverageEntry({
    required this.id,
    required this.comment,
    required this.content,
    required this.position,
    required this.order,
    required this.lorebookName,
    required this.lorebookId,
    required this.constant,
    required this.activated,
    this.matchedKeys = const [],
    this.matchedSecondaryKeys = const [],
    this.matchMessageIndex,
    this.cutOff,
    this.recursionPass = 1,
    this.stickyHeld = false,
    this.onCooldown = false,
    this.delayed = false,
    this.lostGroup = false,
    this.groupChance,
  });

  /// Activated but not injected, for whatever reason. Kept as the name the
  /// filters and badges have always used; [cutOff] says which cap did it.
  bool get cutOffByBudget => cutOff != null;

  bool get viaRecursion => recursionPass > 1;
}

class CoverageResult {
  final List<CoverageEntry> entries;
  final int totalCandidates;
  final int activatedCount;
  final int cutOffCount;

  const CoverageResult({
    required this.entries,
    required this.totalCandidates,
    required this.activatedCount,
    required this.cutOffCount,
  });

  static const empty = CoverageResult(
    entries: [],
    totalCandidates: 0,
    activatedCount: 0,
    cutOffCount: 0,
  );

  int get injectedCount => activatedCount - cutOffCount;
  int get inactiveCount => totalCandidates - activatedCount;
}

/// Dry-runs lorebook activation for the diagnostics surfaces (the coverage tab
/// of the Prompt Inspector and the context card under the chat header).
///
/// It runs the same scan as the prompt build ([runLorebookScan]), so timers,
/// groups and recursion cannot answer differently here. The two things it does
/// NOT reproduce are the rolls: a sub-100 % `probability` counts as passed, and
/// a group drawn at random shows its heaviest entry, because rolling dice would
/// make the same chat report a different coverage on every refresh.
///
/// [history] is the whole chat; the timers are read from it and never moved.
CoverageResult computeLorebookCoverage({
  required List<ChatMessage> history,
  required Character? char,
  required String textToScan,
  required String? chatId,
  required List<Lorebook> lorebooks,
  required LorebookGlobalSettings globalSettings,
  required LorebookActivations activations,
  List<LorebookEntry> vectorEntries = const [],
  // Maps a namespaced entry id to its lorebook for legacy callers whose vector
  // entries do not carry provenance yet.
  Map<String, String> vectorEntryLorebookIds = const {},
}) {
  Lorebook? lbForEntry(LorebookEntry entry) {
    final lbId = entry.lorebookId.isNotEmpty
        ? entry.lorebookId
        : vectorEntryLorebookIds.entries
              .where((item) => item.key.endsWith('_${entry.id}'))
              .map((item) => item.value)
              .firstOrNull;
    if (lbId != null) return lorebooks.where((l) => l.id == lbId).firstOrNull;
    return lorebooks
        .where((l) => l.entries.any((en) => en.id == entry.id))
        .firstOrNull;
  }

  final normalizedVector = [
    for (final entry in vectorEntries)
      entry.lorebookId.isNotEmpty
          ? entry
          : entry.copyWith(lorebookId: lbForEntry(entry)?.id ?? ''),
  ];
  final scan = runLorebookScan(
    history: history,
    char: char,
    textToScan: textToScan,
    chatId: chatId,
    lorebooks: lorebooks,
    globalSettings: globalSettings,
    activations: activations,
    rolls: const _PreviewRolls(),
    vectorHits: {
      for (final e in normalizedVector) lorebookEntryKey(e.lorebookId, e.id),
    },
  );
  if (scan.isEmpty) return CoverageResult.empty;

  final maxInjectedEntries = resolveGlobalEntryCap(globalSettings);
  final visible = history
      .where((m) => m.belongsInPrompt)
      .toList(growable: false);
  final candidates = {for (final c in scan) c.key: _Candidate(c)};
  for (final candidate in candidates.values) {
    candidate.collectMatches(history, visible);
  }
  // Vector hits held back by a timer or a group are reported as the inactive
  // candidates they are.
  final admittedVectorEntries = normalizedVector.where(
    (e) => candidates[lorebookEntryKey(e.lorebookId, e.id)]?.activated ?? true,
  );

  // Separate constant entries from keyword-triggered ones.
  // Constants are always injected and are never cut by the slot cap.
  final constantActivated =
      candidates.values.where((c) => c.activated && c.entry.constant).toList()
        ..sort((a, b) => a.entry.order.compareTo(b.entry.order));

  final keywordActivatedList =
      candidates.values
          .where((c) => c.activated && !c.viaVector && !c.entry.constant)
          .toList()
        ..sort((a, b) => a.entry.order.compareTo(b.entry.order));

  // Per-book caps come first, before the global budget — the same order as
  // `scanLorebooks` -> `applyLorebookPerBookLimits` -> `mergeKeywordVector`.
  final perBookCounts = <String, int>{};
  final withinBookLimit = <_Candidate>[];
  final bookLimitCutOff = <_Candidate>[];
  for (final c in keywordActivatedList) {
    final limit = c.maxInjectedEntries;
    // `ignoreBudget` opts the entry out of the book's cap and out of its
    // tally, exactly as `applyLorebookPerBookLimits` does.
    if (limit != null && !c.entry.ignoreBudget) {
      final used = perBookCounts[c.lorebookId] ?? 0;
      if (used >= limit) {
        c.cutOff = CoverageCutOff.bookLimit;
        bookLimitCutOff.add(c);
        continue;
      }
      perBookCounts[c.lorebookId] = used + 1;
    }
    withinBookLimit.add(c);
  }

  // Dedupe vector entries against all keyword-activated IDs (constants excluded —
  // they can't be vector-matched anyway since constant=true disables vectorSearch).
  final keywordActivatedIds = keywordActivatedList
      .map((c) => '${c.lorebookId}_${c.entry.id}')
      .toSet();
  final dedupedVectorEntries = admittedVectorEntries
      .where((e) => !keywordActivatedIds.contains('${e.lorebookId}_${e.id}'))
      .toList();

  // An entry that can match both ways is a candidate here AND a vector hit.
  // When its keys missed, it is still activated — through the vector pass — so
  // it must be reported once, as a vector hit, and not a second time as an
  // inactive candidate.
  final dedupedVectorIds = dedupedVectorEntries
      .map((e) => '${e.lorebookId}_${e.id}')
      .toSet();

  final notActivatedList =
      candidates.values
          .where(
            (c) =>
                !c.activated &&
                !dedupedVectorIds.contains('${c.lorebookId}_${c.entry.id}'),
          )
          .toList()
        ..sort((a, b) => a.entry.order.compareTo(b.entry.order));

  // Vector hits that are not candidates at all (vector-only entries) are the
  // only ones that add to the candidate total; the rest are already counted.
  final vectorOnlyCandidates = dedupedVectorEntries
      .where((e) => !candidates.containsKey('${e.lorebookId}_${e.id}'))
      .length;

  final hasVector = dedupedVectorEntries.isNotEmpty;

  // Apply the same keyword-first logic as mergeKeywordVector.
  // Constants are never cut, but they do spend slots; keywords fill what is
  // left; vectors fill what the keyword pass did not use, but no more than
  // vectorTopK (a hard cap, no carry-over from unused keyword slots).
  // `ignoreBudget` entries are kept whatever the count says and spend no slot.
  // When constants already exceed `maxInjectedEntries` the remainder clamps to
  // 0 rather than going negative.
  final maxVector = globalSettings.vectorTopK;

  final budgetedConstants = constantActivated
      .where((c) => !c.entry.ignoreBudget)
      .length;
  var freeSlots = maxInjectedEntries - budgetedConstants;
  if (freeSlots < 0) freeSlots = 0;

  final usedKeyword = <_Candidate>[];
  final budgetCutOff = <_Candidate>[];
  for (final c in withinBookLimit) {
    if (c.entry.ignoreBudget) {
      usedKeyword.add(c);
      continue;
    }
    if (freeSlots == 0) {
      c.cutOff = CoverageCutOff.budget;
      budgetCutOff.add(c);
      continue;
    }
    freeSlots--;
    usedKeyword.add(c);
  }

  var vectorSlots = hasVector
      ? (freeSlots < maxVector ? freeSlots : maxVector)
      : 0;
  if (vectorSlots < 0) vectorSlots = 0;

  final vectorInBudget = <LorebookEntry>[];
  final vectorOverBudget = <LorebookEntry>[];
  for (final e in dedupedVectorEntries) {
    if (e.ignoreBudget) {
      vectorInBudget.add(e);
      continue;
    }
    if (vectorSlots == 0) {
      vectorOverBudget.add(e);
      continue;
    }
    vectorSlots--;
    vectorInBudget.add(e);
  }

  final totalCutOff =
      budgetCutOff.length + bookLimitCutOff.length + vectorOverBudget.length;
  // Constants are always active; keyword/vector cut-offs still count as "activated"
  // for the summary bar (they were triggered, just not injected).
  final totalActivated =
      constantActivated.length + usedKeyword.length + vectorInBudget.length;

  // Build vector CoverageEntries for in-budget and over-budget.
  CoverageEntry vectorToCoverage(LorebookEntry e, bool cutOff) {
    final lb = lbForEntry(e);
    return CoverageEntry(
      id: e.id,
      comment: e.comment,
      content: e.content,
      position: e.position,
      order: e.order,
      lorebookName: lb?.name ?? '',
      lorebookId: lb?.id ?? '',
      constant: e.constant,
      activated: true,
      matchedKeys: const ['[vector]'],
      cutOff: cutOff ? CoverageCutOff.budget : null,
    );
  }

  final allEntries = <CoverageEntry>[
    // Constants first — always active, never cut off.
    ...constantActivated.map(_toCoverage),
    // In-budget keyword entries.
    ...usedKeyword.map(_toCoverage),
    // Over-budget keyword entries (cut off by the global cap or a per-book one).
    ...budgetCutOff.map(_toCoverage),
    ...bookLimitCutOff.map(_toCoverage),
    ...vectorInBudget.map((e) => vectorToCoverage(e, false)),
    ...vectorOverBudget.map((e) => vectorToCoverage(e, true)),
    ...notActivatedList.map(_toCoverage),
  ];

  return CoverageResult(
    entries: allEntries,
    totalCandidates: candidates.length + vectorOnlyCandidates,
    activatedCount: totalActivated + totalCutOff,
    cutOffCount: totalCutOff,
  );
}

CoverageEntry _toCoverage(_Candidate c) => CoverageEntry(
  id: c.entry.id,
  comment: c.entry.comment,
  content: c.entry.content,
  position: c.entry.position,
  order: c.entry.order,
  lorebookName: c.scan.lorebookName,
  lorebookId: c.lorebookId,
  constant: c.entry.constant,
  activated: c.activated,
  matchedKeys: c.matchedKeys,
  matchedSecondaryKeys: c.matchedSecondaryKeys,
  matchMessageIndex: c.matchMessageIndex,
  cutOff: c.cutOff,
  recursionPass: c.scan.pass,
  stickyHeld: c.scan.stickyHeld,
  onCooldown: c.scan.onCooldown,
  delayed: c.scan.delayed,
  lostGroup: c.scan.lostGroup,
  groupChance: c.scan.groupChance,
);

/// A preview that rolled dice would answer differently on every refresh, so a
/// sub-100 % entry counts as passed and a group goes to its heaviest entry.
class _PreviewRolls implements LorebookScanRolls {
  const _PreviewRolls();

  @override
  bool passesProbability(int probability) => true;

  @override
  int pickWeighted(List<int> weights) {
    var best = 0;
    for (var i = 1; i < weights.length; i++) {
      if (weights[i] > weights[best]) best = i;
    }
    return best;
  }
}

class _Candidate {
  final LorebookCandidate scan;
  List<String> matchedKeys = const [];
  List<String> matchedSecondaryKeys = const [];
  int? matchMessageIndex;
  CoverageCutOff? cutOff;

  _Candidate(this.scan);

  LorebookEntry get entry => scan.entry;
  String get lorebookId => scan.lorebookId;
  int? get maxInjectedEntries => scan.maxInjectedEntries;
  bool get activated => scan.activated;
  bool get viaVector => scan.source == LorebookHitSource.vector;

  /// Names the keys that matched and the newest message holding one.
  void collectMatches(List<ChatMessage> history, List<ChatMessage> visible) {
    if (entry.constant) return;
    matchedKeys = scan.matchedKeys;
    if (matchedKeys.isEmpty) return;
    matchedSecondaryKeys = scan.matchedSecondaryKeys;
    final start = visible.length - scan.scanDepth;
    for (var i = visible.length - 1; i >= 0 && i >= start; i--) {
      final text = scan.caseSensitive
          ? visible[i].content
          : visible[i].content.toLowerCase();
      if (matchedKeys.any(
        (key) =>
            glazeCheckMatch(key, text, scan.caseSensitive, scan.wholeWords),
      )) {
        matchMessageIndex = history.indexOf(visible[i]);
        return;
      }
    }
  }
}
