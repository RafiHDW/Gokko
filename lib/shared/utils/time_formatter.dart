import 'package:easy_localization/easy_localization.dart';

/// The app language for [DateFormat], which stays on English unless told. The
/// app's texts name it themselves, so no [BuildContext] is needed.
String _dateLocale() {
  const key = 'page_language_tag';
  final tag = key.tr();
  // The key itself comes back when no texts are loaded, and the date names,
  // which load with them, are missing as well then.
  if (tag == key) return 'en_US';
  return Intl.verifiedLocale(
        tag,
        DateFormat.localeExists,
        onFailure: (_) => 'en_US',
      ) ??
      'en_US';
}

String? _shortAge(Duration age) {
  if (age.inMinutes < 1) return 'time_now'.tr();
  if (age.inHours < 1) {
    return 'time_minutes_short'.tr(args: ['${age.inMinutes}']);
  }
  if (age.inDays < 1) return 'time_hours_short'.tr(args: ['${age.inHours}']);
  if (age.inDays < 7) return 'time_days_short'.tr(args: ['${age.inDays}']);
  return null;
}

String formatTimeAgo(int epochMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
  return _shortAge(DateTime.now().difference(dt)) ??
      DateFormat.MMMd(_dateLocale()).format(dt);
}

/// Compact "time since" for a session row: `now` / `12m` / `5h` / `3d` / `2w`.
///
/// Shared by the chat list and the session pickers — they show the same rows,
/// so the age column has to read the same in all of them. Differs from
/// [formatTimeAgo] past a week: a session that old is better described as
/// "5w" than as a bare date with no year.
String formatSessionTimeAgo(int epochMs) {
  final diff = DateTime.now().difference(
    DateTime.fromMillisecondsSinceEpoch(epochMs),
  );
  return _shortAge(diff) ??
      'time_weeks_short'.tr(args: ['${diff.inDays ~/ 7}']);
}

/// Preview line for a session whose most recent event is its origin: e.g.
/// "Branched on 14:30, Jul 15, 2026". The chat page writes the same line from
/// the same two texts.
String formatOriginPreview(String kind, int epochMs) {
  final at = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final text = kind == 'branched'
      ? 'session_branched_on'
      : 'session_created_on';
  return text.tr(
    namedArgs: {
      'time': DateFormat.Hm(_dateLocale()).format(at),
      'date': DateFormat.yMMMd(_dateLocale()).format(at),
    },
  );
}

/// The time of day on this device, e.g. "07:00".
String formatClock(DateTime at) =>
    DateFormat.Hm(_dateLocale()).format(at.toLocal());

String formatDuration(int seconds) {
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  if (h > 0) return 'duration_hours_minutes'.tr(args: ['$h', '$m']);
  if (m > 0) return 'duration_minutes_seconds'.tr(args: ['$m', '$s']);
  return 'duration_seconds'.tr(args: ['$s']);
}
