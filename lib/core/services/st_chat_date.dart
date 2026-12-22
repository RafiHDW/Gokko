/// Milliseconds since the epoch of a SillyTavern `send_date`, or null when it
/// cannot be read.
///
/// SillyTavern has written this field as a number (seconds or milliseconds),
/// as `June 19, 2023 2:20pm`, as `2023-06-19 @14h 20m 11s 123ms`, and as an
/// ISO date. All but an ISO date with a zone are in local time.
int? parseStDate(Object? value) {
  if (value is num) return _fromEpoch(value);
  if (value is! String) return null;
  final text = value.trim();
  // Before DateTime.tryParse, which reads a long number as a year and month.
  if (RegExp(r'^\d{9,}(\.\d+)?$').hasMatch(text)) {
    return _fromEpoch(num.parse(text));
  }
  return _fromHumanized(text) ??
      _fromMonthName(text) ??
      DateTime.tryParse(text)?.millisecondsSinceEpoch;
}

/// Below this a number is seconds (up to the year 5138), above it is
/// milliseconds (from 1973).
const _secondsLimit = 1e11;
const _millisecondsLimit = 1e14;

int? _fromEpoch(num value) {
  if (!value.isFinite || value <= 0 || value >= _millisecondsLimit) return null;
  return (value < _secondsLimit ? value * 1000 : value).round();
}

final _humanized = RegExp(
  r'^(\d{4})-(\d{1,2})-(\d{1,2})\s*@\s*(\d{1,2})h\s*(\d{1,2})m\s*(\d{1,2})s'
  r'(?:\s*(\d{1,3})ms)?$',
);

int? _fromHumanized(String text) {
  final m = _humanized.firstMatch(text);
  if (m == null) return null;
  int part(int group) => int.parse(m.group(group) ?? '0');
  return _local(part(1), part(2), part(3), part(4), part(5), part(6), part(7));
}

final _monthName = RegExp(
  r'^([A-Za-z]{3,9})\.?\s+(\d{1,2}),?\s+(\d{4}),?\s+'
  r'(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([ap]m)?$',
  caseSensitive: false,
);

const _months = [
  'january',
  'february',
  'march',
  'april',
  'may',
  'june',
  'july',
  'august',
  'september',
  'october',
  'november',
  'december',
];

int? _fromMonthName(String text) {
  final m = _monthName.firstMatch(text);
  if (m == null) return null;
  final name = m.group(1)!.toLowerCase();
  final month = _months.indexWhere((full) => full.startsWith(name)) + 1;
  if (month == 0) return null;
  var hour = int.parse(m.group(4)!);
  final half = m.group(7)?.toLowerCase();
  if (half != null) {
    if (hour < 1 || hour > 12) return null;
    hour = hour % 12 + (half == 'pm' ? 12 : 0);
  }
  return _local(
    int.parse(m.group(3)!),
    month,
    int.parse(m.group(2)!),
    hour,
    int.parse(m.group(5)!),
    int.parse(m.group(6) ?? '0'),
  );
}

/// Null for a date that does not exist, which [DateTime] would roll over.
int? _local(
  int year,
  int month,
  int day,
  int hour,
  int minute,
  int second, [
  int millisecond = 0,
]) {
  if (hour > 23 || minute > 59 || second > 59) return null;
  final date = DateTime(year, month, day, hour, minute, second, millisecond);
  if (date.month != month || date.day != day) return null;
  return date.millisecondsSinceEpoch;
}
