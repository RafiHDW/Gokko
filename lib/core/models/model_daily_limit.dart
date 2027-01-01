/// How many requests a provider still takes today on one model, as some put it
/// in their model list under `daily_limit`. The format is in
/// `docs/ARCHITECTURE.md` § 1, Daily limits.
sealed class ModelDailyLimit {
  const ModelDailyLimit();

  /// Null for a provider that says nothing, or nothing that can be read.
  static ModelDailyLimit? tryParse(Object? raw) {
    if (raw is! Map) return null;
    if (raw['unlimited'] == true) return const UnlimitedDaily();
    final remaining = _count(raw['remaining']);
    if (remaining == null) return null;
    final resetAt = raw['reset_at'];
    return LimitedDaily(
      remaining: remaining,
      resetAt: resetAt is String ? DateTime.tryParse(resetAt) : null,
      group: DailyGroupLimit._tryParse(raw['group']),
    );
  }
}

/// The key has no daily limit on this model.
class UnlimitedDaily extends ModelDailyLimit {
  const UnlimitedDaily();
}

class LimitedDaily extends ModelDailyLimit {
  const LimitedDaily({required this.remaining, this.resetAt, this.group});

  /// Requests the provider would still take, with every limit that applies
  /// to the model counted in.
  final int remaining;
  final DateTime? resetAt;
  final DailyGroupLimit? group;
}

/// A limit several models use up together.
class DailyGroupLimit {
  const DailyGroupLimit({
    this.name,
    required this.remaining,
    required this.limit,
  });

  final String? name;
  final int remaining;
  final int limit;

  static DailyGroupLimit? _tryParse(Object? raw) {
    if (raw is! Map) return null;
    final remaining = _count(raw['remaining']);
    final limit = _count(raw['limit']);
    if (remaining == null || limit == null) return null;
    final name = raw['name'];
    return DailyGroupLimit(
      name: name is String && name.trim().isNotEmpty ? name.trim() : null,
      remaining: remaining,
      limit: limit,
    );
  }
}

int? _count(Object? value) =>
    value is num && value.isFinite && value >= 0 ? value.toInt() : null;
