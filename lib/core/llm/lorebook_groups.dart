import 'dart:math';

import 'lorebook_scan_engine.dart';

/// Leaves one entry per inclusion group in [hits], the entries that matched on
/// the current pass. [activated] holds the ones earlier passes let through.
///
/// SillyTavern's rules (`filterByInclusionGroups`), in order:
/// 1. A group with sticky entries keeps those and drops the rest.
/// 2. With scoring on, entries matching fewer keys than the best one drop out.
/// 3. A group that already has an active entry adds no other.
/// 4. Of what is left, one entry is drawn at random by weight.
///
/// An entry may name several groups, separated by commas, and has to win each
/// of them. A constant entry competes like any other.
List<LorebookCandidate> filterInclusionGroups(
  List<LorebookCandidate> hits, {
  required Iterable<LorebookCandidate> activated,
  required LorebookScanRolls rolls,
}) {
  final groups = <String, List<LorebookCandidate>>{};
  // Sticky entries are judged first, so their groups are settled first.
  for (final hit in [
    ...hits.where((c) => c.stickyHeld),
    ...hits.where((c) => !c.stickyHeld),
  ]) {
    for (final name in hit.groupNames) {
      (groups[name] ??= []).add(hit);
    }
  }
  if (groups.isEmpty) return hits;

  final removed = <LorebookCandidate>{};
  void remove(LorebookCandidate candidate) {
    candidate.lostGroup = true;
    removed.add(candidate);
  }

  final open = <String, List<LorebookCandidate>>{};
  for (final MapEntry(key: name, value: members) in groups.entries) {
    if (members.any((c) => c.stickyHeld)) {
      members.where((c) => !c.stickyHeld).forEach(remove);
    } else {
      open[name] = members;
    }
  }

  for (final members in open.values) {
    if (!members.any((c) => c.useGroupScoring)) continue;
    final scores = {
      for (final c in members)
        if (!removed.contains(c)) c: c.matchScore,
    };
    final best = scores.values.fold(0, max);
    for (final MapEntry(key: candidate, value: score) in scores.entries) {
      if (candidate.useGroupScoring && score < best) remove(candidate);
    }
  }

  for (final MapEntry(key: name, value: members) in open.entries) {
    final left = [
      for (final c in members)
        if (!removed.contains(c)) c,
    ];
    if (activated.any((c) => c.groupNames.contains(name))) {
      left.forEach(remove);
      continue;
    }
    if (left.length < 2) continue;

    final weights = [for (final c in left) max(0, c.entry.groupProminence)];
    var total = weights.fold(0, (sum, weight) => sum + weight);
    if (total == 0) {
      weights.fillRange(0, weights.length, 1);
      total = weights.length;
    }
    final winner = left[rolls.pickWeighted(weights)];
    for (final (index, candidate) in left.indexed) {
      candidate.groupChance = (100 * weights[index] / total).round();
      if (candidate != winner) remove(candidate);
    }
  }

  return hits.where((c) => !removed.contains(c)).toList();
}
