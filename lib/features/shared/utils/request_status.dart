/// Shared status + search helpers for the inspector and admin request lists.
library;

/// Order the status tabs are shown in; anything else follows alphabetically.
const List<String> _statusOrder = [
  'pending',
  'assigned',
  'in_progress',
  'pending_admin_approval',
  'completed',
  'cancelled',
];

/// Folds the spellings the API uses into one key per status. Rejected work
/// goes back to the inspector, so it counts as in progress.
String normalizeRequestStatus(String raw) {
  final s = raw.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
  switch (s) {
    case '':
      return 'pending';
    case 'inprogress':
    case 'rejected':
      return 'in_progress';
    case 'canceled':
      return 'cancelled';
    default:
      return s;
  }
}

String requestStatusLabel(String key) => key
    .split('_')
    .where((w) => w.isNotEmpty)
    .map((w) => w[0].toUpperCase() + w.substring(1))
    .join(' ');

/// Count per status, only for statuses that actually occur, in tab order.
Map<String, int> countByStatus(Iterable<String> statuses) {
  final counts = <String, int>{};
  for (final s in statuses) {
    counts[s] = (counts[s] ?? 0) + 1;
  }
  int rank(String s) {
    final i = _statusOrder.indexOf(s);
    return i < 0 ? _statusOrder.length : i;
  }

  final keys = counts.keys.toList()
    ..sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.compareTo(b);
    });
  return {for (final k in keys) k: counts[k]!};
}

final RegExp _reportNo = RegExp(r'^vir-\d{4}-\d{2}-([0-9a-f]{1,5})$');

/// Whether [query] matches the request number, or the report number printed
/// on the report (VIR-yyyy-mm-XXXXX, XXXXX = last 5 of the inspection id).
bool matchesReportNumber(String query, {required String requestId, String? inspectionId}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  if (requestId.toLowerCase().contains(q)) return true;

  final id = (inspectionId ?? '').trim().toLowerCase();
  if (id.length < 5) return false;
  final suffix = id.substring(id.length - 5);
  final m = _reportNo.firstMatch(q);
  if (m != null) return suffix.startsWith(m.group(1)!);
  return q.length >= 3 && suffix.contains(q);
}
