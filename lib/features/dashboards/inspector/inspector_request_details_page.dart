import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../shared/app_shell.dart';
import '../../shared/utils/display_format.dart';
import '../../shared/utils/responsive.dart';
import '../../../services/service_locator.dart';

class InspectorRequestDetailsPage extends StatefulWidget {
  final String requestId;
  const InspectorRequestDetailsPage({super.key, required this.requestId});

  @override
  State<InspectorRequestDetailsPage> createState() => _InspectorRequestDetailsPageState();
}

class _InspectorRequestDetailsPageState extends State<InspectorRequestDetailsPage> {
  late Future<Map<String, dynamic>> _future;
  int _tick = 0;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<Map<String, dynamic>> _load() async {
    final res = await inspectionRequestsService.getRequestById(widget.requestId);

    Map<String, dynamic> data;
    if (res is Map && res['data'] is Map) {
      final d = Map<String, dynamic>.from(res['data']);
      data = (d['request'] is Map) ? Map<String, dynamic>.from(d['request']) : d;
    } else {
      data = res;
    }

    // ⚠️ Verified against the live API: unlike the inspector-assigned LIST
    // endpoint, GET /inspection-requests/:id does NOT embed inspection-level
    // status/rejection fields on the request document. Those only exist on
    // GET /checklists/inspections/:id, and under different key names there
    // (`status`, `adminRejectionReason`) — so we fetch it separately here and
    // remap into `inspectionStatus`/`rejectionReason` to match what the rest
    // of this page (and the assigned-list page) already expect. Best-effort:
    // if this call fails, the page still renders using just the request data.
    final inspectionId = (data['inspectionId'] ?? '').toString();
    if (inspectionId.isNotEmpty) {
      try {
        final insRes = await inspectionRequestsService.getInspectionById(inspectionId);
        final insData = (insRes['data'] is Map) ? Map<String, dynamic>.from(insRes['data']) : insRes;
        final inspection = (insData['inspection'] is Map)
            ? Map<String, dynamic>.from(insData['inspection'])
            : insData;
        data['inspectionStatus'] = inspection['status'];
        data['rejectionReason'] = inspection['adminRejectionReason'];
      } catch (_) {
        // leave inspectionStatus/rejectionReason unset — banner just won't show
      }
    }

    return data;
  }

  // Inspection-level status (approved/rejected/pending_admin_approval) +
  // rejection reason, normalized into `data` by `_load()` above.
  String _inspectionStatusOf(Map<String, dynamic> r) =>
      (r['inspectionStatus'] ?? '').toString().trim().toLowerCase();

  String _rejectionReasonOf(Map<String, dynamic> r) =>
      (r['rejectionReason'] ?? '').toString().trim();

  bool _isRejectedRow(Map<String, dynamic> r) => _inspectionStatusOf(r) == 'rejected';

  void _reload() {
    setState(() {
      _tick++;
      _future = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = Responsive.isMobile(context);
    // Sub-mobile tier not covered by Responsive — kept as a raw check, only
    // used to further compact the bottom action buttons on very small phones.
    final isVeryNarrow = MediaQuery.sizeOf(context).width < 420;

    return AppShell(
      title: 'Request Details',
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1200),
          child: FutureBuilder<Map<String, dynamic>>(
            key: ValueKey(_tick),
            future: _future,
            builder: (context, snap) {
              if (snap.connectionState == ConnectionState.waiting) {
                return const Padding(
                  padding: EdgeInsets.all(30),
                  child: Center(child: CircularProgressIndicator()),
                );
              }

              if (snap.hasError) {
                return Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    children: [
                      Text('Failed to load request:\n${snap.error}', textAlign: TextAlign.center),
                      const SizedBox(height: 10),
                      FilledButton.tonal(onPressed: _reload, child: const Text('Retry')),
                    ],
                  ),
                );
              }

              final r = snap.data ?? {};
              final requestId = (r['requestId'] ?? r['_id'] ?? widget.requestId).toString();
              final status = (r['status'] ?? 'pending').toString();
              final type = (r['requestType'] ?? r['type'] ?? 'Inspection').toString();
              final isRejected = _isRejectedRow(r);
              // Submitted and waiting for the admin: the inspector can still edit it.
              final isAwaitingApproval = _inspectionStatusOf(r) == 'pending_admin_approval';
              final startLabel = isRejected
                  ? 'Redo Inspection'
                  : (isAwaitingApproval ? 'Edit Inspection' : 'Start Inspection');
              final startPath = '/dashboard/inspector/requests/${widget.requestId}/start'
                  '${isAwaitingApproval ? "?edit=1" : ""}';
              final rejectionReason = _rejectionReasonOf(r);

              final user = (r['userId'] is Map) ? Map<String, dynamic>.from(r['userId']) : <String, dynamic>{};
              final name = '${(user['firstName'] ?? '').toString()} ${(user['lastName'] ?? '').toString()}'.trim();
              final email = (user['email'] ?? '').toString();
              final phone = (user['phone'] ?? '').toString();

              final vehicle =
                  (r['vehicleInfo'] is Map) ? Map<String, dynamic>.from(r['vehicleInfo']) : <String, dynamic>{};
              final make = (vehicle['make'] ?? '').toString();
              final model = (vehicle['model'] ?? '').toString();
              final year = (vehicle['year'] ?? '').toString();
              final vin = (vehicle['vin'] ?? '').toString();
              final plate = (vehicle['licensePlate'] ?? '').toString();

              final loc = (r['location'] is Map) ? Map<String, dynamic>.from(r['location']) : <String, dynamic>{};
              final address = (loc['address'] ?? '').toString();
              final city = (loc['city'] ?? '').toString();
              final state = (loc['state'] ?? '').toString();
              final zip = (loc['zipCode'] ?? '').toString();

              final preferredDate = DateTime.tryParse((r['preferredDate'] ?? '').toString())?.toLocal();
              final preferredTime = (r['preferredTime'] ?? '').toString();

              final notes = (r['notes'] ?? '').toString();

              final customerCard = _SectionCard(
                title: 'Customer',
                icon: Icons.person_outline,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _kv(context, 'Name', name.isEmpty ? '-' : name),
                    _kv(context, 'Email', email.isEmpty ? '-' : email),
                    _kv(context, 'Phone', phone.isEmpty ? '-' : phone),
                  ],
                ),
              );

              final vehicleCard = _SectionCard(
                title: 'Vehicle',
                icon: Icons.directions_car_outlined,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _kv(context, 'Make', make.isEmpty ? '-' : make),
                    _kv(context, 'Model', model.isEmpty ? '-' : model),
                    _kv(context, 'Year', year.isEmpty ? '-' : year),
                    _kv(context, 'VIN', vin.isEmpty ? '-' : vin),
                    _kv(context, 'Plate', plate.isEmpty ? '-' : plate),
                  ],
                ),
              );

              final scheduleCard = _SectionCard(
                title: 'Schedule',
                icon: Icons.event_available_outlined,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _kv(context, 'Preferred Date', preferredDate == null ? '-' : _fmt(preferredDate)),
                    _kv(context, 'Preferred Time', preferredTime.isEmpty ? '-' : preferredTime),
                  ],
                ),
              );

              final locationCard = _SectionCard(
                title: 'Location',
                icon: Icons.location_on_outlined,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _kv(context, 'Address', address.isEmpty ? '-' : address),
                    _kv(context, 'City', city.isEmpty ? '-' : city),
                    _kv(context, 'State', state.isEmpty ? '-' : state),
                    _kv(context, 'Zip', zip.isEmpty ? '-' : zip),
                  ],
                ),
              );

              final notesCard = _SectionCard(
                title: 'Notes',
                icon: Icons.notes_outlined,
                child: Text(notes.isEmpty ? '-' : notes),
              );

              final statusChip = isRejected
                  ? Chip(
                      label: const Text('Rejected'),
                      labelStyle: TextStyle(color: Colors.red.shade800, fontWeight: FontWeight.w800),
                      backgroundColor: Colors.red.withOpacity(0.15),
                      side: BorderSide(color: Colors.red.withOpacity(0.45)),
                    )
                  : Chip(label: Text(prettyLabel(status)));

              return ListView(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
                children: [
                  // Header
                  if (!isMobile)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '$requestId • ${prettyLabel(type)}',
                            style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        statusChip,
                        const SizedBox(width: 10),
                        IconButton(onPressed: _reload, icon: const Icon(Icons.refresh)),
                      ],
                    )
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$requestId • ${prettyLabel(type)}',
                          style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            statusChip,
                            OutlinedButton.icon(
                              onPressed: _reload,
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('Refresh'),
                            ),
                          ],
                        ),
                      ],
                    ),

                  const SizedBox(height: 12),

                  if (isRejected) ...[
                    _RejectedBanner(reason: rejectionReason),
                    const SizedBox(height: 12),
                  ],

                  // Sections (re-ordered for desktop)
                  //
                  // This used its own maxWidth>=900 check, separate from the
                  // page's isMobile — consolidated onto the shared breakpoint
                  // scale below. The 2-column card row needs real width (each
                  // card has a fixed 140px label column plus value text), so
                  // it isn't turned on for the whole tablet range: portrait
                  // tablets (the "medium" tier, 600-839) still get the mobile
                  // stacked order, while landscape tablets/small laptops
                  // ("expanded", 840-1199, which is where the old >=900
                  // threshold mostly lived) and desktop get the 2-column
                  // treatment.
                  LayoutBuilder(
                    builder: (context, c) {
                      final size = Responsive.screenSizeForWidth(c.maxWidth);
                      final wide = size != ScreenSize.compact && size != ScreenSize.medium;
                      if (!wide) {
                        // Mobile order stays one by one (existing order)
                        return Column(
                          children: [
                            customerCard,
                            const SizedBox(height: 12),
                            vehicleCard,
                            const SizedBox(height: 12),
                            scheduleCard,
                            const SizedBox(height: 12),
                            locationCard,
                            const SizedBox(height: 12),
                            notesCard,
                          ],
                        );
                      }

                      // ✅ Desktop order requested:
                      // vehicle -> location
                      // schedule -> customer
                      return Column(
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: vehicleCard),
                              const SizedBox(width: 12),
                              Expanded(child: locationCard),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: scheduleCard),
                              const SizedBox(width: 12),
                              Expanded(child: customerCard),
                            ],
                          ),
                          const SizedBox(height: 12),
                          notesCard,
                        ],
                      );
                    },
                  ),

                  const SizedBox(height: 14),

                  // Actions
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        children: [
                          if (!isVeryNarrow)
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () => context.pop(),
                                    child: const Text('Back'),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: FilledButton(
                                    style: isRejected
                                        ? FilledButton.styleFrom(backgroundColor: Colors.red.shade700)
                                        : null,
                                    onPressed: () => context.go(startPath),
                                    child: Text(startLabel),
                                  ),
                                ),
                              ],
                            )
                          else
                            Column(
                              children: [
                                SizedBox(
                                  width: double.infinity,
                                  child: FilledButton(
                                    style: isRejected
                                        ? FilledButton.styleFrom(backgroundColor: Colors.red.shade700)
                                        : null,
                                    onPressed: () => context.go(startPath),
                                    child: Text(startLabel),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                SizedBox(
                                  width: double.infinity,
                                  child: OutlinedButton(
                                    onPressed: () => context.pop(),
                                    child: const Text('Back'),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  static Widget _kv(BuildContext context, String k, String v) {
    final isMobile = Responsive.isMobile(context);

    if (!isMobile) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 140, child: Text(k, style: const TextStyle(color: Colors.black54))),
            const SizedBox(width: 10),
            Expanded(child: Text(v)),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: const TextStyle(color: Colors.black54, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(v),
        ],
      ),
    );
  }

  static String _fmt(DateTime d) => prettyDate(d);
}

/// Distinct red/warning banner shown when the admin has rejected the
/// submitted inspection — styled after the red 'error' variant used by
/// [showTopSnack] elsewhere in the app, so rejected feedback reads
/// consistently with other error states.
class _RejectedBanner extends StatelessWidget {
  final String reason;

  const _RejectedBanner({required this.reason});

  @override
  Widget build(BuildContext context) {
    final hasReason = reason.trim().isNotEmpty;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.red.withOpacity(0.08),
        border: Border.all(color: Colors.red.withOpacity(0.45)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.error_outline, color: Colors.red.shade700),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Rejected — needs revision',
                  style: TextStyle(
                    color: Colors.red.shade800,
                    fontWeight: FontWeight.w900,
                    fontSize: 16,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            hasReason
                ? 'Admin feedback: $reason'
                : 'Admin feedback: No reason was provided. Please reach out to your admin for details before redoing this inspection.',
            style: TextStyle(color: Colors.red.shade900, height: 1.35),
          ),
          const SizedBox(height: 6),
          Text(
            'Tap "Redo Inspection" below to fix the issues and resubmit. Your previously entered answers will be restored automatically.',
            style: TextStyle(color: Colors.red.shade900.withOpacity(0.85), fontSize: 12.5),
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Widget child;

  const _SectionCard({
    required this.title,
    required this.icon,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      elevation: 0,
      color: Colors.black.withOpacity(0.02),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.05),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, size: 18, color: Colors.black87),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}