import 'package:flutter/material.dart';

import '../../../../../models/app_user.dart';
import '../../../../../services/service_locator.dart';
import '../../../../shared/top_snackbar.dart';

class InspectionRequestManageDialog extends StatefulWidget {
  final String requestMongoId; // _id
  final String requestDisplayId; // Req-001
  final String status;
  final String? assignedInspectorId; // string id (optional)
  final Map<String, dynamic>? assignedInspectorObj; // object (optional)

  const InspectionRequestManageDialog({
    super.key,
    required this.requestMongoId,
    required this.requestDisplayId,
    required this.status,
    this.assignedInspectorId,
    this.assignedInspectorObj,
  });

  bool get alreadyAssigned => assignedInspectorId != null;

  @override
  State<InspectionRequestManageDialog> createState() => _InspectionRequestManageDialogState();
}

class _InspectionRequestManageDialogState extends State<InspectionRequestManageDialog> {
  AppUser? _selected;
  AppUser? _currentInspector;
  bool _saving = false;

  late Future<List<AppUser>> _inspectorsFuture;

  @override
  void initState() {
    super.initState();
    _currentInspector = _buildAssignedFromObj();
    _inspectorsFuture = _loadInspectors();
  }

  AppUser? _buildAssignedFromObj() {
    final obj = widget.assignedInspectorObj;
    if (obj == null) return null;

    final id = (obj['_id'] ?? obj['id'] ?? '').toString();
    final email = (obj['email'] ?? '').toString();

    if (id.isEmpty && email.isEmpty) return null;

    return AppUser(
      id: id,
      email: email,
      firstName: obj['firstName']?.toString(),
      lastName: obj['lastName']?.toString(),
      role: 'inspector',
      status: (obj['status'] ?? 'active').toString(),
      phone: obj['phone']?.toString(),
      availableStatus: obj['availableStatus']?.toString(),
      isAssigned: obj['is_assigned'] == true,
      otpVerified: obj['otpVerified'] == true,
      createdAt: null,
      updatedAt: null,
    );
  }

  // Fails open: an inspector is only excluded when availableStatus explicitly
  // says so. A null/empty/unrecognized value is treated as available, because
  // hiding an assignable inspector is worse for an admin than occasionally
  // showing one whose availability we couldn't determine.
  bool _isAvailable(AppUser u) {
    final raw = (u.availableStatus ?? '').trim().toLowerCase();
    if (raw.isEmpty) return true;
    return !raw.contains('unavailable');
  }

  Future<List<AppUser>> _loadInspectors() async {
    final all = await usersService.listAllInspectors();

    final inspectors = all
        .where((u) =>
            u.role.toLowerCase() == 'inspector' && u.status.toLowerCase() == 'active' && _isAvailable(u))
        .toList();

    // fallback: if current inspector missing, match by id
    if (_currentInspector == null && widget.assignedInspectorId != null) {
      try {
        _currentInspector = inspectors.firstWhere((u) => u.id == widget.assignedInspectorId);
      } catch (_) {}
    }

    // Sort by current workload (fewest active assignments first) so admin
    // naturally assigns to whoever is least busy, falling back to
    // alphabetical order when workload is equal or unknown.
    //
    // NOTE: `assignedInspectionsCount` is always null today — the backend
    // does not populate it yet (see Autoscope Backend Brief ticket on
    // workload-based assignment ordering). Until then this comparator
    // degrades to today's plain alphabetical sort, so shipping this now is
    // safe; ordering will start reflecting real workload automatically once
    // the backend field is populated, with zero further frontend changes.
    inspectors.sort((a, b) {
      final aCount = a.assignedInspectionsCount ?? 1 << 30;
      final bCount = b.assignedInspectionsCount ?? 1 << 30;

      final workloadComparison = aCount.compareTo(bCount);
      if (workloadComparison != 0) return workloadComparison;

      return a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase());
    });

    return inspectors;
  }

  void _snack(String msg, String variant) {
    showTopSnack(context, msg, variant: variant);
  }

  Future<void> _submit() async {
    if (_selected == null) return;

    setState(() => _saving = true);
    try {
      await inspectionRequestsService.assignRequest(
        requestId: widget.requestMongoId,
        inspectorId: _selected!.id,
      );

      if (!mounted) return;

      _snack(
        widget.alreadyAssigned ? 'Inspector reassigned successfully' : 'Inspector assigned successfully',
        'success',
      );

      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      _snack('Operation failed: $e', 'error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _assignedInspectorCard() {
    if (_currentInspector == null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.orange.withOpacity(0.08),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Text(
          'No inspector assigned yet.',
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.green.withOpacity(0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: Colors.green.withOpacity(0.15),
            foregroundColor: Colors.green,
            child: const Icon(Icons.badge_outlined),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _currentInspector!.fullName,
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
                Text(
                  _currentInspector!.email,
                  style: const TextStyle(color: Colors.black54),
                ),
              ],
            ),
          ),
          Chip(
            label: Text(_currentInspector!.status),
            backgroundColor: Colors.green.withOpacity(0.12),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.alreadyAssigned ? 'Reassign Inspector' : 'Assign Inspector';

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // header
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Manage • ${widget.requestDisplayId}',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: _saving ? null : () => Navigator.pop(context, false),
                  ),
                ],
              ),

              const SizedBox(height: 8),
              const Divider(),

              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Assigned Inspector',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(height: 8),
              _assignedInspectorCard(),

              const SizedBox(height: 18),

              Align(
                alignment: Alignment.centerLeft,
                child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
              const SizedBox(height: 10),

              FutureBuilder<List<AppUser>>(
                future: _inspectorsFuture,
                builder: (context, snap) {
                  if (snap.connectionState == ConnectionState.waiting) {
                    return const LinearProgressIndicator();
                  }
                  if (snap.hasError) {
                    return const Text('Failed to load inspectors');
                  }

                  final list = snap.data ?? [];
                  if (list.isEmpty) {
                    return const Text('No active inspectors available.');
                  }

                  // Don’t show current inspector in dropdown
                  final options = list.where((u) {
                    if (_currentInspector == null) return true;
                    return u.id != _currentInspector!.id;
                  }).toList();

                  return DropdownButtonFormField<AppUser>(
                    isExpanded: true,
                    value: _selected,
                    autovalidateMode: AutovalidateMode.onUserInteraction, // ✅ only this field
                    items: options
                        .map(
                          (u) => DropdownMenuItem(
                            value: u,
                            child: Text(
                              u.assignedInspectionsCount != null
                                  ? '${u.fullName} (${u.email}) — ${u.assignedInspectionsCount} active jobs'
                                  : '${u.fullName} (${u.email})',
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: _saving ? null : (v) => setState(() => _selected = v),
                    decoration: const InputDecoration(
                      labelText: 'Select Inspector',
                      border: OutlineInputBorder(),
                    ),
                  );
                },
              ),

              const SizedBox(height: 16),

              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving ? null : () => Navigator.pop(context, false),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _saving || _selected == null ? null : _submit,
                      child: Text(
                        _saving
                            ? 'Saving...'
                            : widget.alreadyAssigned
                                ? 'Reassign'
                                : 'Assign',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
