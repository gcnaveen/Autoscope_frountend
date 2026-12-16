/// Small helpers that turn raw API values into text people can read, so every
/// screen shows statuses, types and dates the same way. Display only: never
/// use these for comparisons or for values sent back to the API.
library;

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "in_progress" → "In Progress", "car inspection" → "Car Inspection".
/// Words already containing capitals (e.g. "GCC", "iPhone") are kept as is.
String prettyLabel(String? raw) {
  final s = (raw ?? '').trim().replaceAll(RegExp(r'[_\s]+'), ' ');
  if (s.isEmpty) return '—';
  return s
      .split(' ')
      .map((w) => w.isEmpty || w != w.toLowerCase() ? w : w[0].toUpperCase() + w.substring(1))
      .join(' ');
}

DateTime? _asDate(Object? value) {
  if (value is DateTime) return value.toLocal();
  final s = (value ?? '').toString().trim();
  if (s.isEmpty) return null;
  return DateTime.tryParse(s)?.toLocal();
}

/// "8 Dec 2026". Text that isn't a date is returned unchanged.
String prettyDate(Object? value) {
  final d = _asDate(value);
  if (d == null) return (value ?? '').toString().trim().isEmpty ? '—' : value.toString();
  return '${d.day} ${_months[d.month - 1]} ${d.year}';
}

/// "8 Dec 2026, 5:30 PM". Text that isn't a date is returned unchanged.
String prettyDateTime(Object? value) {
  final d = _asDate(value);
  if (d == null) return prettyDate(value);
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  return '${prettyDate(d)}, $h:$m ${d.hour < 12 ? 'AM' : 'PM'}';
}

/// Joins the non-empty parts with " • ", skipping placeholders like "-".
String joinParts(Iterable<String?> parts) => parts
    .map((p) => (p ?? '').trim())
    .where((p) => p.isNotEmpty && p != '-' && p != '—')
    .join(' • ');
