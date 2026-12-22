import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models/character.dart';
import '../models/chat_message.dart';
import '../models/lorebook.dart';
import 'glaze_matcher.dart';
import 'lorebook_activation.dart';
import 'lorebook_groups.dart';
import 'lorebook_limits.dart';
import 'lorebook_timed_state.dart';

/// Passes a recursive scan may take. Entries matched on one pass feed the
/// next, so this is also the longest chain of entries that can form.
const _maxRecursivePasses = 10;

/// How many times a scan source has been built, across all scans.
///
/// The cache is invisible from the outside — the same entries match — so
/// this is how a test states it: scanning many entries must build the text
/// once per distinct scan depth, not once per entry. Incremented only; a test
/// resets it before measuring.
@visibleForTesting
int lorebookScanSourceBuilds = 0;

/// The two decisions of a scan that are left to chance.
abstract interface class LorebookScanRolls {
  bool passesProbability(int probability);

  /// Index into [weights], which holds at least one positive weight.
  int pickWeighted(List<int> weights);
}

class RandomLorebookScanRolls implements LorebookScanRolls {
  const RandomLorebookScanRolls();

  static final _rng = Random();

  @override
  bool passesProbability(int probability) => _rng.nextInt(100) <= probability;

  @override
  int pickWeighted(List<int> weights) {
    final total = weights.fold(0, (sum, weight) => sum + weight);
    var roll = _rng.nextInt(total);
    for (var i = 0; i < weights.length; i++) {
      roll -= weights[i];
      if (roll < 0) return i;
    }
    return weights.length - 1;
  }
}

/// A preview that rolled dice would answer differently on every refresh, so a
/// sub-100 % entry counts as passed and a group goes to its heaviest entry.
class PreviewLorebookScanRolls implements LorebookScanRolls {
  const PreviewLorebookScanRolls();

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

/// What let an entry into the prompt.
enum LorebookHitSource { constant, sticky, keyword, vector }

/// One entry in a scan: how it is matched, and what became of it.
class LorebookCandidate {
  final LorebookEntry entry;
  final String lorebookName;
  final String lorebookId;
  final int? maxInjectedEntries;
  final bool caseSensitive;
  final WholeWordMode wholeWords;
  final int scanDepth;
  final bool useGroupScoring;
  final List<String> groupNames;

  final bool stickyHeld;
  final bool onCooldown;

  /// The chat is still shorter than the entry's `delay`.
  final bool delayed;
  final bool vectorHit;

  /// Null while the entry is not active.
  LorebookHitSource? source;

  /// The pass that activated the entry; 1 is the pass over the chat itself.
  int pass = 1;

  /// Matched, but another entry of its inclusion group was taken.
  bool lostGroup = false;

  /// The entry's share in a random draw of its group, in percent.
  int? groupChance;

  bool _failedProbability = false;

  /// The text the entry was last matched against.
  String scanSource = '';

  LorebookCandidate({
    required this.entry,
    required this.lorebookName,
    required this.lorebookId,
    required this.maxInjectedEntries,
    required this.caseSensitive,
    required this.wholeWords,
    required this.scanDepth,
    required this.useGroupScoring,
    required LorebookTimedState timedState,
    required Set<String> vectorHits,
  }) : groupNames = [
         for (final name in entry.group.split(','))
           if (name.trim().isNotEmpty) name.trim(),
       ],
       stickyHeld = timedState.sticky.contains(
         lorebookEntryKey(lorebookId, entry.id),
       ),
       onCooldown =
           timedState.coolingDown.contains(
             lorebookEntryKey(lorebookId, entry.id),
           ) &&
           !timedState.sticky.contains(lorebookEntryKey(lorebookId, entry.id)),
       delayed = timedState.messageCount < entry.delay,
       vectorHit = vectorHits.contains(lorebookEntryKey(lorebookId, entry.id));

  String get key => lorebookEntryKey(lorebookId, entry.id);

  bool get activated => source != null;

  bool _matches(String key) =>
      glazeCheckMatch(key, scanSource, caseSensitive, wholeWords);

  List<String> get matchedKeys => entry.keys.where(_matches).toList();

  List<String> get matchedSecondaryKeys =>
      entry.secondaryKeys.where(_matches).toList();

  bool get matchesKeys {
    if (!entry.keys.any(_matches)) return false;
    if (entry.secondaryKeys.isEmpty) return true;
    return switch (entry.selectiveLogic) {
      0 => entry.secondaryKeys.any(_matches),
      1 => entry.secondaryKeys.every(_matches),
      2 => !entry.secondaryKeys.any(_matches),
      3 => !entry.secondaryKeys.every(_matches),
      _ => true,
    };
  }

  /// How many keys matched, for group scoring. Secondary keys only add to it
  /// when the entry asks for them to be present.
  int get matchScore {
    if (entry.keys.isEmpty) return 0;
    final primary = matchedKeys.length;
    final secondary = matchedSecondaryKeys.length;
    return switch (entry.selectiveLogic) {
      0 => primary + secondary,
      1 when secondary == entry.secondaryKeys.length => primary + secondary,
      _ => primary,
    };
  }

  LorebookHitSource? _hitOn(int pass) {
    if (delayed || onCooldown) return null;
    if (entry.delayUntilRecursion && pass == 1 && !stickyHeld) return null;
    if (entry.constant) return LorebookHitSource.constant;
    if (stickyHeld) return LorebookHitSource.sticky;
    if (matchesKeys) return LorebookHitSource.keyword;
    return vectorHit ? LorebookHitSource.vector : null;
  }
}

/// Decides which entries of the active lorebooks go into a request.
///
/// The prompt build (`scanLorebooks`) and the diagnostics
/// (`computeLorebookCoverage`) both read this, so they cannot drift apart. Only
/// [rolls] differs between them.
///
/// [vectorHits] are [lorebookEntryKey]s the vector search found. Like entries
/// SillyTavern's vector extension activates, they obey the timers and compete
/// in their groups, but need no key.
///
/// Returns every candidate, in book order.
List<LorebookCandidate> runLorebookScan({
  required List<ChatMessage> history,
  required Character? char,
  required String textToScan,
  required String? chatId,
  required List<Lorebook> lorebooks,
  required LorebookGlobalSettings globalSettings,
  required LorebookActivations activations,
  required LorebookScanRolls rolls,
  LorebookTimedState? timedState,
  Set<String> vectorHits = const {},
}) {
  final activeLorebooks = activeLorebooksFor(
    lorebooks: lorebooks,
    charId: char?.id,
    charGroupId: char?.variantGroupId,
    charWorld: char?.world,
    chatId: chatId,
    activations: activations,
  );
  if (activeLorebooks.isEmpty) return const [];

  final timers =
      timedState ?? LorebookTimedState.fromMessages(history, activeLorebooks);
  final candidates = [
    for (final book in activeLorebooks)
      for (final entry in book.entries)
        if (entry.enabled && _passesCharacterFilter(entry, char))
          LorebookCandidate(
            entry: entry,
            lorebookName: book.name,
            lorebookId: book.id,
            maxInjectedEntries: resolvePerBookEntryCap(
              book.settings?.maxInjectedEntries,
            ),
            caseSensitive:
                entry.caseSensitive ??
                book.settings?.caseSensitive ??
                globalSettings.caseSensitive,
            wholeWords: resolveWholeWords(
              entry.matchWholeWords,
              book.settings?.matchWholeWords != null
                  ? book.settings?.matchWholeWords == 'true'
                  : globalSettings.matchWholeWords,
              book.settings?.matchWholeWords == 'glaze'
                  ? 'glaze'
                  : globalSettings.keySearchMode,
            ),
            scanDepth:
                entry.scanDepth ??
                book.settings?.scanDepth ??
                globalSettings.scanDepth,
            useGroupScoring:
                entry.useGroupScoring ||
                (book.settings?.useGroupScoring ?? false),
            timedState: timers,
            vectorHits: vectorHits,
          ),
  ];
  if (candidates.isEmpty) return candidates;

  final recursive =
      activeLorebooks
          .firstWhere((book) => book.id == candidates.first.lorebookId)
          .settings
          ?.recursiveScan ??
      globalSettings.recursiveScan;
  final maxPasses = recursive ? _maxRecursivePasses : 1;
  final source = _ScanSource(history, textToScan);
  final activated = <LorebookCandidate>[];

  for (var pass = 1; pass <= maxPasses; pass++) {
    final hits = <LorebookCandidate>[];
    final hitSources = <LorebookCandidate, LorebookHitSource>{};
    final feeding = <LorebookCandidate>[];

    for (final candidate in candidates) {
      if (candidate._failedProbability) continue;
      if (candidate.activated && candidate.source != LorebookHitSource.vector) {
        continue;
      }
      if (!candidate.entry.constant || candidate.groupNames.isNotEmpty) {
        candidate.scanSource = source.textFor(
          candidate.scanDepth,
          caseSensitive: candidate.caseSensitive,
        );
      }
      final hit = candidate._hitOn(pass);
      if (hit == null) continue;
      if (candidate.activated) {
        // Found by the vector search earlier; a key that matches now makes it
        // an ordinary keyword entry. It already holds its group.
        if (hit == LorebookHitSource.keyword) {
          candidate.source = hit;
          feeding.add(candidate);
        }
        continue;
      }
      hits.add(candidate);
      hitSources[candidate] = hit;
    }

    var activatedNow = false;
    for (final candidate in filterInclusionGroups(
      hits,
      activated: activated,
      rolls: rolls,
    )) {
      final hit = hitSources[candidate]!;
      if (hit == LorebookHitSource.keyword &&
          candidate.entry.probability < 100 &&
          !rolls.passesProbability(candidate.entry.probability)) {
        candidate._failedProbability = true;
        continue;
      }
      candidate
        ..source = hit
        ..pass = pass
        ..lostGroup = false;
      activated.add(candidate);
      if (candidate.entry.preventRecursion) continue;
      activatedNow = true;
      // Constant and vector entries do not feed their text to the next pass.
      if (hit == LorebookHitSource.keyword || hit == LorebookHitSource.sticky) {
        feeding.add(candidate);
      }
    }

    final fed = feeding.where((c) => !c.entry.preventRecursion).toList();
    // An entry waiting for recursion needs a pass after any activation, even
    // one that adds no text: its key may already be in the chat.
    final recursionAwaited =
        activatedNow &&
        candidates.any((c) => c.entry.delayUntilRecursion && !c.activated);
    if (fed.isEmpty && !recursionAwaited) break;
    source.append(fed.map((c) => c.entry.content));
  }

  return candidates;
}

bool _passesCharacterFilter(LorebookEntry entry, Character? char) {
  final filter = entry.characterFilter;
  if (char == null || filter == null || filter.names.isEmpty) return true;
  final charName = char.name.toLowerCase();
  final listed = filter.names.any((n) => charName.contains(n.toLowerCase()));
  return listed != filter.isExclude;
}

/// The text entries are matched against: the last messages, up to an entry's
/// scan depth, then the recursion buffer.
///
/// Every candidate of the same depth scans the same text, so it is built once
/// per depth and dropped only when recursion appends to it.
class _ScanSource {
  final List<ChatMessage> _visible;
  String _buffer;
  String? _lowerBuffer;
  final _messages = <(int, bool), String>{};
  final _full = <(int, bool), String>{};

  _ScanSource(List<ChatMessage> history, this._buffer)
    : _visible = history
          .where((message) => message.belongsInPrompt)
          .toList(growable: false);

  String textFor(int depth, {required bool caseSensitive}) =>
      _full.putIfAbsent((depth, caseSensitive), () {
        lorebookScanSourceBuilds++;
        final messages = _messages.putIfAbsent((depth, caseSensitive), () {
          final text = _visible
              .skip(max(0, _visible.length - depth))
              .map((message) => message.content)
              .join('\n');
          return caseSensitive ? text : text.toLowerCase();
        });
        final buffer = caseSensitive
            ? _buffer
            : _lowerBuffer ??= _buffer.toLowerCase();
        return '$messages\n$buffer';
      });

  void append(Iterable<String> contents) {
    if (contents.isEmpty) return;
    _buffer = [_buffer, ...contents.map((c) => c.toLowerCase())].join('\n');
    _lowerBuffer = null;
    _full.clear();
  }
}
