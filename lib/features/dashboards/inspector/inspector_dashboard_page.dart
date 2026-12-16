import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../shared/app_shell.dart';
import '../../shared/utils/display_format.dart';
import '../../shared/utils/request_status.dart';
import '../../shared/widgets/pagination_bar.dart';
import '../../shared/widgets/sort_menu.dart';
import '../../shared/widgets/status_tabs.dart';
import '../../shared/utils/responsive.dart';
import '../../../services/service_locator.dart';

class InspectorDashboardPage extends StatefulWidget {
  const InspectorDashboardPage({super.key});

  @override
  State<InspectorDashboardPage> createState() => _InspectorDashboardPageState();
}

class _InspectorDashboardPageState extends State<InspectorDashboardPage> {
  final _scrollCtrl = ScrollController();
  final _searchCtrl = TextEditingController();

  List<Map<String, dynamic>> _jobs = [];
  String? _tab; // status shown, null = All
  DateTimeRange? _dateRange;
  int _sort = 0;
  int _page = 1;
  static const int _pageSize = 20;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() { _loading = true; _error = null; });
    try {
      final jobs = await inspectionRequestsService.listAllInspectorAssigned();
      if (!mounted) return;
      setState(() {
        _jobs = jobs;
        _page = 1;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = e.toString(); _loading = false; });
    }
  }

  void _goToPage(int p) {
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
    setState(() => _page = p);
  }

  /// Status the job is filed under. The request can already read "completed"
  /// while its inspection still awaits (or failed) admin approval.
  String _tabOf(Map<String, dynamic> r) {
    if (_isRejected(r)) return 'in_progress';
    final summary = r['inspectionSummary'];
    final inspection = _s(r['inspectionStatus'] ?? (summary is Map ? summary['status'] : null));
    if (_inspectionIdOf(r) != null && normalizeRequestStatus(inspection) == 'pending_admin_approval') {
      return 'pending_admin_approval';
    }
    return normalizeRequestStatus(_s(r['status']));
  }

  /// Day the inspection was done, or the request's creation day before that.
  DateTime? _reportDateOf(Map<String, dynamic> r) {
    final raw = [r['inspectionEndTime'], r['inspectionDate'], r['createdAt']]
        .map(_s)
        .firstWhere((x) => x.isNotEmpty, orElse: () => '');
    return DateTime.tryParse(raw)?.toLocal();
  }

  DateTime? _dateOf(Map<String, dynamic> r, String key) => DateTime.tryParse(_s(r[key]))?.toLocal();

  late final List<SortOption<Map<String, dynamic>>> _sortOptions = [
    SortOption('Newest first', (a, b) => compareDates(_dateOf(a, 'createdAt'), _dateOf(b, 'createdAt'), newestFirst: true)),
    SortOption('Oldest first', (a, b) => compareDates(_dateOf(a, 'createdAt'), _dateOf(b, 'createdAt'))),
    SortOption('Preferred date (soonest)', (a, b) => compareDates(_dateOf(a, 'preferredDate'), _dateOf(b, 'preferredDate'))),
    SortOption('Recently updated', (a, b) => compareDates(_dateOf(a, 'updatedAt'), _dateOf(b, 'updatedAt'), newestFirst: true)),
    SortOption('Customer (A–Z)', (a, b) => compareText(_customerOf(a), _customerOf(b))),
    SortOption('City (A–Z)', (a, b) => compareText(_cityOf(a), _cityOf(b))),
  ];

  bool _matchesSearch(Map<String, dynamic> r) {
    final range = _dateRange;
    if (range != null) {
      final d = _reportDateOf(r);
      if (d == null) return false;
      final day = DateTime(d.year, d.month, d.day);
      if (day.isBefore(range.start) || day.isAfter(range.end)) return false;
    }
    final q = _searchCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (matchesReportNumber(q, requestId: _requestNoOf(r), inspectionId: _inspectionIdOf(r))) return true;
    return '${_carOf(r)} ${_customerOf(r)} ${_cityOf(r)}'.toLowerCase().contains(q);
  }

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year, now.month, now.day),
      initialDateRange: _dateRange,
      helpText: 'Report date range',
      builder: (context, child) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 640),
          child: child,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _dateRange = picked;
      _page = 1;
    });
  }

  Widget _searchBar() {
    String fmt(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final range = _dateRange;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _searchCtrl,
          onChanged: (_) => setState(() => _page = 1),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: 'Search by report number / car / customer / city...',
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            suffixIcon: _searchCtrl.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.clear),
                    onPressed: () => setState(() {
                      _searchCtrl.clear();
                      _page = 1;
                    }),
                  ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            SortMenu(
              options: _sortOptions,
              selected: _sort,
              onSelected: (i) => setState(() {
                _sort = i;
                _page = 1;
              }),
            ),
            OutlinedButton.icon(
              onPressed: _pickDateRange,
              icon: const Icon(Icons.date_range_outlined, size: 18),
              label: Text(range == null ? 'Report date range' : '${fmt(range.start)} to ${fmt(range.end)}'),
            ),
            if (range != null)
              TextButton(
                onPressed: () => setState(() {
                  _dateRange = null;
                  _page = 1;
                }),
                child: const Text('Clear dates'),
              ),
          ],
        ),
      ],
    );
  }

  String _s(dynamic v) => (v ?? '').toString();

  String _idOf(Map<String, dynamic> r) {
    return _s(r['id']).isNotEmpty
        ? _s(r['id'])
        : _s(r['_id']).isNotEmpty
            ? _s(r['_id'])
            : _s(r['inspectionRequestId']);
  }

  String _formatAddress(dynamic addr) {
    if (addr == null) return '';
    if (addr is String) return addr;

    if (addr is Map) {
      final parts = <String>[
        _s(addr['address']),
        _s(addr['city']),
        _s(addr['state']),
        _s(addr['zipCode']),
      ].where((x) => x.trim().isNotEmpty).toList();

      return parts.join(', ');
    }

    return _s(addr);
  }

  String _formatWhen(Map<String, dynamic> r) {
    final raw = r['inspectionDate'] ?? r['scheduledAt'] ?? r['createdAt'];
    final s = _s(raw);
    if (s.isEmpty) return '';
    return prettyDateTime(s);
  }

  /// Customer preferred slot (what the admin sees as "Preferred"), falling
  /// back to the generic scheduled/created timestamp.
  String _formatPreferred(Map<String, dynamic> r) {
    final dt = DateTime.tryParse(_s(r['preferredDate']));
    if (dt == null) return '';
    final date = prettyDate(dt);
    final time = _s(r['preferredTime']).trim();
    return time.isEmpty ? date : '$date $time';
  }

  /// Human-readable request number (e.g. VIR-2026-10-0002B) — the same id
  /// the admin assigns from, so the inspector can match jobs to it.
  String _requestNoOf(Map<String, dynamic> r) => _s(r['requestId']).trim();

  String _carOf(Map<String, dynamic> r) {
    final vi = r['vehicleInfo'];
    if (vi is! Map) return '';
    return [_s(vi['make']), _s(vi['model']), _s(vi['year'])]
        .map((x) => x.trim())
        .where((x) => x.isNotEmpty)
        .join(' ');
  }

  String _customerOf(Map<String, dynamic> r) {
    final u = r['userId'];
    if (u is! Map) return '';
    return [_s(u['firstName']), _s(u['lastName'])]
        .map((x) => x.trim())
        .where((x) => x.isNotEmpty)
        .join(' ');
  }

  String _cityOf(Map<String, dynamic> r) {
    final loc = r['location'];
    if (loc is Map && _s(loc['city']).trim().isNotEmpty) return _s(loc['city']).trim();
    return _s(r['city']).trim();
  }

  String _titleOf(Map<String, dynamic> r) {
    final reqNo = _requestNoOf(r);
    if (reqNo.isNotEmpty) return reqNo;
    final t = _s(r['title']);
    if (t.isNotEmpty) return t;
    final name = _s(r['name']);
    if (name.isNotEmpty) return name;
    final type = _s(r['inspectionType']);
    if (type.isNotEmpty) return type;
    return 'Car inspection';
  }

  String _statusOf(Map<String, dynamic> r) {
    final s = _s(r['status']).trim();
    return s.isEmpty ? '-' : s;
  }

  bool _isCompletedStatus(String status) {
    final s = status.toLowerCase().trim();
    return s == 'completed' || s.contains('completed');
  }

  /// The linked inspection (checklist/report) id, if this request already has
  /// submitted work. Backend returns this as either a plain string id or a
  /// populated object ({ _id, ... }) depending on the endpoint.
  String? _inspectionIdOf(Map<String, dynamic> r) {
    final raw = r['inspectionId'];
    if (raw is String) {
      final s = raw.trim();
      if (s.isEmpty || s.toLowerCase() == 'null') return null;
      return s;
    }
    if (raw is Map) {
      final id = (raw['_id'] ?? raw['id'] ?? '').toString().trim();
      return id.isEmpty ? null : id;
    }
    return null;
  }

  /// True when the linked inspection (if any) was rejected by an admin.
  /// The assigned-jobs list endpoint now embeds `inspectionStatus` (and a
  /// redundant `inspectionSummary.status`) directly on each row, so this
  /// reads straight off the row that's already loaded — no extra network
  /// call needed.
  bool _isRejected(Map<String, dynamic> r) {
    if (_inspectionIdOf(r) == null) return false; // nothing submitted yet

    final status = _s(r['inspectionStatus']).trim().toLowerCase();
    if (status.isNotEmpty) return status == 'rejected';

    final summary = r['inspectionSummary'];
    if (summary is Map) {
      return _s(summary['status']).trim().toLowerCase() == 'rejected';
    }
    return false;
  }

  Color _statusBg(String s) {
    final v = s.toLowerCase();
    if (v.contains('complete')) return Colors.green.withOpacity(0.15);
    if (v.contains('progress')) return Colors.orange.withOpacity(0.15);
    if (v.contains('pending')) return Colors.blue.withOpacity(0.12);
    return Colors.black.withOpacity(0.06);
  }

  Color _statusBorder(String s) {
    final v = s.toLowerCase();
    if (v.contains('complete')) return Colors.green.withOpacity(0.35);
    if (v.contains('progress')) return Colors.orange.withOpacity(0.35);
    if (v.contains('pending')) return Colors.blue.withOpacity(0.30);
    return Colors.black.withOpacity(0.14);
  }

  void _openRequest(Map<String, dynamic> r) {
    final id = _idOf(r);
    if (id.isEmpty) return;

    // open details page (NOT start)
    context.push('/dashboard/inspector/requests/$id');
  }

  void _openReport(Map<String, dynamic> r) {
    final requestId = Uri.encodeQueryComponent(_idOf(r));
    context.go('/dashboard/inspector/inspections/${_inspectionIdOf(r)}/report?requestId=$requestId');
  }

  Widget _buildJobCard(Map<String, dynamic> r, bool isMobile, bool isTablet, bool isVeryNarrow) {
    final status = _statusOf(r);
    final isCompleted = _isCompletedStatus(status);
    // Finished reports can be viewed while they await approval too.
    final canViewReport = (_tabOf(r) == 'completed' || _tabOf(r) == 'pending_admin_approval') &&
        _inspectionIdOf(r) != null;
    final rejected = _isRejected(r);
    // Label matches the tab while a finished job still awaits approval.
    final chipStatus = _tabOf(r) == 'pending_admin_approval' ? 'pending_admin_approval' : status;
    final title = _titleOf(r);
    final addr = _formatAddress(r['address']);
    final preferred = _formatPreferred(r);
    final when = preferred.isNotEmpty ? 'Preferred: $preferred' : _formatWhen(r);
    final car = _carOf(r);
    final customer = _customerOf(r);
    final city = _cityOf(r);
    final hasRequestNo = _requestNoOf(r).isNotEmpty;
    final type = _s(r['inspectionType'] ?? r['requestType']).trim();

    Widget meta(IconData icon, String text) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: Colors.black54),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                text,
                style: const TextStyle(color: Colors.black87),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        );

    final statusChip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: rejected ? Colors.red.withOpacity(0.15) : _statusBg(chipStatus),
        border: Border.all(color: rejected ? Colors.red.withOpacity(0.45) : _statusBorder(chipStatus)),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        rejected ? 'Rejected' : prettyLabel(chipStatus),
        style: TextStyle(
          fontWeight: FontWeight.w800,
          color: rejected ? Colors.red.shade800 : null,
        ),
      ),
    );

    // A rejected inspection must still be openable (to redo it) even though
    // the underlying request status may already read "completed".
    final openBtn = FilledButton.tonal(
      onPressed: canViewReport
          ? () => _openReport(r)
          : (isCompleted && !rejected)
              ? null
              : () => _openRequest(r),
      child: Text(canViewReport ? 'View Report' : 'Open'),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          // Tablet gets a bit more interior breathing room than a phone,
          // since the card is stretched wider but not split into columns.
          padding: EdgeInsets.all(isTablet ? 18 : 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const CircleAvatar(
                    radius: 20,
                    child: Icon(Icons.directions_car_filled_outlined),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(fontWeight: FontWeight.w900),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (hasRequestNo && type.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(prettyLabel(type), style: const TextStyle(color: Colors.black54)),
                        ],
                        if (car.isNotEmpty || customer.isNotEmpty || city.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 14,
                            runSpacing: 4,
                            children: [
                              if (car.isNotEmpty) meta(Icons.directions_car_outlined, car.toUpperCase()),
                              if (customer.isNotEmpty) meta(Icons.person_outline, customer.toUpperCase()),
                              if (city.isNotEmpty) meta(Icons.location_on_outlined, city.toUpperCase()),
                            ],
                          ),
                        ],
                        const SizedBox(height: 6),
                        if (addr.trim().isNotEmpty)
                          Text(
                            addr,
                            style: const TextStyle(color: Colors.black54),
                            maxLines: isMobile ? 3 : 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (when.trim().isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            when,
                            style: const TextStyle(color: Colors.black54),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (!isMobile)
                    Row(
                      children: [
                        statusChip,
                        const SizedBox(width: 10),
                        SizedBox(height: 36, child: openBtn),
                      ],
                    ),
                ],
              ),
              if (isMobile) ...[
                const SizedBox(height: 12),
                if (isVeryNarrow)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      statusChip,
                      const SizedBox(height: 10),
                      SizedBox(width: double.infinity, height: 40, child: openBtn),
                    ],
                  )
                else
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [statusChip, SizedBox(height: 36, child: openBtn)],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = Responsive.isMobile(context);
    final isTablet = Responsive.isTablet(context);
    // Sub-mobile tier not covered by Responsive (only phones this narrow
    // need the extra-compact button treatment) — kept as a raw check.
    final isVeryNarrow = MediaQuery.sizeOf(context).width < 380;

    final counts = countByStatus(_jobs.map(_tabOf));
    // The selected status may have no jobs left after a refresh → show All.
    final tab = counts.containsKey(_tab) ? _tab : null;
    final filtered = sortedBy(
        _jobs.where((r) => (tab == null || _tabOf(r) == tab) && _matchesSearch(r)), _sortOptions[_sort]);
    final totalPages = (filtered.length / _pageSize).ceil().clamp(1, 999999);
    final page = _page.clamp(1, totalPages);
    final visible = filtered.skip((page - 1) * _pageSize).take(_pageSize);

    return AppShell(
      title: 'Inspector Dashboard',
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Stack(
            children: [
              ListView(
                controller: _scrollCtrl,
                // Job cards carry a fair bit of info per row (title, address,
                // schedule, status, action) — at tablet width that's still
                // more comfortable as a single wide column than squeezed into
                // a 2-up grid, so we keep the list but give it more breathing
                // room via the shared tablet/desktop padding scale.
                padding: Responsive.pagePadding(context).copyWith(bottom: 28),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Assigned Jobs',
                          style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
                        ),
                      ),
                      if (_jobs.isNotEmpty)
                        Text('${_jobs.length} total', style: const TextStyle(color: Colors.black54)),
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: 'Refresh',
                        onPressed: _loading ? null : _refresh,
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  if (_jobs.isNotEmpty) ...[
                    _searchBar(),
                    const SizedBox(height: 12),
                    StatusTabs(
                      counts: counts,
                      selected: tab,
                      onSelected: (s) => setState(() {
                        _tab = s;
                        _page = 1;
                      }),
                    ),
                    const SizedBox(height: 12),
                  ],

                  if (_error != null) ...[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          children: [
                            Text('Failed to load jobs: $_error', textAlign: TextAlign.center),
                            const SizedBox(height: 10),
                            FilledButton.tonal(onPressed: _refresh, child: const Text('Retry')),
                          ],
                        ),
                      ),
                    ),
                  ] else if (!_loading && filtered.isEmpty) ...[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(_jobs.isEmpty ? 'No assigned jobs found.' : 'No jobs match your search.'),
                      ),
                    ),
                  ] else ...[
                    ...visible.map((r) => _buildJobCard(r, isMobile, isTablet, isVeryNarrow)),
                    if (totalPages > 1) ...[
                      const SizedBox(height: 8),
                      PaginationBar(
                        currentPage: page,
                        totalPages: totalPages,
                        totalItems: filtered.length,
                        pageSize: _pageSize,
                        onPrev: page > 1 ? () => _goToPage(page - 1) : null,
                        onNext: page < totalPages ? () => _goToPage(page + 1) : null,
                      ),
                    ],
                  ],
                ],
              ),
              if (_loading)
                Positioned.fill(
                  child: Container(
                    color: Colors.black.withValues(alpha: 0.04),
                    alignment: Alignment.center,
                    child: const CircularProgressIndicator(),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}