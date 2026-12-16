import 'dart:async';
import 'dart:typed_data';

// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../../models/checklist_template.dart';
import '../../../services/service_locator.dart';
import '../../../services/dropdown_config_service.dart';
import '../../../services/rating_scale_service.dart';
import '../../../services/inspection_requests_service.dart' show VehicleCatalog;
import '../../shared/app_shell.dart';
import '../../shared/top_snackbar.dart';
import '../../shared/utils/image_compress.dart';
import '../../shared/utils/responsive.dart';
import '../../shared/widgets/image_uploader.dart';
import '../../shared/widgets/media_uploader.dart';
import '../../shared/widgets/web_camera_capture_web.dart';

// ✅ Damage marker editor + DamageCoordinate
import 'widgets/damage_marker_editor.dart';

/// ✅ Forces ALL user-typed text to UPPERCASE
class UpperCaseTextFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final upper = newValue.text.toUpperCase();

    final base = newValue.selection.baseOffset > upper.length
        ? upper.length
        : newValue.selection.baseOffset;
    final extent = newValue.selection.extentOffset > upper.length
        ? upper.length
        : newValue.selection.extentOffset;

    return newValue.copyWith(
      text: upper,
      selection: TextSelection(baseOffset: base, extentOffset: extent),
      composing: TextRange.empty,
    );
  }
}

class StartInspectionPage extends StatefulWidget {
  final String requestId; // inspection-request _id
  /// Editing an inspection that was already submitted and awaits admin
  /// approval: answers come from the saved draft, and the status is left as it
  /// is (no "start" call) until the inspector resubmits.
  final bool editMode;
  const StartInspectionPage({super.key, required this.requestId, this.editMode = false});

  @override
  State<StartInspectionPage> createState() => _StartInspectionPageState();
}

class _StartInspectionPageState extends State<StartInspectionPage> {
  late Future<List<ChecklistTemplate>> _future;
  ChecklistTemplate? _selectedTemplate;

  /// Wizard section index:
  /// 0 Vehicle Details
  /// 1 Service & Warranty
  /// 2 Interior Details
  /// 3 Exterior Details
  /// 4.. checklist types
  /// last = Damaged Coordinates
  int _section = 0;

  /// ✅ IMPORTANT: We will use inspectionRequestId as the "inspectionId" for section-progress APIs
  String get _progressId => widget.requestId;

  bool _startingInspection = false;
  bool _inspectionStarted = false;
  String? _startError;

  bool _submitting = false;
  bool _savingDraft = false;

  final _scrollCtrl = ScrollController();
  final _upper = UpperCaseTextFormatter();

  // progress restore
  bool _progressFetched = false;
  bool _progressApplied = false;
  Map<String, dynamic>? _progressSnapshot;

  // ============================
  // FORM KEYS
  // ============================
  final _vehicleFormKey = GlobalKey<FormState>();
  final _serviceFormKey = GlobalKey<FormState>();
  final _interiorFormKey = GlobalKey<FormState>();
  final _exteriorFormKey = GlobalKey<FormState>();

  // ============================
  // REPORT INPUT CONTROLLERS
  // ============================

  // Vehicle Details
  final makeCtrl = TextEditingController();
  final modelCtrl = TextEditingController();
  final gradeVariantCtrl = TextEditingController();
  final engineCapacityCtrl = TextEditingController();
  final modelYearCtrl = TextEditingController();
  final cylinderSizeCtrl = TextEditingController();
  final transmissionCtrl = TextEditingController();
  final fuelTypeCtrl = TextEditingController();
  final driveTrainCtrl = TextEditingController();
  final bodyTypeCtrl = TextEditingController();
  final specsCtrl = TextEditingController();
  final odometerCtrl = TextEditingController();
  final registrationNoCtrl = TextEditingController();
  final emiratesRegAtCtrl = TextEditingController();
  final chassisNoCtrl = TextEditingController();
  String? _chassisNoPhotoUrl;
  bool _chassisUploading = false;

  final ownershipTypeCtrl = TextEditingController();

  // Service & Warranty Overview
  String? serviceHistory; // Available / Not Available
  final servicedWithCtrl = TextEditingController(); // Agency / Third party
  final lastServiceDateCtrl = TextEditingController(); // yyyy-mm-dd (picked)
  String? warrantyAvailable; // Yes/No
  final warrantyEndsInCtrl = TextEditingController(); // MMM-yy (picked)
  String? hadAccidents; // Yes/No

  // Interior Details
  final seatsCtrl = TextEditingController();
  final interiorColorCtrl = TextEditingController();
  final upholsteryCtrl = TextEditingController();
  final numberOfKeysCtrl = TextEditingController();
  String? interiorModificationDone; // Yes/No

  // Exterior Details
  final exteriorColorCtrl = TextEditingController();
  final doorsCtrl = TextEditingController();
  final wheelSizeCtrl = TextEditingController();
  String? _wheelType;
  final wheelTypeOtherCtrl = TextEditingController();
  bool _wheelSizeIsOther = false;
  final wheelSizeOtherCtrl = TextEditingController();
  bool _specsIsOther = false;
  final specsOtherCtrl = TextEditingController();
  String? exteriorModificationDone; // Yes/No

  // ============================
  // ✅ DAMAGED COORDINATES
  // ============================
  static const String _carTopImageAsset = 'assets/images/car_views/top.jpg';
  List<DamageCoordinate> _damagedCoordinates = [];

  Map<String, dynamic> _buildDamagedCoordinatesPayload() {
    return {
      'data': _damagedCoordinates.map((d) => d.toApiJson()).toList(),
    };
  }

  // ============================
  // ✅ Make/Model dropdowns (API + OTHER)
  // ============================
  bool loadingMakes = false;
  bool loadingModels = false;

  List<String> makes = [];
  List<String> models = [];

  String? selectedMake; // MAKE NAME (UPPERCASE)
  String? selectedModel; // MODEL NAME (UPPERCASE)

  bool _makeIsOther = false;
  bool _modelIsOther = false;
  final otherMakeCtrl = TextEditingController();
  final otherModelCtrl = TextEditingController();

  // ============================
  // ✅ Variant/Engine catalog cascade (Make+Model → vehicle-specs lookup)
  // Backend endpoint may not exist yet — any failure just yields an empty
  // list and the rest of the form behaves exactly as it does today.
  // ============================
  bool _loadingVehicleSpecs = false;
  List<Map<String, dynamic>> _vehicleSpecRows = [];

  /// Full vehicle-specs catalog, fetched fresh once when the form opens
  /// (in _loadMakes). Makes, models and Variant/Engine rows all come from it.
  VehicleCatalog? _catalog;
  String? selectedVariant;
  Map<String, dynamic>? selectedEngineSpec;
  bool _engineIsOther = false; // Engine dropdown set to "Other" (engine not in catalog)

  // ============================
  // CHECKLIST STATE
  // ============================

  final Map<String, String?> _grade = {}; // selected option label
  final Map<String, TextEditingController> _remarks = {};
  final Map<String, List<String>> _itemPhotos = {};

  final Map<int, TextEditingController> _overallRemarks = {};
  final Map<int, List<String>> _overallPhotos = {};
  final Map<int, List<String>> _overallVideos = {};

  // Live, admin-configurable grading scale (falls back to the legacy
  // hardcoded scale below until it loads, or if it fails to load).
  RatingScale? _ratingScale;

  /// Dropdown option labels for grading a checklist item — sourced from the
  /// live rating scale when available, else the fallback scale.
  List<String> get _gradeOptions {
    final tiers = _ratingScale?.tiers ?? RatingScale.fallbackTiers;
    final naLabel = _ratingScale?.notApplicableLabel ?? RatingScale.fallbackNotApplicableLabel;
    return [...tiers.map((t) => t.label), naLabel];
  }

  // Configurable — loaded from the backend via DropdownConfigService.load()
  List<String> _transmissionOptions    = const [];
  List<String> _fuelTypeOptions        = const [];
  List<String> _cylinderSizeOptions    = const [];
  List<String> _driveTrainOptions      = const [];
  List<String> _specsOptions           = const [];  // no 'OTHER' — appended in UI
  List<String> _bodyTypeOptions        = const [];
  List<String> _wheelSizeOptions       = const [];  // no 'Other' — appended in UI
  List<String> _wheelTypeOptions       = const [];  // no 'Other' — appended in UI
  List<String> _servicedWithOptions    = const [];
  List<String> _seatsOptions           = const [];
  List<String> _interiorColorOptions   = const [];
  List<String> _exteriorColorOptions   = const [];
  List<String> _upholsteryOptions      = const [];
  List<String> _numberOfKeysOptions    = const [];
  List<String> _doorsOptions           = const [];
  List<String> _ownershipTypeOptions             = const [];
  List<String> _serviceHistoryOptions            = const [];
  List<String> _warrantyAvailableOptions         = const [];
  List<String> _hadAccidentsOptions              = const [];
  List<String> _modificationDoneInteriorOptions  = const [];
  List<String> _modificationDoneExteriorOptions  = const [];

  // "Other" text controllers for every configurable dropdown
  final Map<String, TextEditingController> _otherCtrls = {};

  // Active status — populated from the API; all fields visible until loaded.
  Map<String, bool> _fieldActive = {};
  bool _fieldActiveLoaded = false;

  // A field is shown only if the backend returned it AND its status is active.
  // Before the API responds (_fieldActiveLoaded == false) everything is visible.
  bool _isActive(String key) => !_fieldActiveLoaded || _fieldActive[key] == true;

  // Custom fields defined by admin
  List<CustomField> _customFields = [];
  final Map<String, String> _customFieldValues = {};           // keyed by field.id
  final Map<String, TextEditingController> _customTextCtrls = {}; // keyed by field.id (text) or field.id+'_other' (dropdown other)

  /// Looks up the numeric rating for a selected grade label from the live
  /// rating scale (or the fallback scale). Returns null for "Not Applicable"
  /// / any label that isn't a scored tier — same convention as before.
  double? _gradeToRating(String? v) {
    if (v == null) return null;
    final tiers = _ratingScale?.tiers ?? RatingScale.fallbackTiers;
    for (final t in tiers) {
      if (t.label == v) return t.value;
    }
    return null;
  }

  String? _gradeToStatus(String? v) {
    if (v == null) return null;
    return v.trim();
  }

  bool _isHttpUrl(String s) {
    final u = Uri.tryParse(s.trim());
    return u != null && (u.scheme == 'http' || u.scheme == 'https');
  }

  @override
  void initState() {
    super.initState();
    _future = _loadTemplates();
    _loadMakes();
    _loadDropdownConfig();
    _loadRatingScale();
    _loadEmirateNames();

    for (final key in const [
      'gradeVariant', 'cylinderSize', 'transmission', 'fuelType', 'driveTrain',
      'bodyType',
      'seats', 'interiorColor', 'exteriorColor', 'upholstery', 'numberOfKeys',
      'doors', 'servicedWith',
      // Fixed-choice fields + catalog lookups also offer "Other" so a value
      // missing from the catalog or admin lists never blocks an inspection.
      'ownershipType', 'serviceHistory', 'warrantyAvailable', 'hadAccidents',
      'modificationDoneInterior', 'modificationDoneExterior', 'modelYear', 'engine',
      'emiratesRegAt',
    ]) {
      _otherCtrls[key] = TextEditingController();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      // ✅ On "Start Inspection" open, fetch draft first and fill all data
      _bootstrapStartInspection();
    });
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();

    for (final c in _remarks.values) {
      c.dispose();
    }
    for (final c in _overallRemarks.values) {
      c.dispose();
    }

    makeCtrl.dispose();
    modelCtrl.dispose();
    gradeVariantCtrl.dispose();
    engineCapacityCtrl.dispose();
    modelYearCtrl.dispose();
    cylinderSizeCtrl.dispose();
    transmissionCtrl.dispose();
    fuelTypeCtrl.dispose();
    driveTrainCtrl.dispose();
    bodyTypeCtrl.dispose();
    specsCtrl.dispose();
    odometerCtrl.dispose();
    registrationNoCtrl.dispose();
    emiratesRegAtCtrl.dispose();
    chassisNoCtrl.dispose();
    ownershipTypeCtrl.dispose();

    servicedWithCtrl.dispose();
    lastServiceDateCtrl.dispose();
    warrantyEndsInCtrl.dispose();

    seatsCtrl.dispose();
    interiorColorCtrl.dispose();
    upholsteryCtrl.dispose();
    numberOfKeysCtrl.dispose();

    exteriorColorCtrl.dispose();
    doorsCtrl.dispose();
    wheelSizeCtrl.dispose();
    wheelSizeOtherCtrl.dispose();
    wheelTypeOtherCtrl.dispose();
    specsOtherCtrl.dispose();

    otherMakeCtrl.dispose();
    otherModelCtrl.dispose();

    for (final c in _otherCtrls.values) {
      c.dispose();
    }
    for (final c in _customTextCtrls.values) {
      c.dispose();
    }

    super.dispose();
  }

  void _snack(String msg, String variant) {
    showTopSnack(context, msg, variant: variant);
  }

  // ── Dropdown config ───────────────────────────────────────────────────────

  /// Active emirate names from admin Emirates & Areas — the same source the
  /// request form uses. Empty on failure (field falls back to free text).
  List<String> _emirateNames = const [];

  Future<void> _loadEmirateNames() async {
    try {
      final list = await emiratesService.listEmirates();
      if (!mounted) return;
      setState(() => _emirateNames = list.where((e) => e.isActive).map((e) => e.name).toList());
    } catch (_) {
      // Keep the free-text fallback.
    }
  }

  Future<void> _loadDropdownConfig() async {
    // Fresh from the admin configuration every time the form opens, so admin
    // changes apply immediately instead of after a full page reload.
    dropdownConfigService.clearCache();
    final results = await Future.wait([
      dropdownConfigService.load(),
      dropdownConfigService.loadCustomFields(),
    ]);
    if (!mounted) return;
    if (dropdownConfigService.lastLoadFailed) {
      _snack('Could not load the admin-configured options — showing built-in defaults. Reopen the form to retry.', 'warning');
    }
    final cfg = results[0] as Map<String, List<String>>;
    final fields = results[1] as List<CustomField>;
    setState(() {
      _cylinderSizeOptions    = cfg['cylinderSize']   ?? const [];
      _transmissionOptions    = cfg['transmission']   ?? const [];
      _fuelTypeOptions        = cfg['fuelType']       ?? const [];
      _driveTrainOptions      = cfg['driveTrain']     ?? const [];
      _specsOptions           = cfg['specs']          ?? const [];
      _bodyTypeOptions        = cfg['bodyType']       ?? const [];
      _seatsOptions           = cfg['seats']          ?? const [];
      _interiorColorOptions   = cfg['interiorColor']  ?? const [];
      _exteriorColorOptions   = cfg['exteriorColor']  ?? const [];
      _upholsteryOptions      = cfg['upholstery']     ?? const [];
      _numberOfKeysOptions    = cfg['numberOfKeys']   ?? const [];
      _doorsOptions           = cfg['doors']          ?? const [];
      _wheelSizeOptions       = cfg['wheelSize']      ?? const [];
      _wheelTypeOptions       = cfg['wheelType']      ?? const [];
      _servicedWithOptions    = cfg['servicedWith']   ?? const [];
      _ownershipTypeOptions            = cfg['ownershipType']             ?? DropdownConfigService.defaults['ownershipType'] ?? const [];
      _serviceHistoryOptions           = cfg['serviceHistory']            ?? DropdownConfigService.defaults['serviceHistory'] ?? const [];
      _warrantyAvailableOptions        = cfg['warrantyAvailable']         ?? DropdownConfigService.defaults['warrantyAvailable'] ?? const [];
      _hadAccidentsOptions             = cfg['hadAccidents']              ?? DropdownConfigService.defaults['hadAccidents'] ?? const [];
      _modificationDoneInteriorOptions = cfg['modificationDoneInterior']  ?? DropdownConfigService.defaults['modificationDoneInterior'] ?? const [];
      _modificationDoneExteriorOptions = cfg['modificationDoneExterior']  ?? DropdownConfigService.defaults['modificationDoneExterior'] ?? const [];
      _customFields = fields;
      for (final f in fields) {
        if (f.type == 'text') {
          _customTextCtrls.putIfAbsent(f.id, () => TextEditingController());
        } else {
          _customFieldValues.putIfAbsent(f.id, () => '');
          _customTextCtrls.putIfAbsent('${f.id}_other', () => TextEditingController());
        }
      }
      // Build active map from whatever the API returned — no hardcoded key list.
      // A field absent from cfg is treated as removed and won't appear in the form.
      _fieldActive = {
        for (final k in cfg.keys) k: dropdownConfigService.isActive(k),
      };
      _fieldActiveLoaded = true;

      // Most common values preselected; a saved draft's values win.
      _setDefault(specsCtrl, _specsOptions, 'GCC');
      _setDefault(fuelTypeCtrl, _fuelTypeOptions, 'Petrol');
      _setDefault(transmissionCtrl, _transmissionOptions, 'Automatic');
    });
  }

  /// Fills an empty [ctrl] with [value], if the admin still offers that option.
  void _setDefault(TextEditingController ctrl, List<String> options, String value) {
    if (ctrl.text.trim().isNotEmpty) return;
    for (final o in options) {
      if (o.trim().toLowerCase() == value.toLowerCase()) {
        ctrl.text = o;
        return;
      }
    }
  }

  static const String _kNotApplicable = 'Not Applicable';

  bool get _noServiceHistory {
    final v = (serviceHistory ?? '').trim().toLowerCase();
    return v == 'not available' || v == 'no';
  }

  bool get _noWarranty {
    final v = (warrantyAvailable ?? '').trim().toLowerCase();
    return v == 'no' || v == 'not available';
  }

  /// Keeps the fields that depend on Service History / Warranty Available in
  /// step: "Not Applicable" when there is none, cleared again when there is.
  void _syncServiceWarrantyFields() {
    void sync(TextEditingController ctrl, bool notApplicable) {
      if (notApplicable) {
        ctrl.text = _kNotApplicable;
      } else if (ctrl.text == _kNotApplicable) {
        ctrl.clear();
      }
    }

    sync(servicedWithCtrl, _noServiceHistory);
    sync(lastServiceDateCtrl, _noServiceHistory);
    sync(warrantyEndsInCtrl, _noWarranty);
  }

  /// Loads the live, admin-configurable grading scale. If this fails (or
  /// hasn't returned yet), [_gradeOptions]/[_gradeToRating] fall back to the
  /// legacy hardcoded scale — leaving [_ratingScale] null is enough.
  Future<void> _loadRatingScale() async {
    try {
      final scale = await ratingScaleService.loadRatingScale();
      if (!mounted) return;
      setState(() {
        _ratingScale = scale;
      });
    } catch (_) {
      // Leave _ratingScale null — callers fall back to RatingScale.fallbackTiers.
    }
  }

  /// Returns the true value for a controller: if the user picked 'Other' it
  /// returns the text from the matching `_otherCtrls` entry instead.
  /// The vehicle details the inspector entered, in Vehicle Specs row shape,
  /// sent when make/model came from "OTHER" so the backend can create a
  /// PENDING Vehicle Specs entry for the admin to review, edit and approve.
  /// The car isn't fully in the catalog: make/model typed via "OTHER", or a
  /// catalog car whose Variant or Engine was set to "Other". The details are
  /// then sent so the backend adds a PENDING Vehicle Specs entry for review.
  bool get _isMissingFromCatalog =>
      _makeIsOther || _modelIsOther || gradeVariantCtrl.text.trim() == 'Other' || _engineIsOther;

  Map<String, dynamic> _buildVehicleSpecSuggestion() {
    final capacity = engineCapacityCtrl.text.trim();
    final otherEngine = _engineIsOther ? (_otherCtrls['engine']?.text.trim() ?? '') : '';
    // Engine Capacity is usually "5200 CC" (from Engine_CC) — keep the number.
    final cc = RegExp(r'(\d{3,5})\s*CC', caseSensitive: false).firstMatch(capacity);
    final drive = _resolveCtrl(driveTrainCtrl, 'driveTrain');
    return {
      'make': makeCtrl.text.trim(),
      'model': modelCtrl.text.trim(),
      'variant': _resolveCtrl(gradeVariantCtrl, 'gradeVariant'),
      'engineDisplay': otherEngine.isNotEmpty ? otherEngine : (_manualEngine ?? capacity),
      if (cc != null) 'engineCc': int.parse(cc.group(1)!),
      'cylinders': int.tryParse(_resolveCtrl(cylinderSizeCtrl, 'cylinderSize')),
      'fuelType': _resolveCtrl(fuelTypeCtrl, 'fuelType'),
      'driveTypes': drive.isEmpty ? <String>[] : [drive],
      'bodyType': _resolveCtrl(bodyTypeCtrl, 'bodyType'),
      // No 'specs': the catalog column is brand origin, which the inspector
      // doesn't enter — the admin fills it in when reviewing.
      'source': 'inspection',
      'inspectionRequestId': widget.requestId,
    };
  }

  /// Like [_resolveCtrl] for fields stored as a plain String? (e.g. Service
  /// History): "Other" becomes the text typed in its Other box.
  String? _resolveValue(String? value, String key) {
    if ((value ?? '').trim() == 'Other') return _otherCtrls[key]?.text.trim() ?? '';
    return value;
  }

  String _resolveCtrl(TextEditingController ctrl, String key) {
    if (ctrl.text.trim() == 'Other') {
      return _otherCtrls[key]?.text.trim() ?? '';
    }
    return ctrl.text.trim();
  }

  /// A `_dropField` that automatically appends 'Other' and, when selected,
  /// reveals an inline text field backed by [otherCtrl].
  Widget _dropWithOther({
    required String label,
    required String? value,
    required List<String> options,
    required void Function(String?) onChanged,
    required TextEditingController otherCtrl,
    String? hint,
    IconData? icon,
    String? Function(String?)? validator,
  }) {
    final opts = options.contains('Other') ? options : [...options, 'Other'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _dropField(
          label: label,
          value: value,
          options: opts,
          onChanged: onChanged,
          hint: hint,
          icon: icon,
          validator: validator,
        ),
        if (value == 'Other') ...[
          const SizedBox(height: 12),
          TextFormField(
            controller: otherCtrl,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            decoration: _dec(
              label: 'Other $label',
              hint: 'Enter $label',
              icon: Icons.edit_outlined,
            ),
            validator: (v) =>
                (v == null || v.trim().isEmpty) ? 'Please specify $label' : null,
          ),
        ],
      ],
    );
  }

  // ── Custom field helpers ──────────────────────────────────────────────────

  String _resolveCustomField(CustomField field) {
    if (field.type == 'text') return _customTextCtrls[field.id]?.text.trim() ?? '';
    final val = _customFieldValues[field.id] ?? '';
    if (val == 'Other') return _customTextCtrls['${field.id}_other']?.text.trim() ?? '';
    return val;
  }

  Widget _buildCustomFieldWidget(CustomField field) {
    if (field.type == 'text') {
      final ctrl = _customTextCtrls.putIfAbsent(field.id, () => TextEditingController());
      return TextFormField(
        controller: ctrl,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        decoration: _dec(label: field.label, hint: 'Enter ${field.label}', icon: Icons.edit_outlined),
        validator: field.required
            ? (v) => (v == null || v.trim().isEmpty) ? '${field.label} is required' : null
            : null,
      );
    }
    // dropdown type
    final opts = [...field.options, 'Other'];
    final rawVal = _customFieldValues[field.id] ?? '';
    final safeVal = opts.contains(rawVal) ? rawVal : null;
    final otherCtrl = _customTextCtrls.putIfAbsent('${field.id}_other', () => TextEditingController());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          isExpanded: true,
          value: safeVal,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          items: opts.map((x) => DropdownMenuItem(value: x, child: Text(x))).toList(),
          onChanged: (v) => setState(() => _customFieldValues[field.id] = v ?? ''),
          decoration: _dec(label: field.label, hint: 'Select ${field.label}', icon: Icons.list_outlined),
          validator: field.required ? (v) => v == null ? '${field.label} is required' : null : null,
        ),
        if (safeVal == 'Other') ...[
          const SizedBox(height: 12),
          TextFormField(
            controller: otherCtrl,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            decoration: _dec(label: 'Other ${field.label}', hint: 'Enter ${field.label}', icon: Icons.edit_outlined),
            validator: (v) => (v == null || v.trim().isEmpty) ? 'Please specify ${field.label}' : null,
          ),
        ],
      ],
    );
  }

  List<Widget> _customFieldsForSection(String section) {
    final widgets = <Widget>[];
    for (final f in _customFields.where((f) => f.section == section)) {
      widgets.add(const SizedBox(height: 12));
      widgets.add(_buildCustomFieldWidget(f));
    }
    return widgets;
  }

  void _restoreCustomField(CustomField f, Map<String, dynamic> d) {
    final val = (d[f.payloadKey] ?? '').toString().trim();
    if (val.isEmpty) return;
    if (f.type == 'text') {
      _customTextCtrls[f.id]?.text = val;
    } else {
      if (f.options.contains(val)) {
        _customFieldValues[f.id] = val;
      } else {
        _customFieldValues[f.id] = 'Other';
        _customTextCtrls['${f.id}_other']?.text = val;
      }
    }
  }

  // ── Chassis photo helpers ─────────────────────────────────────────────────

  Future<void> _pickChassisPhoto() async {
    if (_chassisUploading) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Capture Photo'),
              onTap: () { Navigator.pop(ctx); _uploadChassisFromCamera(); },
            ),
            ListTile(
              leading: const Icon(Icons.upload_file_outlined),
              title: const Text('Upload from Files'),
              onTap: () { Navigator.pop(ctx); _uploadChassisFromFiles(); },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _uploadChassisFromCamera() async {
    if (!mounted) return;
    setState(() => _chassisUploading = true);
    try {
      final cap = await capturePhotoBytesViaPopup(context);
      if (cap == null || !mounted) return;
      final url = await inspectionRequestsService.uploadInspectionMedia(
        inspectionRequestId: widget.requestId,
        typeName: 'vehicle_details',
        bytes: cap.bytes,
        fileName: cap.fileName,
        contentType: cap.contentType,
        mediaType: 'photos',
      );
      if (!mounted) return;
      setState(() => _chassisNoPhotoUrl = url);
    } catch (e) {
      if (mounted) _snack('Chassis photo upload failed: $e', 'error');
    } finally {
      if (mounted) setState(() => _chassisUploading = false);
    }
  }

  Future<void> _uploadChassisFromFiles() async {
    if (!mounted) return;
    final input = html.FileUploadInputElement()..accept = 'image/*';
    final completer = Completer<html.File?>();
    input.onChange.listen((_) =>
        completer.complete(input.files?.isNotEmpty == true ? input.files!.first : null));
    input.click();
    final file = await completer.future;
    if (file == null || !mounted) return;

    setState(() => _chassisUploading = true);
    try {
      final bytesCompleter = Completer<Uint8List>();
      final reader = html.FileReader();
      reader.onLoad.listen((_) {
        final r = reader.result;
        if (r is ByteBuffer) bytesCompleter.complete(Uint8List.view(r));
        else if (r is Uint8List) bytesCompleter.complete(r);
        else bytesCompleter.completeError(Exception('Unexpected result type'));
      });
      reader.onError.listen((_) =>
          bytesCompleter.completeError(reader.error ?? Exception('Read failed')));
      reader.readAsArrayBuffer(file);
      final rawBytes = await bytesCompleter.future;

      // Resize/compress client-side before upload (chassis photo is always
      // an image). Falls back to the original bytes unchanged if
      // compression fails or isn't needed.
      final bytes = await compressImageBytesForUpload(rawBytes);
      var fileName = file.name;
      var contentType = normalizeContentType(file.type);
      if (!identical(bytes, rawBytes)) {
        // Bytes were actually re-encoded to JPEG — keep filename/contentType consistent.
        contentType = 'image/jpeg';
        fileName = withJpegFileName(fileName);
      }

      if (!mounted) return;
      final url = await inspectionRequestsService.uploadInspectionMedia(
        inspectionRequestId: widget.requestId,
        typeName: 'vehicle_details',
        bytes: bytes,
        fileName: fileName,
        contentType: contentType,
        mediaType: 'photos',
      );
      if (!mounted) return;
      setState(() => _chassisNoPhotoUrl = url);
    } catch (e) {
      if (mounted) _snack('Chassis photo upload failed: $e', 'error');
    } finally {
      if (mounted) setState(() => _chassisUploading = false);
    }
  }

  void _scrollToTop() {
    if (!_scrollCtrl.hasClients) return;
    _scrollCtrl.animateTo(
      0,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  // =========================================================
  // ✅ BOOTSTRAP: Fetch draft + apply + then startInspection
  // =========================================================
  Future<void> _bootstrapStartInspection() async {
    if (_startingInspection || _inspectionStarted) return;

    setState(() {
      _startingInspection = true;
      _startError = null;
    });

    try {
      // 1) GET existing progress using requestId
      await _fetchSectionProgress();
      _applyProgressIfReady(); // will apply only if template already loaded

      if (widget.editMode && _progressSnapshot == null) {
        _snack('Your submitted answers could not be loaded. Please check each section before resubmitting.', 'warning');
      }

      // 2) Call startInspection (keep it; backend might need it). Not when
      // editing a submitted report: that could move it out of the approval queue.
      if (!widget.editMode) {
        await inspectionRequestsService.startInspection(widget.requestId);
      }

      if (!mounted) return;
      setState(() => _inspectionStarted = true);

      // apply again (in case templates loaded after fetch)
      _applyProgressIfReady();
    } catch (e) {
      if (!mounted) return;
      setState(() => _startError = e.toString());
      // _snack('Failed to start inspection: $e', 'error');
    } finally {
      if (mounted) setState(() => _startingInspection = false);
    }
  }

  // ============================
  // DRAFT PROGRESS API (REQUEST-ID BASED)
  // ============================
  Future<void> _fetchSectionProgress() async {
    if (_progressFetched) return;
    _progressFetched = true;

    final id = _progressId.trim();
    if (id.isEmpty) return;

    try {
      final res = await inspectionRequestsService.getInspectionSectionProgress(id);

      // expected:
      // { data: { progress: { currentSectionIndex, sections:[...] } } }
      final data = (res['data'] is Map) ? res['data'] as Map : null;
      final progress = (data?['progress'] is Map) ? data!['progress'] as Map : null;

      if (progress != null) {
        _progressSnapshot = Map<String, dynamic>.from(progress);
      }
    } catch (e) {
      // If no draft exists backend might throw 404; keep non-blocking
      _snack('Draft not found / could not load: $e', 'warning');
    }
  }

  void _applyProgressIfReady() {
    if (_progressApplied) return;
    if (_selectedTemplate == null) return;
    if (_progressSnapshot == null) return;

    _progressApplied = true;

    final selected = _selectedTemplate!;
    final total = _totalSections(selected);
    final progress = _progressSnapshot!;

    final idxRaw = progress['currentSectionIndex'];
    final idx = int.tryParse(idxRaw?.toString() ?? '');
    if (idx != null) {
      _section = idx.clamp(0, total - 1);
    }

    final sections = progress['sections'];
    if (sections is List) {
      for (final s in sections) {
        if (s is! Map) continue;
        final sectionKey = (s['sectionKey'] ?? '').toString().trim();
        final sectionData = s['sectionData'];
        if (sectionKey.isEmpty) continue;
        _applySectionData(selected, sectionKey, sectionData);
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _syncMakeModelUIFromControllers();
      if (mounted) setState(() {});
    });

    setState(() {});
  }

  // ============================
  // APPLY SECTION DATA (RESTORE)
  // ============================
  void _applySectionData(ChecklistTemplate selected, String sectionKey, dynamic sectionData) {
    // ✅ Restore damages
    if (sectionKey == 'damaged_coordinates') {
      List<dynamic>? list;

      if (sectionData is Map) {
        final m = Map<String, dynamic>.from(sectionData);
        final d = m['data'];
        if (d is List) list = d;
      } else if (sectionData is List) {
        list = sectionData;
      }

      if (list != null) {
        _damagedCoordinates = list
            .whereType<Map>()
            .map((x) => DamageCoordinate.fromJson(Map<String, dynamic>.from(x)))
            .toList();
      }
      return;
    }

    if (sectionData is! Map) return;
    final d = Map<String, dynamic>.from(sectionData);

    switch (sectionKey) {
      case 'vehicle_details':
        makeCtrl.text = (d['make'] ?? makeCtrl.text).toString().trim();
        modelCtrl.text = (d['model'] ?? modelCtrl.text).toString().trim();
        gradeVariantCtrl.text = (d['gradeVariant'] ?? gradeVariantCtrl.text).toString().trim();
        _otherCtrls['gradeVariant']?.text = (d['gradeVariantOther'] ?? '').toString().trim();
        engineCapacityCtrl.text = (d['engineCapacity'] ?? engineCapacityCtrl.text).toString().trim();
        modelYearCtrl.text = (d['modelYear'] ?? modelYearCtrl.text).toString().trim();
        _otherCtrls['modelYear']?.text = (d['modelYearOther'] ?? '').toString().trim();
        cylinderSizeCtrl.text = (d['cylinderSize'] ?? cylinderSizeCtrl.text).toString().trim();
        _otherCtrls['cylinderSize']?.text = (d['cylinderSizeOther'] ?? '').toString().trim();
        transmissionCtrl.text = (d['transmission'] ?? transmissionCtrl.text).toString().trim();
        _otherCtrls['transmission']?.text = (d['transmissionOther'] ?? '').toString().trim();
        fuelTypeCtrl.text = (d['fuelType'] ?? fuelTypeCtrl.text).toString().trim();
        _otherCtrls['fuelType']?.text = (d['fuelTypeOther'] ?? '').toString().trim();
        driveTrainCtrl.text = (d['driveTrain'] ?? driveTrainCtrl.text).toString().trim();
        _otherCtrls['driveTrain']?.text = (d['driveTrainOther'] ?? '').toString().trim();
        bodyTypeCtrl.text = (d['bodyType'] ?? bodyTypeCtrl.text).toString().trim();
        _otherCtrls['bodyType']?.text = (d['bodyTypeOther'] ?? '').toString().trim();
        specsCtrl.text = (d['specs'] ?? specsCtrl.text).toString().trim();
        // Migrate old 'US SPECS' to renamed 'AMERICAN'
        if (specsCtrl.text == 'US SPECS') specsCtrl.text = 'AMERICAN';
        specsOtherCtrl.text = (d['specsOther'] ?? specsOtherCtrl.text).toString().trim();
        _specsIsOther = specsCtrl.text == 'OTHER';
        odometerCtrl.text = (d['odometerReading'] ?? odometerCtrl.text).toString().trim();
        registrationNoCtrl.text = (d['registrationNo'] ?? registrationNoCtrl.text).toString().trim();
        emiratesRegAtCtrl.text = (d['emiratesRegAt'] ?? emiratesRegAtCtrl.text).toString().trim();
        _otherCtrls['emiratesRegAt']?.text = (d['emiratesRegAtOther'] ?? '').toString().trim();

        final rawChassis = (d['chassisNo'] ?? '').toString().trim();
        final rawChassisPhoto = (d['chassisPhotoUrl'] ?? '').toString().trim();
        if (_isHttpUrl(rawChassisPhoto)) {
          // new format: chassisNo = text, chassisPhotoUrl = URL
          chassisNoCtrl.text = rawChassis;
          _chassisNoPhotoUrl = rawChassisPhoto;
        } else if (_isHttpUrl(rawChassis)) {
          // backward compat: old records stored URL directly in chassisNo
          chassisNoCtrl.text = '';
          _chassisNoPhotoUrl = rawChassis;
        } else {
          chassisNoCtrl.text = rawChassis;
          _chassisNoPhotoUrl = null;
        }

        ownershipTypeCtrl.text = (d['ownershipType'] ?? ownershipTypeCtrl.text).toString().trim();
        _otherCtrls['ownershipType']?.text = (d['ownershipTypeOther'] ?? '').toString().trim();
        for (final f in _customFields.where((f) => f.section == 'vehicle_details')) {
          _restoreCustomField(f, d);
        }
        break;

      case 'service_warranty_overview':
        serviceHistory = (d['serviceHistory'] ?? serviceHistory)?.toString();
        _otherCtrls['serviceHistory']?.text = (d['serviceHistoryOther'] ?? '').toString().trim();
        servicedWithCtrl.text = (d['servicedWith'] ?? servicedWithCtrl.text).toString().trim();
        _otherCtrls['servicedWith']?.text = (d['servicedWithOther'] ?? '').toString().trim();
        lastServiceDateCtrl.text = (d['lastServiceDate'] ?? lastServiceDateCtrl.text).toString().trim();
        warrantyAvailable = (d['warrantyAvailable'] ?? warrantyAvailable)?.toString();
        _otherCtrls['warrantyAvailable']?.text = (d['warrantyAvailableOther'] ?? '').toString().trim();
        warrantyEndsInCtrl.text = (d['warrantyEndsIn'] ?? warrantyEndsInCtrl.text).toString().trim();
        _syncServiceWarrantyFields();
        hadAccidents = (d['hadAccidents'] ?? hadAccidents)?.toString();
        _otherCtrls['hadAccidents']?.text = (d['hadAccidentsOther'] ?? '').toString().trim();
        for (final f in _customFields.where((f) => f.section == 'service_warranty')) {
          _restoreCustomField(f, d);
        }
        break;

      case 'interior_details':
        seatsCtrl.text = (d['seats'] ?? seatsCtrl.text).toString().trim();
        _otherCtrls['seats']?.text = (d['seatsOther'] ?? '').toString().trim();
        interiorColorCtrl.text = (d['interiorColor'] ?? interiorColorCtrl.text).toString().trim();
        _otherCtrls['interiorColor']?.text = (d['interiorColorOther'] ?? '').toString().trim();
        upholsteryCtrl.text = (d['upholstery'] ?? upholsteryCtrl.text).toString().trim();
        _otherCtrls['upholstery']?.text = (d['upholsteryOther'] ?? '').toString().trim();
        numberOfKeysCtrl.text = (d['numberOfKeys'] ?? numberOfKeysCtrl.text).toString().trim();
        _otherCtrls['numberOfKeys']?.text = (d['numberOfKeysOther'] ?? '').toString().trim();
        interiorModificationDone = (d['modificationDone'] ?? interiorModificationDone)?.toString();
        _otherCtrls['modificationDoneInterior']?.text = (d['modificationDoneOther'] ?? '').toString().trim();
        for (final f in _customFields.where((f) => f.section == 'interior_details')) {
          _restoreCustomField(f, d);
        }
        break;

      case 'exterior_details':
        exteriorColorCtrl.text = (d['exteriorColor'] ?? exteriorColorCtrl.text).toString().trim();
        _otherCtrls['exteriorColor']?.text = (d['exteriorColorOther'] ?? '').toString().trim();
        doorsCtrl.text = (d['doors'] ?? doorsCtrl.text).toString().trim();
        _otherCtrls['doors']?.text = (d['doorsOther'] ?? '').toString().trim();
        wheelSizeCtrl.text = (d['wheelSize'] ?? wheelSizeCtrl.text).toString().trim();
        // Migrate wheel size stored without inch symbol (backend may strip '"')
        if (wheelSizeCtrl.text.isNotEmpty && !wheelSizeCtrl.text.endsWith('"') && wheelSizeCtrl.text != 'Other') {
          final candidate = '${wheelSizeCtrl.text}"';
          if (_wheelSizeOptions.contains(candidate)) wheelSizeCtrl.text = candidate;
        }
        wheelSizeOtherCtrl.text = (d['wheelSizeOther'] ?? wheelSizeOtherCtrl.text).toString().trim();
        _wheelSizeIsOther = wheelSizeCtrl.text == 'Other';
        _wheelType = (d['wheelType'] ?? _wheelType)?.toString();
        wheelTypeOtherCtrl.text = (d['wheelTypeOther'] ?? wheelTypeOtherCtrl.text).toString().trim();
        exteriorModificationDone = (d['modificationDone'] ?? exteriorModificationDone)?.toString();
        _otherCtrls['modificationDoneExterior']?.text = (d['modificationDoneOther'] ?? '').toString().trim();
        for (final f in _customFields.where((f) => f.section == 'exterior_details')) {
          _restoreCustomField(f, d);
        }
        break;

      default:
        // checklist sections
        final ti = _findTypeIndexByKey(selected, sectionKey, d);
        if (ti == null) return;

        final gradeMap = d['grade'];
        if (gradeMap is Map) {
          for (final e in gradeMap.entries) {
            final ii = int.tryParse(e.key.toString());
            if (ii == null) continue;
            final k = '$ti:$ii';
            if (_grade.containsKey(k)) _grade[k] = e.value?.toString();
          }
        }

        final remMap = d['remarks'];
        if (remMap is Map) {
          for (final e in remMap.entries) {
            final ii = int.tryParse(e.key.toString());
            if (ii == null) continue;
            final k = '$ti:$ii';
            if (_remarks.containsKey(k)) _remarks[k]!.text = e.value?.toString() ?? '';
          }
        }

        final phMap = d['itemPhotos'];
        if (phMap is Map) {
          for (final e in phMap.entries) {
            final ii = int.tryParse(e.key.toString());
            if (ii == null) continue;
            final k = '$ti:$ii';
            if (_itemPhotos.containsKey(k) && e.value is List) {
              _itemPhotos[k] = (e.value as List).map((x) => x.toString()).toList();
            }
          }
        }

        final oRem = d['overallRemarks'];
        if (oRem != null && _overallRemarks.containsKey(ti)) {
          _overallRemarks[ti]!.text = oRem.toString();
        }

        final oPhotos = d['overallPhotos'];
        if (oPhotos is List) {
          _overallPhotos[ti] = oPhotos.map((x) => x.toString()).toList();
        }

        final oVideos = d['overallVideos'];
        if (oVideos is List) {
          _overallVideos[ti] = oVideos.map((x) => x.toString()).toList();
        }
        break;
    }
  }

  int? _findTypeIndexByKey(ChecklistTemplate selected, String sectionKey, Map<String, dynamic> sectionData) {
    final raw = sectionData['typeIndex'];
    final ti = int.tryParse(raw?.toString() ?? '');
    if (ti != null && ti >= 0 && ti < selected.types.length) return ti;

    for (var i = 0; i < selected.types.length; i++) {
      if (_normalizeKey(selected.types[i].typeName) == sectionKey) return i;
    }
    return null;
  }

  // ============================
  // TEMPLATES
  // ============================
  Future<List<ChecklistTemplate>> _loadTemplates() async {
    final raw = await checklistTemplatesService.listActiveTemplates();
    final templates = raw.map((x) => ChecklistTemplate.fromJson(x)).toList();

    if (templates.isNotEmpty) {
      _selectedTemplate = templates.first;
      _primeChecklistControllers();
    }

    // If draft already fetched, apply now
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _applyProgressIfReady();
    });

    return templates;
  }

  void _primeChecklistControllers() {
    final oldItemRemarkControllers = _remarks.values.toList();
    final oldOverallControllers = _overallRemarks.values.toList();

    _remarks.clear();
    _overallRemarks.clear();
    _grade.clear();
    _itemPhotos.clear();
    _overallPhotos.clear();
    _overallVideos.clear();

    final t = _selectedTemplate;
    if (t == null) return;

    for (var ti = 0; ti < t.types.length; ti++) {
      final type = t.types[ti];

      if (type.allowOverallRemarks) {
        _overallRemarks[ti] = TextEditingController();
      }

      _overallPhotos[ti] = [];
      _overallVideos[ti] = [];

      for (var ii = 0; ii < type.checklistItems.length; ii++) {
        final key = '$ti:$ii';
        _grade[key] = null;
        _remarks[key] = TextEditingController();
        _itemPhotos[key] = [];
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final c in oldItemRemarkControllers) {
        try {
          c.dispose();
        } catch (_) {}
      }
      for (final c in oldOverallControllers) {
        try {
          c.dispose();
        } catch (_) {}
      }
    });
  }

  // ============================
  // MAKE / MODEL API
  // ============================
  /// Makes come ONLY from the vehicle-specs catalog (admin → Vehicle Specs),
  /// which is the single source of truth for vehicle data. It is fetched
  /// fresh every time the form opens (no cache).
  Future<void> _loadMakes() async {
    setState(() {
      loadingMakes = true;
      makes = [];
      models = [];
      selectedMake = null;
      selectedModel = null;
      _makeIsOther = false;
      _modelIsOther = false;
      otherMakeCtrl.text = '';
      otherModelCtrl.text = '';
      _vehicleSpecRows = [];
      selectedVariant = null;
      selectedEngineSpec = null;
      _manualEngine = null;
      _engineIsOther = false;
    });

    try {
      final catalog = await inspectionRequestsService.fetchVehicleCatalog();
      _catalog = catalog;
      if (!catalog.complete && mounted) {
        _snack('Vehicle catalog could not be fully loaded — some makes/models may be missing. Reopen the form to retry.', 'warning');
      }

      if (!mounted) return;
      setState(() => makes = [...catalog.makes, 'OTHER']);
    } catch (e) {
      if (!mounted) return;
      _snack('Failed to load makes: $e', 'error');
      setState(() => makes = const ['OTHER']);
    } finally {
      if (mounted) setState(() => loadingMakes = false);
    }
  }

  /// Models for [makeName], from the catalog already loaded when the form
  /// opened — no extra request per make.
  Future<void> _loadModelsForMake(String makeName) async {
    setState(() {
      models = [...(_catalog?.modelsFor(makeName) ?? const <String>[]), 'OTHER'];
      selectedModel = null;
      _modelIsOther = false;
      otherModelCtrl.text = '';
      _vehicleSpecRows = [];
      selectedVariant = null;
      selectedEngineSpec = null;
      _manualEngine = null;
      _engineIsOther = false;
      loadingModels = false;
    });
  }

  // ============================
  // ✅ VEHICLE-SPECS CATALOG (Variant → Engine cascade)
  // Rows are filtered from the full catalog fetched when the form opened
  // (_catalog); GET /admin/vehicle-specs?make=..&model=.. is only a fallback
  // when that catalog is unavailable (it swallows failures and returns []).
  // _loadingVehicleSpecs always resolves in a finally so the form can never
  // get stuck.
  // ============================
  Future<void> _loadVehicleSpecsForMakeModel(String make, String model) async {
    if (make.trim().isEmpty || model.trim().isEmpty) return;

    setState(() {
      _loadingVehicleSpecs = true;
      _vehicleSpecRows = [];
      selectedVariant = null;
      selectedEngineSpec = null;
      _manualEngine = null;
      _engineIsOther = false;
    });

    try {
      // Rows come from the full catalog loaded when the form opened; only
      // if that catalog is unavailable fall back to the filtered API call.
      final catalog = _catalog;
      final rows = (catalog != null && catalog.rows.isNotEmpty)
          ? catalog.specsFor(make, model)
          : await inspectionRequestsService.getVehicleSpecs(make: make, model: model);
      if (!mounted) return;
      setState(() {
        _vehicleSpecRows = rows;
        // Draft restore: re-select the saved variant in the dropdown (no
        // auto-fill, so other restored values stay as saved).
        final saved = gradeVariantCtrl.text.trim().toUpperCase();
        if (selectedVariant == null && saved == 'OTHER') {
          selectedVariant = 'Other'; // typed variant restored into its Other box
        } else if (selectedVariant == null && saved.isNotEmpty) {
          for (final v in _variantOptions) {
            if (v.toUpperCase() == saved) {
              selectedVariant = v;
              break;
            }
          }
        }
      });
    } catch (_) {
      // Should not happen (service already catches), but never let a catalog
      // lookup failure block or crash the rest of the wizard.
      if (mounted) setState(() => _vehicleSpecRows = []);
    } finally {
      if (mounted) setState(() => _loadingVehicleSpecs = false);
    }
  }

  /// Unique, non-empty 'variant' values across the current catalog rows.
  List<String> get _variantOptions =>
      _uniqueSorted(_vehicleSpecRows.map((r) => (r['variant'] ?? '').toString()));

  static String _up(dynamic v) => (v ?? '').toString().trim().toUpperCase();

  /// Unique non-empty values, compared case-insensitively (first spelling
  /// wins), sorted. Catalog data mixes "Spyder"/"SPYDER" and repeats the same
  /// engine across sub-variants — duplicates would break the dropdowns.
  static List<String> _uniqueSorted(Iterable<String> values) {
    final byKey = <String, String>{};
    for (final v in values) {
      final t = v.trim();
      if (t.isNotEmpty) byKey.putIfAbsent(t.toUpperCase(), () => t);
    }
    // Numbers (e.g. cylinders) sort numerically: 3, 4, 6, 8, 10, 12.
    return byKey.values.toList()
      ..sort((a, b) {
        final na = num.tryParse(a), nb = num.tryParse(b);
        if (na != null && nb != null) return na.compareTo(nb);
        return a.toUpperCase().compareTo(b.toUpperCase());
      });
  }

  /// Catalog rows (= engine options) matching the currently selected variant.
  List<Map<String, dynamic>> get _engineRowsForSelectedVariant {
    if (selectedVariant == null) return const [];
    final v = _up(selectedVariant);
    return _vehicleSpecRows.where((r) => _up(r['variant']) == v).toList();
  }

  /// Unique engine choices for the selected variant.
  List<String> get _engineOptions => _uniqueSorted(_engineRowsForSelectedVariant.map(_engineDisplayOf));

  /// The Engine dropdown's value, spelled exactly as in [_engineOptions].
  String? get _selectedEngineOption {
    final sel = selectedEngineSpec;
    if (sel == null) return null;
    final key = _up(_engineDisplayOf(sel));
    for (final o in _engineDropdownOptions) {
      if (o.toUpperCase() == key) return o;
    }
    return null;
  }

  /// Rows the always-visible Engine dropdown draws from:
  ///  - "OTHER" make/model → the make's rows, or the whole catalog;
  ///  - catalog car with a catalog variant → that variant's rows;
  ///  - catalog car, no variant yet (or variant "Other") → the model's rows.
  List<Map<String, dynamic>> get _engineSourceRows {
    if (_isManualVehicle) return _optionSourceRows;
    final ofVariant = _engineRowsForSelectedVariant;
    return ofVariant.isNotEmpty ? ofVariant : _vehicleSpecRows;
  }

  List<String> get _engineDropdownOptions => _uniqueSorted(_engineSourceRows.map(_engineDisplayOf));

  /// Engine picked for an "OTHER" car (no catalog row to auto-fill from).
  String? _manualEngine;

  /// Engine Capacity text for a catalog row: Engine_CC ("5200 CC"), else
  /// Engine_Display; same uppercase / 12-char rules as the typed field.
  String _capacityFromRow(Map<String, dynamic> row) {
    final cc = (row['engineCc'] ?? '').toString().trim();
    final capacity = (cc.isNotEmpty && cc != '0') ? '$cc CC' : _engineDisplayOf(row).toUpperCase();
    return capacity.length > 12 ? capacity.substring(0, 12).trim() : capacity;
  }

  void _onEngineDropdownChanged(String? v) {
    if (v == null) return;
    if (v == 'Other') {
      setState(() {
        _engineIsOther = true;
        _manualEngine = null;
        selectedEngineSpec = null;
      });
      return;
    }
    if (_isManualVehicle) {
      // Rows belong to other cars, so only Engine Capacity is filled (from a
      // catalog row with this engine) — nothing else is auto-filled.
      final row = _engineSourceRows.firstWhere(
        (r) => _up(_engineDisplayOf(r)) == _up(v),
        orElse: () => const <String, dynamic>{},
      );
      setState(() {
        _engineIsOther = false;
        _manualEngine = v;
        if (row.isNotEmpty) {
          final capacity = _capacityFromRow(row);
          if (capacity.isNotEmpty) engineCapacityCtrl.text = capacity;
        }
      });
      return;
    }
    setState(() => _engineIsOther = false);
    _onEngineSelected(v);
  }

  /// Every catalog row consistent with what's picked so far:
  /// make + model → narrowed by variant → narrowed by engine.
  List<Map<String, dynamic>> get _applicableSpecRows {
    var rows = _vehicleSpecRows;
    if (selectedVariant != null) rows = _engineRowsForSelectedVariant;
    final sel = selectedEngineSpec;
    if (sel != null) {
      final eng = _up(_engineDisplayOf(sel));
      rows = rows.where((r) => _up(_engineDisplayOf(r)) == eng).toList();
    }
    return rows;
  }

  /// driveTypes may arrive as a list (["FWD","AWD"]) or as one string
  /// ("FWD/RWD/AWD", as in the import sheet) — accept both.
  static List<String> _driveTypesOf(Map<String, dynamic> row) {
    final raw = row['driveTypes'] ?? row['driveType'];
    final parts = raw is List ? raw : [raw];
    return [
      for (final p in parts)
        ...(p ?? '').toString().split(RegExp(r'[/,|]')).map((s) => s.trim().toUpperCase()).where((s) => s.isNotEmpty),
    ];
  }

  /// All drive trains applicable to the current selection, or null when the
  /// catalog has none (→ the admin-configured list is used).
  List<String>? get _catalogDriveTrainOptions {
    final list = _uniqueSorted(_optionSourceRows.expand(_driveTypesOf));
    return list.isEmpty ? null : list;
  }

  /// Make and/or model typed via "OTHER" — no catalog row matches the car.
  bool get _isManualVehicle => _makeIsOther || _modelIsOther;

  /// Catalog rows the dropdown options come from. Normally the rows matching
  /// the selection (make/model → variant → engine). For an "OTHER" car there
  /// are none, so offer every unique value instead: from the selected make's
  /// rows when only the model is "OTHER", else from the whole catalog.
  List<Map<String, dynamic>> get _optionSourceRows {
    if (!_isManualVehicle) return _applicableSpecRows;
    final all = _catalog?.rows ?? const <Map<String, dynamic>>[];
    final make = _up(selectedMake);
    if (!_makeIsOther && make.isNotEmpty) {
      final ofMake = all.where((r) => _up(r['make']) == make).toList();
      if (ofMake.isNotEmpty) return ofMake;
    }
    return all;
  }

  /// Variant choices for an "OTHER" car (see [_optionSourceRows]).
  List<String> get _manualVariantOptions =>
      _uniqueSorted(_optionSourceRows.map((r) => (r['variant'] ?? '').toString()));

  /// ONE RULE for every catalog-backed dropdown (Grade / Variant, Cylinder
  /// Size, Fuel Type, Drive Train, Body Type — not Specs, whose catalog
  /// column is brand origin, not market spec): its options are the
  /// catalog's values for the current selection when the catalog has any,
  /// otherwise the admin-configured list. Never a mix of both. For an
  /// "OTHER" make/model the "current selection" is the make's rows (or the
  /// whole catalog) — see [_optionSourceRows].
  List<String>? _catalogOptions(String column) {
    final list = _uniqueSorted(_optionSourceRows.map((r) => (r[column] ?? '').toString()));
    return list.isEmpty ? null : list;
  }

  String _engineDisplayOf(Map<String, dynamic> row) =>
      (row['engineDisplay'] ?? '').toString().trim();

  /// Adds [value] to [options] when non-empty and not already present, so a
  /// dropdown can show a catalog-derived value even if it doesn't match any
  /// of the admin-configured options (mirrors the 'OTHER' pattern used for
  /// Make/Model elsewhere in this file, without requiring a literal 'OTHER').
  List<String> _optionsWithValue(List<String> options, String value) {
    final v = value.trim();
    // Case-insensitive, so a catalog "PETROL" and an admin "Petrol" never
    // both appear (_dropField matches the value case-insensitively too).
    if (v.isEmpty || options.any((o) => o.toUpperCase() == v.toUpperCase())) return options;
    return [...options, v];
  }

  void _onVariantSelected(String? variant) {
    setState(() {
      selectedVariant = variant;
      selectedEngineSpec = null;
      _manualEngine = null;
      _engineIsOther = false;
      // The picked Variant is what gets saved (as "gradeVariant").
      gradeVariantCtrl.text = variant ?? '';
      _otherCtrls['gradeVariant']?.text = '';
    });
    if (variant == null) return;

    // Auto-select when the variant has exactly one distinct engine (several
    // rows can share one engine across sub-variants) — still shown in the
    // Engine dropdown so the inspector sees what was picked.
    if (_engineOptions.length == 1) {
      _applyEngineSpec(_engineRowsForSelectedVariant.first);
    }
  }

  void _onEngineSelected(String? engineDisplay) {
    if (engineDisplay == null) return;
    // Variant's rows when one is picked, else the model's rows.
    final row = _engineSourceRows.firstWhere(
      (r) => _up(_engineDisplayOf(r)) == _up(engineDisplay),
      orElse: () => const <String, dynamic>{},
    );
    if (row.isEmpty) return;
    _applyEngineSpec(row);
  }

  /// Auto-fills Engine Capacity / Cylinder Size / Fuel Type / Drive Train
  /// (options) / Body Type / Specs from the selected catalog row. Every one of these remains a normal
  /// editable field afterwards — this only sets an initial value via setState.
  void _applyEngineSpec(Map<String, dynamic> row) {
    setState(() {
      selectedEngineSpec = row;

      // Engine (dropdown) shows the catalog's Engine_Display ("5.2L");
      // Engine Capacity — the field saved on the report — gets Engine_CC
      // ("5200 CC"), falling back to Engine_Display when the row has no CC.
      // Same uppercase / 12-char rules the field enforces when typed.
      final capacity = _capacityFromRow(row);
      if (capacity.isNotEmpty) engineCapacityCtrl.text = capacity;

      final cylinders = row['cylinders'];
      if (cylinders != null && cylinders.toString().trim().isNotEmpty) {
        cylinderSizeCtrl.text = cylinders.toString().trim();
      }

      final fuelType = (row['fuelType'] ?? '').toString().trim();
      if (fuelType.isNotEmpty) {
        final match = _fuelTypeOptions.firstWhere(
          (o) => o.toLowerCase() == fuelType.toLowerCase(),
          orElse: () => fuelType,
        );
        fuelTypeCtrl.text = match;
      }

      // Drive Train options are derived from every catalog row that matches
      // the current selection (_catalogDriveTrainOptions). Prefill when
      // exactly one applies; otherwise keep the current value only if it's
      // still a valid option.
      final drives = _catalogDriveTrainOptions;
      if (drives != null) {
        if (drives.length == 1) {
          driveTrainCtrl.text = drives.first;
          _otherCtrls['driveTrain']?.text = '';
        } else if (!drives.contains(driveTrainCtrl.text)) {
          driveTrainCtrl.text = '';
          _otherCtrls['driveTrain']?.text = '';
        }
      }

      final bodyType = (row['bodyType'] ?? '').toString().trim();
      if (bodyType.isNotEmpty) {
        final match = _bodyTypeOptions.firstWhere(
          (o) => o.toLowerCase() == bodyType.toLowerCase(),
          orElse: () => bodyType,
        );
        bodyTypeCtrl.text = match;
      }

      // Specs is NOT auto-filled: the catalog's "specs" column holds the
      // brand origin from the CSV (e.g. JAPANESE), not the car's market spec
      // (GCC, AMERICAN…). The inspector picks it from the admin dropdown.
    });
  }

  Future<void> _syncMakeModelUIFromControllers() async {
    final make = makeCtrl.text.trim().toUpperCase();
    final model = modelCtrl.text.trim().toUpperCase();
    if (make.isEmpty) return;

    if (makes.isEmpty && !loadingMakes) {
      await _loadMakes();
    }

    // A make in the vehicle-specs catalog is "known"; anything else (e.g. a
    // customer-typed make) falls back to "OTHER" with the text kept.
    if (makes.contains(make) && make != 'OTHER') {
      selectedMake = make;
      _makeIsOther = false;
      otherMakeCtrl.text = '';

      await _loadModelsForMake(make);

      if (model.isNotEmpty && models.contains(model)) {
        selectedModel = model;
        _modelIsOther = false;
        otherModelCtrl.text = '';
      } else if (model.isNotEmpty) {
        selectedModel = 'OTHER';
        _modelIsOther = true;
        otherModelCtrl.text = model;
      }
    } else {
      selectedMake = 'OTHER';
      _makeIsOther = true;
      otherMakeCtrl.text = make;

      if (model.isNotEmpty) {
        selectedModel = 'OTHER';
        _modelIsOther = true;
        otherModelCtrl.text = model;
        models = const ['OTHER'];
      }
    }
  }

  bool _applyMakeModelToControllersNoNetwork() {
    String make = _makeIsOther ? otherMakeCtrl.text.trim().toUpperCase() : (selectedMake ?? '').trim().toUpperCase();
    String model = _modelIsOther ? otherModelCtrl.text.trim().toUpperCase() : (selectedModel ?? '').trim().toUpperCase();

    if (make.isEmpty) {
      _snack('Make is required', 'warning');
      return false;
    }
    if (model.isEmpty) {
      _snack('Model is required', 'warning');
      return false;
    }

    makeCtrl.text = make;
    modelCtrl.text = model;
    return true;
  }

  // ============================
  // WIZARD
  // ============================
  int _totalSections(ChecklistTemplate selected) => 5 + selected.types.length;

  String _sectionTitle(ChecklistTemplate selected, int index) {
    if (index == 0) return 'Vehicle Details';
    if (index == 1) return 'Service & Warranty Overview';
    if (index == 2) return 'Interior Details';
    if (index == 3) return 'Exterior Details';

    final damageIndex = 4 + selected.types.length;
    if (index == damageIndex) return 'Damaged Coordinates';

    final ti = index - 4;
    return selected.types[ti].typeName;
  }

  bool _isLastSection(ChecklistTemplate selected) => _section == _totalSections(selected) - 1;

  bool _validateCurrentSection(ChecklistTemplate selected) {
    if (_section == 0) return _vehicleFormKey.currentState?.validate() ?? false;
    if (_section == 1) return _serviceFormKey.currentState?.validate() ?? false;
    if (_section == 2) return _interiorFormKey.currentState?.validate() ?? false;
    if (_section == 3) return _exteriorFormKey.currentState?.validate() ?? false;

    final damageIndex = 4 + selected.types.length;
    if (_section == damageIndex) return true;

    final ti = _section - 4;
    return _validateChecklistTypeOnly(selected, ti);
  }

  bool _validateChecklistTypeOnly(ChecklistTemplate selected, int ti) {
    if (ti < 0 || ti >= selected.types.length) return true;
    final type = selected.types[ti];

    for (var ii = 0; ii < type.checklistItems.length; ii++) {
      final item = type.checklistItems[ii];
      if (!item.isRequired) continue;

      final key = '$ti:$ii';
      final g = _grade[key];
      if (g == null || g.trim().isEmpty) {
        _snack('Please select: ${type.typeName} → ${item.label}', 'warning');
        return false;
      }
    }
    return true;
  }

  Future<void> _next(ChecklistTemplate selected) async {
    final ok = _validateCurrentSection(selected);
    if (!ok) {
      _snack('Please fix the highlighted fields.', 'warning');
      _scrollToTop();
      return;
    }

    final saved = await _saveDraftOnNext(selected);
    if (!saved) return;

    final total = _totalSections(selected);
    if (_section < total - 1) {
      setState(() => _section++);
      _scrollToTop();
    }
  }

  void _back() {
    if (_section > 0) {
      setState(() => _section--);
      _scrollToTop();
    }
  }

  // ============================
  // SECTION KEYS + SECTION DATA (DRAFT)
  // ============================
  String _normalizeKey(String s) {
    final x = s.trim().toLowerCase();
    return x.replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'_+'), '_');
  }

  String _sectionKeyForIndex(ChecklistTemplate selected, int index) {
    if (index == 0) return 'vehicle_details';
    if (index == 1) return 'service_warranty_overview';
    if (index == 2) return 'interior_details';
    if (index == 3) return 'exterior_details';

    final damageIndex = 4 + selected.types.length;
    if (index == damageIndex) return 'damaged_coordinates';

    final ti = index - 4;
    return _normalizeKey(selected.types[ti].typeName);
  }

  Map<String, dynamic> _buildSectionDataForIndex(ChecklistTemplate selected, int index) {
    if (index == 0) {
      _applyMakeModelToControllersNoNetwork();
      final data = <String, dynamic>{
        'make': makeCtrl.text.trim(),
        'model': modelCtrl.text.trim(),
        'gradeVariant': gradeVariantCtrl.text.trim(),
        'gradeVariantOther': _otherCtrls['gradeVariant']?.text.trim() ?? '',
        'engineCapacity': engineCapacityCtrl.text.trim(),
        'modelYear': modelYearCtrl.text.trim(),
        'modelYearOther': _otherCtrls['modelYear']?.text.trim() ?? '',
        'cylinderSize': cylinderSizeCtrl.text.trim(),
        'cylinderSizeOther': _otherCtrls['cylinderSize']?.text.trim() ?? '',
        'transmission': transmissionCtrl.text.trim(),
        'transmissionOther': _otherCtrls['transmission']?.text.trim() ?? '',
        'fuelType': fuelTypeCtrl.text.trim(),
        'fuelTypeOther': _otherCtrls['fuelType']?.text.trim() ?? '',
        'driveTrain': driveTrainCtrl.text.trim(),
        'driveTrainOther': _otherCtrls['driveTrain']?.text.trim() ?? '',
        'bodyType': bodyTypeCtrl.text.trim(),
        'bodyTypeOther': _otherCtrls['bodyType']?.text.trim() ?? '',
        'specs': specsCtrl.text.trim(),
        'specsOther': _specsIsOther ? specsOtherCtrl.text.trim() : '',
        'odometerReading': odometerCtrl.text.trim(),
        'registrationNo': registrationNoCtrl.text.trim(),
        'emiratesRegAt': emiratesRegAtCtrl.text.trim(),
        'emiratesRegAtOther': _otherCtrls['emiratesRegAt']?.text.trim() ?? '',
        'chassisNo': chassisNoCtrl.text.trim(),
        'chassisPhotoUrl': _chassisNoPhotoUrl ?? '',
        'ownershipType': ownershipTypeCtrl.text.trim(),
        'ownershipTypeOther': _otherCtrls['ownershipType']?.text.trim() ?? '',
      };
      for (final f in _customFields.where((f) => f.section == 'vehicle_details')) {
        data[f.payloadKey] = _resolveCustomField(f);
      }
      return data;
    }

    if (index == 1) {
      final data = <String, dynamic>{
        'serviceHistory': serviceHistory,
        'serviceHistoryOther': _otherCtrls['serviceHistory']?.text.trim() ?? '',
        'servicedWith': servicedWithCtrl.text.trim(),
        'servicedWithOther': _otherCtrls['servicedWith']?.text.trim() ?? '',
        'lastServiceDate': lastServiceDateCtrl.text.trim(),
        'warrantyAvailable': warrantyAvailable,
        'warrantyAvailableOther': _otherCtrls['warrantyAvailable']?.text.trim() ?? '',
        'warrantyEndsIn': warrantyEndsInCtrl.text.trim(),
        'hadAccidents': hadAccidents,
        'hadAccidentsOther': _otherCtrls['hadAccidents']?.text.trim() ?? '',
      };
      for (final f in _customFields.where((f) => f.section == 'service_warranty')) {
        data[f.payloadKey] = _resolveCustomField(f);
      }
      return data;
    }

    if (index == 2) {
      final data = <String, dynamic>{
        'seats': seatsCtrl.text.trim(),
        'seatsOther': _otherCtrls['seats']?.text.trim() ?? '',
        'interiorColor': interiorColorCtrl.text.trim(),
        'interiorColorOther': _otherCtrls['interiorColor']?.text.trim() ?? '',
        'upholstery': upholsteryCtrl.text.trim(),
        'upholsteryOther': _otherCtrls['upholstery']?.text.trim() ?? '',
        'numberOfKeys': numberOfKeysCtrl.text.trim(),
        'numberOfKeysOther': _otherCtrls['numberOfKeys']?.text.trim() ?? '',
        'modificationDone': interiorModificationDone,
        'modificationDoneOther': _otherCtrls['modificationDoneInterior']?.text.trim() ?? '',
      };
      for (final f in _customFields.where((f) => f.section == 'interior_details')) {
        data[f.payloadKey] = _resolveCustomField(f);
      }
      return data;
    }

    if (index == 3) {
      final data = <String, dynamic>{
        'exteriorColor': exteriorColorCtrl.text.trim(),
        'exteriorColorOther': _otherCtrls['exteriorColor']?.text.trim() ?? '',
        'doors': doorsCtrl.text.trim(),
        'doorsOther': _otherCtrls['doors']?.text.trim() ?? '',
        'wheelSize': wheelSizeCtrl.text.trim(),
        'wheelSizeOther': _wheelSizeIsOther ? wheelSizeOtherCtrl.text.trim() : '',
        'wheelType': _wheelType == 'Other' ? wheelTypeOtherCtrl.text.trim() : (_wheelType ?? ''),
        'modificationDone': exteriorModificationDone,
        'modificationDoneOther': _otherCtrls['modificationDoneExterior']?.text.trim() ?? '',
      };
      for (final f in _customFields.where((f) => f.section == 'exterior_details')) {
        data[f.payloadKey] = _resolveCustomField(f);
      }
      return data;
    }

    final damageIndex = 4 + selected.types.length;
    if (index == damageIndex) {
      return _buildDamagedCoordinatesPayload();
    }

    // checklist type section
    final ti = index - 4;
    final type = selected.types[ti];

    final gradeMap = <String, dynamic>{};
    final remarksMap = <String, dynamic>{};
    final itemPhotosMap = <String, dynamic>{};

    for (var ii = 0; ii < type.checklistItems.length; ii++) {
      final key = '$ti:$ii';
      gradeMap['$ii'] = _grade[key];
      remarksMap['$ii'] = _remarks[key]?.text ?? '';
      itemPhotosMap['$ii'] = _itemPhotos[key] ?? [];
    }

    return {
      'typeIndex': ti,
      'typeName': type.typeName,
      'overallRemarks': _overallRemarks[ti]?.text.trim() ?? '',
      'overallPhotos': _overallPhotos[ti] ?? [],
      'overallVideos': _overallVideos[ti] ?? [],
      'grade': gradeMap,
      'remarks': remarksMap,
      'itemPhotos': itemPhotosMap,
    };
  }

  Future<bool> _saveDraftOnNext(ChecklistTemplate selected) async {
    final id = _progressId.trim();
    if (id.isEmpty) {
      _snack('inspectionRequestId missing — draft cannot be saved', 'warning');
      return true;
    }

    if (_savingDraft) return false;

    setState(() => _savingDraft = true);

    try {
      _applyMakeModelToControllersNoNetwork();

      final total = _totalSections(selected);
      final currentIndex = _section;
      final nextIndex = (currentIndex + 1).clamp(0, total - 1);

      final sectionKey = _sectionKeyForIndex(selected, currentIndex);
      final nextKey = _sectionKeyForIndex(selected, nextIndex);

      final sectionData = _buildSectionDataForIndex(selected, currentIndex);

      final body = {
        // ✅ requestId used as inspectionId for draft APIs
        'inspectionId': id,
        'sectionKey': sectionKey,
        'sectionIndex': currentIndex,
        'currentSectionKey': nextKey,
        'currentSectionIndex': nextIndex,
        'sectionData': sectionData,
        'completed': true,
      };

      await inspectionRequestsService.updateInspectionSectionProgress(id, body);
      return true;
    } catch (e) {
      _snack('Failed to save draft: $e', 'error');
      return false;
    } finally {
      if (mounted) setState(() => _savingDraft = false);
    }
  }

  // ============================
  // VALIDATORS + FORMATTERS
  // ============================
  String? _req(String? v, {String msg = 'Required'}) {
    if (v == null) return msg;
    if (v.trim().isEmpty) return msg;
    return null;
  }

  String? _alphaNumValidator(String? v, {required String fieldName, int min = 2}) {
    final r = _req(v, msg: '$fieldName is required');
    if (r != null) return r;
    final s = v!.trim();
    if (s.length < min) return '$fieldName must be at least $min characters';
    if (!RegExp(r"^[A-Za-z0-9\s'./-]+$").hasMatch(s)) {
      return '$fieldName contains invalid characters';
    }
    return null;
  }

  /// Model Year dropdown choices: 1970–2050, newest first.
  static final List<String> _modelYearOptions = [for (var y = 2050; y >= 1970; y--) '$y'];

  String? _numberValidator(String? v, {required String fieldName, int max = 12}) {
    final r = _req(v, msg: '$fieldName is required');
    if (r != null) return r;
    final s = v!.trim();
    if (!RegExp(r'^\d+$').hasMatch(s)) return '$fieldName must be numeric';
    if (s.length > max) return '$fieldName is too long';
    return null;
  }

  List<TextInputFormatter> _digitsFormatters({int max = 12}) => [
        LengthLimitingTextInputFormatter(max),
        FilteringTextInputFormatter.digitsOnly,
      ];

  // ============================
  // DATE PICKERS
  // ============================
  Future<void> _pickLastServiceDate() async {
    final now = DateTime.now();
    DateTime initial = now;
    final raw = lastServiceDateCtrl.text.trim();
    final parts = raw.split('-');
    if (parts.length == 3) {
      final y = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      final d = int.tryParse(parts[2]);
      if (y != null && m != null && d != null) {
        initial = DateTime(y, m, d);
      }
    }

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1990, 1, 1),
      lastDate: now.add(const Duration(days: 365 * 2)),
    );

    if (picked == null) return;
    final s = '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    setState(() => lastServiceDateCtrl.text = s);
  }

  Future<void> _pickWarrantyEndsMonthYear() async {
    final now = DateTime.now();
    DateTime initial = DateTime(now.year, now.month, 1);

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1990, 1, 1),
      lastDate: DateTime(now.year + 10, 12, 31),
      helpText: 'Select warranty end month (pick any day)',
    );

    if (picked == null) return;

    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final mmmyy = '${months[picked.month - 1]}-${(picked.year % 100).toString().padLeft(2, '0')}'.toUpperCase();
    setState(() => warrantyEndsInCtrl.text = mmmyy);
  }

  // ============================
  // UI HELPERS
  // ============================
  InputDecoration _dec({required String label, String? hint, IconData? icon}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: icon == null ? null : Icon(icon),
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: Colors.black.withOpacity(0.10)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFF1E5EFF), width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Colors.redAccent),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Colors.redAccent, width: 1.6),
      ),
    );
  }

  Widget _sectionCard({
    required String title,
    required IconData icon,
    required Widget child,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF4F6FB),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.black.withOpacity(0.06)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 22,
            offset: const Offset(0, 12),
          )
        ],
      ),
      child: Padding(
        // Mobile keeps the exact original padding; tablet/desktop get
        // slightly more breathing room around each section card.
        padding: Responsive.value<EdgeInsets>(
          context,
          mobile: const EdgeInsets.all(18),
          tablet: const EdgeInsets.all(22),
          desktop: const EdgeInsets.all(26),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  height: 38,
                  width: 38,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0B1220),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, color: Colors.white, size: 18),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            child,
          ],
        ),
      ),
    );
  }

  Widget _dropField({
    required String label,
    required String? value,
    required List<String> options,
    required void Function(String?) onChanged,
    String? hint,
    IconData? icon,
    String? Function(String?)? validator,
  }) {
    // Duplicate items make DropdownButton throw; de-dupe defensively.
    final opts = options.toSet().toList();
    // Match the current value to an option ignoring case (catalog and admin
    // lists can spell the same value differently).
    String? safeValue;
    if (value != null) {
      final key = value.trim().toUpperCase();
      for (final o in opts) {
        if (o.toUpperCase() == key) {
          safeValue = o;
          break;
        }
      }
    }
    return DropdownButtonFormField<String>(
      isExpanded: true,
      value: safeValue,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      items: opts.map((x) => DropdownMenuItem(value: x, child: Text(x))).toList(),
      onChanged: onChanged,
      decoration: _dec(label: label, hint: hint, icon: icon),
      validator: validator,
    );
  }

  // ============================
  // SECTIONS UI
  // ============================
  Widget _vehicleDetailsSection() {
    return _sectionCard(
      title: 'Vehicle Details',
      icon: Icons.directions_car_outlined,
      child: Form(
        key: _vehicleFormKey,
        child: Column(
          children: [
            // MAKE
            DropdownButtonFormField<String>(
              isExpanded: true,
              value: (selectedMake != null && makes.contains(selectedMake)) ? selectedMake : null,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              items: makes.map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
              onChanged: loadingMakes
                  ? null
                  : (v) async {
                      if (v == null) return;

                      if (v == 'OTHER') {
                        setState(() {
                          selectedMake = 'OTHER';
                          _makeIsOther = true;
                          otherMakeCtrl.text = '';
                          makeCtrl.text = '';
                          models = const ['OTHER'];
                          selectedModel = 'OTHER';
                          _modelIsOther = true;
                          otherModelCtrl.text = '';
                          modelCtrl.text = '';
                          // Manual entry — drop the previous car's catalog
                          // rows (same as choosing "OTHER" for Model).
                          _vehicleSpecRows = [];
                          selectedVariant = null;
                          selectedEngineSpec = null;
                          _manualEngine = null;
                          _engineIsOther = false;
                        });
                        return;
                      }

                      final mkName = v.trim().toUpperCase();

                      setState(() {
                        selectedMake = mkName;
                        _makeIsOther = false;
                        otherMakeCtrl.text = '';
                        makeCtrl.text = mkName;
                        selectedModel = null;
                        _modelIsOther = false;
                        otherModelCtrl.text = '';
                        modelCtrl.text = '';
                        models = [];
                      });

                      await _loadModelsForMake(mkName);
                    },
              decoration: _dec(
                label: 'Make',
                hint: loadingMakes ? 'Loading makes…' : 'Select make',
                icon: Icons.directions_car_outlined,
              ),
              validator: (v) => v == null ? 'Make is required' : null,
            ),

            if (_makeIsOther) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: otherMakeCtrl,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                inputFormatters: [LengthLimitingTextInputFormatter(40), _upper],
                decoration: _dec(label: 'Other Make', hint: 'Enter make', icon: Icons.edit_outlined),
                validator: (v) => _alphaNumValidator(v, fieldName: 'Other Make', min: 2),
              ),
            ],

            const SizedBox(height: 12),

            // MODEL
            DropdownButtonFormField<String>(
              isExpanded: true,
              value: (selectedModel != null && models.contains(selectedModel)) ? selectedModel : null,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              items: models.map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
              onChanged: (selectedMake == null || loadingModels)
                  ? null
                  : (v) {
                      if (v == null) return;

                      if (v == 'OTHER') {
                        setState(() {
                          selectedModel = 'OTHER';
                          _modelIsOther = true;
                          otherModelCtrl.text = '';
                          modelCtrl.text = '';
                          // Manual entry — no catalog lookup applies.
                          _vehicleSpecRows = [];
                          selectedVariant = null;
                          selectedEngineSpec = null;
                          _manualEngine = null;
                          _engineIsOther = false;
                        });
                        return;
                      }

                      final modelName = v.toUpperCase();
                      setState(() {
                        selectedModel = modelName;
                        _modelIsOther = false;
                        otherModelCtrl.text = '';
                        modelCtrl.text = modelName;
                      });

                      // ✅ Kick off the Variant/Engine catalog lookup. This new
                      // backend endpoint may not exist yet — getVehicleSpecs()
                      // swallows any failure and returns [], which just hides
                      // the Variant/Engine dropdowns further down.
                      if (selectedMake != null && !_makeIsOther) {
                        _loadVehicleSpecsForMakeModel(selectedMake!, modelName);
                      }
                    },
              decoration: _dec(
                label: 'Model',
                hint: selectedMake == null ? 'Select make first' : (loadingModels ? 'Loading models…' : 'Select model'),
                icon: Icons.car_repair_outlined,
              ),
              validator: (v) => v == null ? 'Model is required' : null,
            ),

            if (_modelIsOther) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: otherModelCtrl,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                inputFormatters: [LengthLimitingTextInputFormatter(40), _upper],
                decoration: _dec(label: 'Other Model', hint: 'Enter model', icon: Icons.edit_outlined),
                validator: (v) => _alphaNumValidator(v, fieldName: 'Other Model', min: 2),
              ),
            ],

            // ✅ Variant/Engine catalog cascade — only shown when the backend
            // vehicle-specs lookup for this Make/Model actually returned rows.
            // If it 404s/errors (endpoint not built yet) or the catalog has no
            // entry, _vehicleSpecRows stays empty and this whole block is
            // skipped — the rest of the form behaves exactly as it does today.
            if (_loadingVehicleSpecs) ...[
              const SizedBox(height: 12),
              const Row(
                children: [
                  SizedBox(
                    height: 16, width: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 10),
                  Text('Checking vehicle catalog…', style: TextStyle(fontSize: 12.5, color: Colors.black54)),
                ],
              ),
            ],

            // Variant is the saved "gradeVariant" value (report: "Grade /
            // Variant"):
            //  - car in the catalog → its variants (dropdown further below);
            //  - "OTHER" make/model → every unique catalog variant (from that
            //    make if known), plus "Other" for one not in the catalog;
            //  - catalog unavailable → typed in.
            if (_isManualVehicle && _manualVariantOptions.isNotEmpty) ...[
              const SizedBox(height: 12),
              _dropWithOther(
                label: 'Variant',
                value: gradeVariantCtrl.text.isEmpty ? null : gradeVariantCtrl.text,
                options: _optionsWithValue(_manualVariantOptions, gradeVariantCtrl.text),
                icon: Icons.category_outlined,
                hint: 'Select variant (from catalog)',
                otherCtrl: _otherCtrls['gradeVariant']!,
                validator: (v) => v == null ? 'Variant is required' : null,
                onChanged: (v) => setState(() => gradeVariantCtrl.text = v ?? ''),
              ),
            ] else if (!_loadingVehicleSpecs && _vehicleSpecRows.isEmpty) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: gradeVariantCtrl,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                inputFormatters: [LengthLimitingTextInputFormatter(40), _upper],
                decoration: _dec(label: 'Variant', hint: 'e.g. XLE', icon: Icons.category_outlined),
                validator: (v) => _alphaNumValidator(v, fieldName: 'Variant', min: 1),
              ),
            ],

            if (!_loadingVehicleSpecs && _vehicleSpecRows.isNotEmpty) ...[
              const SizedBox(height: 12),
              _dropWithOther(
                label: 'Variant',
                value: selectedVariant,
                options: _variantOptions,
                otherCtrl: _otherCtrls['gradeVariant']!,
                icon: Icons.category_outlined,
                hint: 'Select variant',
                validator: (v) => v == null ? 'Variant is required' : null,
                onChanged: _onVariantSelected,
              ),

            ],

            // Engine — always shown (catalog lookup, not saved itself):
            //  - catalog car → that variant's engines (or the model's, before
            //    a variant is picked); picking one auto-fills the specs;
            //  - "OTHER" make/model → every unique catalog engine (that make's
            //    only, if the make is known); fills Engine Capacity only;
            //  - "Other" → typed; goes to the admin's pending Vehicle Specs entry.
            if (!_loadingVehicleSpecs && _engineDropdownOptions.isNotEmpty) ...[
              const SizedBox(height: 12),
              _dropWithOther(
                label: 'Engine',
                value: _engineIsOther ? 'Other' : (_isManualVehicle ? _manualEngine : _selectedEngineOption),
                options: _engineDropdownOptions,
                otherCtrl: _otherCtrls['engine']!,
                icon: Icons.settings_input_component_outlined,
                hint: 'Select engine',
                onChanged: _onEngineDropdownChanged,
              ),
            ],

            const SizedBox(height: 12),

            // Engine Capacity + Model Year: both short, always-shown vehicle
            // identification fields — sit side-by-side on tablet/desktop.
            ResponsiveRow(
              spacing: 12,
              children: [
                TextFormField(
                  controller: engineCapacityCtrl,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  inputFormatters: [LengthLimitingTextInputFormatter(12), _upper],
                  decoration: _dec(label: 'Engine Capacity', hint: 'e.g. 2000 CC', icon: Icons.speed_outlined),
                  validator: (v) => _alphaNumValidator(v, fieldName: 'Engine Capacity', min: 1),
                ),
                _dropWithOther(
                  label: 'Model Year',
                  value: modelYearCtrl.text.trim().isEmpty ? null : modelYearCtrl.text.trim(),
                  // Keeps an older saved draft value visible even if it's
                  // outside 1970–2050.
                  options: _optionsWithValue(_modelYearOptions, modelYearCtrl.text),
                  otherCtrl: _otherCtrls['modelYear']!,
                  icon: Icons.calendar_today_outlined,
                  hint: 'Select year',
                  validator: (v) => v == null ? 'Model Year is required' : null,
                  onChanged: (v) => setState(() => modelYearCtrl.text = v ?? ''),
                ),
              ],
            ),

            // Cylinder Size + Transmission: each admin-toggleable independently
            // via _isActive, so the row (and its leading gap) only appears when
            // at least one of the pair is active; each dropdown's own inline
            // "Other" field stays nested inside it, so it moves with its field.
            if (_isActive('cylinderSize') || _isActive('transmission')) const SizedBox(height: 12),
            if (_isActive('cylinderSize') || _isActive('transmission'))
              ResponsiveRow(
                spacing: 12,
                children: [
                  if (_isActive('cylinderSize'))
                    _dropWithOther(
                      label: 'Cylinder Size',
                      value: cylinderSizeCtrl.text.isEmpty ? null : cylinderSizeCtrl.text,
                      options: _optionsWithValue(_catalogOptions('cylinders') ?? _cylinderSizeOptions, cylinderSizeCtrl.text),
                      icon: Icons.settings_outlined,
                      hint: _catalogOptions('cylinders') != null ? 'Select cylinder size (from catalog)' : 'Select cylinder size',
                      otherCtrl: _otherCtrls['cylinderSize']!,
                      validator: (v) => v == null ? 'Cylinder Size is required' : null,
                      onChanged: (v) => setState(() => cylinderSizeCtrl.text = v ?? ''),
                    ),
                  if (_isActive('transmission'))
                    _dropWithOther(
                      label: 'Transmission',
                      value: transmissionCtrl.text.isEmpty ? null : transmissionCtrl.text,
                      options: _transmissionOptions,
                      icon: Icons.swap_horiz_outlined,
                      hint: 'Select transmission',
                      otherCtrl: _otherCtrls['transmission']!,
                      validator: (v) => v == null ? 'Transmission is required' : null,
                      onChanged: (v) => setState(() => transmissionCtrl.text = v ?? ''),
                    ),
                ],
              ),

            // Fuel Type + Drive Train: same reasoning as the pair above.
            if (_isActive('fuelType') || _isActive('driveTrain')) const SizedBox(height: 12),
            if (_isActive('fuelType') || _isActive('driveTrain'))
              ResponsiveRow(
                spacing: 12,
                children: [
                  if (_isActive('fuelType'))
                    _dropWithOther(
                      label: 'Fuel Type',
                      value: fuelTypeCtrl.text.isEmpty ? null : fuelTypeCtrl.text,
                      options: _optionsWithValue(_catalogOptions('fuelType') ?? _fuelTypeOptions, fuelTypeCtrl.text),
                      icon: Icons.local_gas_station_outlined,
                      hint: _catalogOptions('fuelType') != null ? 'Select fuel type (from catalog)' : 'Select fuel type',
                      otherCtrl: _otherCtrls['fuelType']!,
                      validator: (v) => v == null ? 'Fuel Type is required' : null,
                      onChanged: (v) => setState(() => fuelTypeCtrl.text = v ?? ''),
                    ),
                  if (_isActive('driveTrain'))
                    _dropWithOther(
                      label: 'Drive Train',
                      value: driveTrainCtrl.text.isEmpty ? null : driveTrainCtrl.text,
                      // Every drive train the catalog lists for the current
                      // make/model (narrowed by variant and engine once picked);
                      // falls back to the admin-configured list when the catalog
                      // has none.
                      options: _optionsWithValue(
                          _catalogDriveTrainOptions ?? _driveTrainOptions, driveTrainCtrl.text),
                      icon: Icons.grid_on_outlined,
                      hint: _catalogDriveTrainOptions != null
                          ? 'Select drive train (from catalog)'
                          : 'Select drive train',
                      otherCtrl: _otherCtrls['driveTrain']!,
                      validator: (v) => v == null ? 'Drive Train is required' : null,
                      onChanged: (v) => setState(() => driveTrainCtrl.text = v ?? ''),
                    ),
                ],
              ),

            // Body Type — new admin-configurable field (dropdownConfigService
            // key 'bodyType'). Auto-filled from the vehicle-specs catalog when
            // a match is picked, but always remains a normal editable dropdown.
            if (_isActive('bodyType')) ...[
              const SizedBox(height: 12),
              _dropWithOther(
                label: 'Body Type',
                value: bodyTypeCtrl.text.isEmpty ? null : bodyTypeCtrl.text,
                options: _optionsWithValue(_catalogOptions('bodyType') ?? _bodyTypeOptions, bodyTypeCtrl.text),
                icon: Icons.directions_car_filled_outlined,
                hint: _catalogOptions('bodyType') != null ? 'Select body type (from catalog)' : 'Select body type',
                otherCtrl: _otherCtrls['bodyType']!,
                onChanged: (v) => setState(() => bodyTypeCtrl.text = v ?? ''),
              ),
            ],

            if (_isActive('specs')) ...[
              const SizedBox(height: 12),
              _dropField(
                label: 'Specs',
                value: specsCtrl.text.isEmpty ? null : specsCtrl.text,
                // Admin-configured list only — never the catalog (its "specs"
                // column is brand origin, not market spec).
                options: _optionsWithValue([..._specsOptions, 'OTHER'], specsCtrl.text),
                icon: Icons.public_outlined,
                hint: 'Select specs',
                validator: (v) => v == null ? 'Specs is required' : null,
                onChanged: (v) {
                  setState(() {
                    specsCtrl.text = v ?? '';
                    _specsIsOther = v == 'OTHER';
                    if (!_specsIsOther) specsOtherCtrl.clear();
                  });
                },
              ),
              if (_specsIsOther) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: specsOtherCtrl,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  inputFormatters: [LengthLimitingTextInputFormatter(40), _upper],
                  decoration: _dec(label: 'Other Specs', hint: 'ENTER SPECS', icon: Icons.edit_outlined),
                  validator: (v) {
                    if (!_specsIsOther) return null;
                    if (v == null || v.trim().isEmpty) return 'Other specs is required';
                    return null;
                  },
                ),
              ],
            ],

            const SizedBox(height: 12),

            TextFormField(
              controller: odometerCtrl,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              keyboardType: TextInputType.number,
              inputFormatters: _digitsFormatters(max: 10),
              decoration: _dec(label: 'Odometer Reading', hint: 'e.g. 156468', icon: Icons.av_timer_outlined),
              validator: (v) => _numberValidator(v, fieldName: 'Odometer Reading', max: 10),
            ),

            const SizedBox(height: 12),

            // Registration Number + Emirates Registered At: both short,
            // registration-related fields — pair well side-by-side.
            ResponsiveRow(
              spacing: 12,
              children: [
                TextFormField(
                  controller: registrationNoCtrl,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  inputFormatters: [LengthLimitingTextInputFormatter(20), _upper],
                  decoration: _dec(label: 'Registration Number', hint: 'e.g. ABC123', icon: Icons.confirmation_number_outlined),
                  validator: (v) => _alphaNumValidator(v, fieldName: 'Registration Number', min: 3),
                ),
                // Same source as the request form's emirate dropdowns (admin
                // Emirates & Areas, active only). Free text only if that list
                // couldn't be loaded, so the inspector is never blocked.
                if (_emirateNames.isNotEmpty)
                  _dropWithOther(
                    label: 'Emirates Registered At',
                    value: emiratesRegAtCtrl.text.isEmpty ? null : emiratesRegAtCtrl.text,
                    options: _optionsWithValue(_emirateNames, emiratesRegAtCtrl.text),
                    otherCtrl: _otherCtrls['emiratesRegAt']!,
                    icon: Icons.location_city_outlined,
                    hint: 'Select emirate',
                    validator: (v) => v == null ? 'Emirates Registered At is required' : null,
                    onChanged: (v) => setState(() => emiratesRegAtCtrl.text = v ?? ''),
                  )
                else
                  TextFormField(
                    controller: emiratesRegAtCtrl,
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    inputFormatters: [LengthLimitingTextInputFormatter(20), _upper],
                    decoration: _dec(label: 'Emirates Registered At', hint: 'e.g. DUBAI', icon: Icons.location_city_outlined),
                    validator: (v) => _alphaNumValidator(v, fieldName: 'Emirates Registered At', min: 2),
                  ),
              ],
            ),

            const SizedBox(height: 12),

            // Chassis Number + mandatory photo in the same row
            FormField<String>(
              autovalidateMode: AutovalidateMode.onUserInteraction,
              validator: (_) => (_chassisNoPhotoUrl ?? '').trim().isEmpty
                  ? 'Chassis photo is required'
                  : null,
              builder: (photoState) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: chassisNoCtrl,
                            autovalidateMode: AutovalidateMode.onUserInteraction,
                            inputFormatters: [LengthLimitingTextInputFormatter(20), _upper],
                            decoration: _dec(
                              label: 'Chassis Number',
                              hint: 'e.g. JTMBA3FV800123456',
                              icon: Icons.numbers_outlined,
                            ),
                            validator: (v) => _alphaNumValidator(v, fieldName: 'Chassis Number', min: 5),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: _chassisUploading
                              ? const SizedBox(
                                  width: 40,
                                  height: 40,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : OutlinedButton.icon(
                                  onPressed: () async {
                                    await _pickChassisPhoto();
                                    photoState.didChange(_chassisNoPhotoUrl);
                                  },
                                  icon: const Icon(Icons.camera_alt_outlined, size: 18),
                                  label: const Text('Photo'),
                                ),
                        ),
                      ],
                    ),
                    if (_chassisNoPhotoUrl != null) ...[
                      const SizedBox(height: 10),
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.network(
                              _chassisNoPhotoUrl!,
                              width: 96,
                              height: 72,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) =>
                                  const Icon(Icons.broken_image_outlined),
                            ),
                          ),
                          Positioned(
                            right: -8,
                            top: -8,
                            child: GestureDetector(
                              onTap: () {
                                setState(() => _chassisNoPhotoUrl = null);
                                photoState.didChange(null);
                              },
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Colors.black12),
                                ),
                                padding: const EdgeInsets.all(2),
                                child: const Icon(Icons.close, size: 16, color: Colors.red),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (photoState.hasError) ...[
                      const SizedBox(height: 6),
                      Text(
                        photoState.errorText ?? '',
                        style: const TextStyle(
                          color: Colors.redAccent,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),

            const SizedBox(height: 12),

            _dropWithOther(
              label: 'Ownership Type',
              value: ownershipTypeCtrl.text.isEmpty ? null : ownershipTypeCtrl.text,
              options: _optionsWithValue(_ownershipTypeOptions, ownershipTypeCtrl.text),
              otherCtrl: _otherCtrls['ownershipType']!,
              icon: Icons.person_outline,
              hint: 'Select ownership type',
              validator: (v) => v == null ? 'Ownership Type is required' : null,
              onChanged: (v) => setState(() => ownershipTypeCtrl.text = v ?? ''),
            ),
            ..._customFieldsForSection('vehicle_details'),
          ],
        ),
      ),
    );
  }

  Widget _serviceWarrantySection() {
    return _sectionCard(
      title: 'Service & Warranty Overview',
      icon: Icons.assignment_outlined,
      child: Form(
        key: _serviceFormKey,
        child: Column(
          children: [
            // Service History + Serviced With: Serviced With is admin-
            // toggleable, so when it's off this row just renders Service
            // History alone (ResponsiveRow's single-child fallback).
            ResponsiveRow(
              spacing: 12,
              children: [
                _dropWithOther(
                  label: 'Service History',
                  value: serviceHistory,
                  options: _optionsWithValue(_serviceHistoryOptions, serviceHistory ?? ''),
                  otherCtrl: _otherCtrls['serviceHistory']!,
                  icon: Icons.history_outlined,
                  hint: 'Select',
                  validator: (v) => v == null ? 'Service History is required' : null,
                  onChanged: (v) => setState(() {
                    serviceHistory = v;
                    _syncServiceWarrantyFields();
                  }),
                ),
                if (_isActive('servicedWith'))
                  _dropWithOther(
                    label: 'Serviced With',
                    value: servicedWithCtrl.text.isEmpty ? null : servicedWithCtrl.text,
                    options: _noServiceHistory
                        ? const [_kNotApplicable]
                        : _optionsWithValue(_servicedWithOptions, servicedWithCtrl.text),
                    icon: Icons.build_outlined,
                    hint: 'Select',
                    otherCtrl: _otherCtrls['servicedWith']!,
                    validator: (v) => v == null ? 'Serviced With is required' : null,
                    onChanged: (v) => setState(() => servicedWithCtrl.text = v ?? ''),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: lastServiceDateCtrl,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              readOnly: true,
              onTap: _noServiceHistory ? null : _pickLastServiceDate,
              decoration: _dec(label: 'Last Service Date', hint: 'Select date', icon: Icons.date_range_outlined),
              validator: (v) => _noServiceHistory ? null : _req(v, msg: 'Last Service Date is required'),
            ),
            const SizedBox(height: 12),
            // Warranty Available + Warranty Ends In: directly related fields.
            ResponsiveRow(
              spacing: 12,
              children: [
                _dropWithOther(
                  label: 'Warranty Available',
                  value: warrantyAvailable,
                  options: _optionsWithValue(_warrantyAvailableOptions, warrantyAvailable ?? ''),
                  otherCtrl: _otherCtrls['warrantyAvailable']!,
                  icon: Icons.verified_outlined,
                  hint: 'Select',
                  validator: (v) => v == null ? 'Warranty Available is required' : null,
                  onChanged: (v) => setState(() {
                    warrantyAvailable = v;
                    _syncServiceWarrantyFields();
                  }),
                ),
                TextFormField(
                  controller: warrantyEndsInCtrl,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  readOnly: true,
                  onTap: _noWarranty ? null : _pickWarrantyEndsMonthYear,
                  decoration: _dec(label: 'Warranty Ends In (Month/Year)', hint: 'Select month', icon: Icons.event_outlined),
                  validator: (v) => _noWarranty ? null : _req(v, msg: 'Warranty Ends In is required'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _dropWithOther(
              label: 'Had Accidents',
              value: hadAccidents,
              options: _optionsWithValue(_hadAccidentsOptions, hadAccidents ?? ''),
              otherCtrl: _otherCtrls['hadAccidents']!,
              icon: Icons.report_problem_outlined,
              hint: 'Select',
              validator: (v) => v == null ? 'Had Accidents is required' : null,
              onChanged: (v) => setState(() => hadAccidents = v),
            ),
            ..._customFieldsForSection('service_warranty'),
          ],
        ),
      ),
    );
  }

  Widget _interiorSection() {
    return _sectionCard(
      title: 'Interior Details',
      icon: Icons.chair_outlined,
      child: Form(
        key: _interiorFormKey,
        child: Column(
          children: [
            // Seats + Interior Color: adjacent fields, each independently
            // admin-toggleable — the row falls back to a single full-width
            // field (or disappears entirely) exactly as the old stacked
            // blocks did when one/both are inactive.
            if (_isActive('seats') || _isActive('interiorColor'))
              ResponsiveRow(
                spacing: 12,
                children: [
                  if (_isActive('seats'))
                    _dropWithOther(
                      label: 'Seats',
                      value: seatsCtrl.text.isEmpty ? null : seatsCtrl.text,
                      options: _seatsOptions,
                      icon: Icons.event_seat_outlined,
                      hint: 'Select seats',
                      otherCtrl: _otherCtrls['seats']!,
                      validator: (v) => v == null ? 'Seats is required' : null,
                      onChanged: (v) => setState(() => seatsCtrl.text = v ?? ''),
                    ),
                  if (_isActive('interiorColor'))
                    _dropWithOther(
                      label: 'Interior Color',
                      value: interiorColorCtrl.text.isEmpty ? null : interiorColorCtrl.text,
                      options: _interiorColorOptions,
                      icon: Icons.palette_outlined,
                      hint: 'Select color',
                      otherCtrl: _otherCtrls['interiorColor']!,
                      validator: (v) => v == null ? 'Interior Color is required' : null,
                      onChanged: (v) => setState(() => interiorColorCtrl.text = v ?? ''),
                    ),
                ],
              ),
            if (_isActive('seats') || _isActive('interiorColor')) const SizedBox(height: 12),

            // Upholstery + Number of Keys: same reasoning as the pair above.
            if (_isActive('upholstery') || _isActive('numberOfKeys'))
              ResponsiveRow(
                spacing: 12,
                children: [
                  if (_isActive('upholstery'))
                    _dropWithOther(
                      label: 'Upholstery',
                      value: upholsteryCtrl.text.isEmpty ? null : upholsteryCtrl.text,
                      options: _upholsteryOptions,
                      icon: Icons.texture_outlined,
                      hint: 'Select upholstery',
                      otherCtrl: _otherCtrls['upholstery']!,
                      validator: (v) => v == null ? 'Upholstery is required' : null,
                      onChanged: (v) => setState(() => upholsteryCtrl.text = v ?? ''),
                    ),
                  if (_isActive('numberOfKeys'))
                    _dropWithOther(
                      label: 'Number of Keys',
                      value: numberOfKeysCtrl.text.isEmpty ? null : numberOfKeysCtrl.text,
                      options: _numberOfKeysOptions,
                      icon: Icons.key_outlined,
                      hint: 'Select keys count',
                      otherCtrl: _otherCtrls['numberOfKeys']!,
                      validator: (v) => v == null ? 'Number of Keys is required' : null,
                      onChanged: (v) => setState(() => numberOfKeysCtrl.text = v ?? ''),
                    ),
                ],
              ),
            if (_isActive('upholstery') || _isActive('numberOfKeys')) const SizedBox(height: 12),

            const SizedBox(height: 12),
            _dropWithOther(
              label: 'Modification Done',
              value: interiorModificationDone,
              options: _optionsWithValue(_modificationDoneInteriorOptions, interiorModificationDone ?? ''),
              otherCtrl: _otherCtrls['modificationDoneInterior']!,
              icon: Icons.construction_outlined,
              hint: 'Select',
              validator: (v) => v == null ? 'Modification Done is required' : null,
              onChanged: (v) => setState(() => interiorModificationDone = v),
            ),
            ..._customFieldsForSection('interior_details'),
          ],
        ),
      ),
    );
  }

  Widget _exteriorSection() {
    return _sectionCard(
      title: 'Exterior Details',
      icon: Icons.directions_car_filled_outlined,
      child: Form(
        key: _exteriorFormKey,
        child: Column(
          children: [
            // Exterior Color + Doors: adjacent fields, each independently
            // admin-toggleable — falls back to a single field when only one
            // is active, exactly like the interior pairs above.
            if (_isActive('exteriorColor') || _isActive('doors'))
              ResponsiveRow(
                spacing: 12,
                children: [
                  if (_isActive('exteriorColor'))
                    _dropWithOther(
                      label: 'Exterior Color',
                      value: exteriorColorCtrl.text.isEmpty ? null : exteriorColorCtrl.text,
                      options: _exteriorColorOptions,
                      icon: Icons.palette_outlined,
                      hint: 'Select color',
                      otherCtrl: _otherCtrls['exteriorColor']!,
                      validator: (v) => v == null ? 'Exterior Color is required' : null,
                      onChanged: (v) => setState(() => exteriorColorCtrl.text = v ?? ''),
                    ),
                  if (_isActive('doors'))
                    _dropWithOther(
                      label: 'Doors',
                      value: doorsCtrl.text.isEmpty ? null : doorsCtrl.text,
                      options: _doorsOptions,
                      icon: Icons.door_front_door_outlined,
                      hint: 'Select doors',
                      otherCtrl: _otherCtrls['doors']!,
                      validator: (v) => v == null ? 'Doors is required' : null,
                      onChanged: (v) => setState(() => doorsCtrl.text = v ?? ''),
                    ),
                ],
              ),
            if (_isActive('exteriorColor') || _isActive('doors')) const SizedBox(height: 12),
            if (_isActive('wheelSize')) ...[
              _dropField(
                label: 'Wheel Size',
                value: wheelSizeCtrl.text.isEmpty ? null : wheelSizeCtrl.text,
                options: [..._wheelSizeOptions, 'Other'],
                icon: Icons.circle_outlined,
                hint: 'Select wheel size',
                validator: (v) => v == null ? 'Wheel Size is required' : null,
                onChanged: (v) {
                  setState(() {
                    wheelSizeCtrl.text = v ?? '';
                    _wheelSizeIsOther = v == 'Other';
                    if (!_wheelSizeIsOther) wheelSizeOtherCtrl.clear();
                  });
                },
              ),
              if (_wheelSizeIsOther) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: wheelSizeOtherCtrl,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  inputFormatters: [LengthLimitingTextInputFormatter(20)],
                  decoration: _dec(label: 'Wheel Size (specify)', hint: 'e.g. 24"', icon: Icons.edit_outlined),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Please specify wheel size' : null,
                ),
              ],
              const SizedBox(height: 12),
            ],
            if (_isActive('wheelType')) ...[
              _dropField(
                label: 'Wheel Type',
                value: _wheelType,
                options: [..._wheelTypeOptions, 'Other'],
                icon: Icons.tire_repair_outlined,
                hint: 'Select wheel type',
                validator: (v) => v == null ? 'Wheel Type is required' : null,
                onChanged: (v) => setState(() => _wheelType = v),
              ),
              if (_wheelType == 'Other') ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: wheelTypeOtherCtrl,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  inputFormatters: [LengthLimitingTextInputFormatter(40)],
                  decoration: _dec(label: 'Wheel Type (specify)', hint: 'Enter wheel type', icon: Icons.edit_outlined),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Please specify wheel type' : null,
                ),
              ],
              const SizedBox(height: 12),
            ],
            const SizedBox(height: 12),
            _dropWithOther(
              label: 'Modification Done',
              value: exteriorModificationDone,
              options: _optionsWithValue(_modificationDoneExteriorOptions, exteriorModificationDone ?? ''),
              otherCtrl: _otherCtrls['modificationDoneExterior']!,
              icon: Icons.construction_outlined,
              hint: 'Select',
              validator: (v) => v == null ? 'Modification Done is required' : null,
              onChanged: (v) => setState(() => exteriorModificationDone = v),
            ),
            ..._customFieldsForSection('exterior_details'),
          ],
        ),
      ),
    );
  }

  Widget _damagedCoordinatesSection() {
    return _sectionCard(
      title: 'Damaged Coordinates',
      icon: Icons.place_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Tap on the car to add a damage point. A popup will open to add description and photos.',
            style: TextStyle(
              color: Colors.black.withOpacity(0.55),
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          DamageMarkerEditor(
            imageAsset: _carTopImageAsset,
            inspectionRequestId: widget.requestId,
            markers: _damagedCoordinates,
            onChanged: (next) => setState(() => _damagedCoordinates = next),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _damagedCoordinates.isEmpty ? null : () => setState(() => _damagedCoordinates = []),
                  icon: const Icon(Icons.clear_all),
                  label: const Text('Clear All'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _checklistTypeSection(ChecklistTemplate selected, int ti) {
    final type = selected.types[ti];

    return _sectionCard(
      title: type.typeName,
      icon: Icons.fact_check_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (type.allowOverallRemarks)
            TextField(
              controller: _overallRemarks[ti],
              maxLines: 2,
              inputFormatters: [LengthLimitingTextInputFormatter(200), _upper],
              decoration: _dec(label: 'Overall Remarks', hint: 'Write overall remarks', icon: Icons.notes_outlined),
            ),

          if (type.allowOverallPhotos) ...[
            const SizedBox(height: 12),
            MediaUploader(
              title: 'Overall Media',
              initialPhotos: _overallPhotos[ti] ?? const [],
              initialVideos: _overallVideos[ti] ?? const [],
              onPhotosChanged: (v) => setState(() => _overallPhotos[ti] = v),
              onVideosChanged: (v) => setState(() => _overallVideos[ti] = v),
              uploadPhoto: ({
                required Uint8List bytes,
                required String contentType,
                required String fileName,
              }) {
                return inspectionRequestsService.uploadInspectionMedia(
                  inspectionRequestId: widget.requestId,
                  typeName: type.typeName,
                  bytes: bytes,
                  fileName: fileName,
                  contentType: contentType,
                  mediaType: 'photos',
                );
              },
              uploadVideo: ({
                required Uint8List bytes,
                required String contentType,
                required String fileName,
              }) {
                return inspectionRequestsService.uploadInspectionMedia(
                  inspectionRequestId: widget.requestId,
                  typeName: type.typeName,
                  bytes: bytes,
                  fileName: fileName,
                  contentType: contentType,
                  mediaType: 'videos',
                );
              },
            ),
          ],

          const SizedBox(height: 16),

          ...List.generate(type.checklistItems.length, (ii) {
            final item = type.checklistItems[ii];
            final key = '$ti:$ii';
            final required = item.isRequired;
            final urls = _itemPhotos[key] ?? const <String>[];

            return Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Colors.black.withOpacity(0.07)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${item.position}. ${item.label}${required ? ' *' : ''}',
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
                      ),
                      if ((item.description ?? '').trim().isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(item.description!, style: const TextStyle(color: Colors.black54)),
                      ],
                      const SizedBox(height: 12),

                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        value: (_grade[key] != null && _gradeOptions.contains(_grade[key])) ? _grade[key] : null,
                        autovalidateMode: AutovalidateMode.onUserInteraction,
                        items: _gradeOptions.map((x) => DropdownMenuItem(value: x, child: Text(x))).toList(),
                        onChanged: (v) => setState(() => _grade[key] = v),
                        decoration: _dec(
                          label: required ? 'Condition *' : 'Condition',
                          hint: 'Select condition',
                          icon: Icons.grade_outlined,
                        ),
                      ),

                      const SizedBox(height: 12),
                      ImageUploader(
                        typeName: type.typeName,
                        inspectionRequestId: widget.requestId,
                        title: 'Photos',
                        initialImages: urls,
                        onChanged: (v) => setState(() => _itemPhotos[key] = v),
                        enabled: true,
                        mediaType: 'photos',
                      ),

                      const SizedBox(height: 12),
                      TextField(
                        controller: _remarks[key],
                        maxLines: 2,
                        inputFormatters: [LengthLimitingTextInputFormatter(200), _upper],
                        decoration: _dec(label: 'Remarks', hint: 'Write remarks', icon: Icons.comment_outlined),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildCurrentSection(ChecklistTemplate selected) {
    if (_section == 0) return _vehicleDetailsSection();
    if (_section == 1) return _serviceWarrantySection();
    if (_section == 2) return _interiorSection();
    if (_section == 3) return _exteriorSection();

    final damageIndex = 4 + selected.types.length;
    if (_section == damageIndex) return _damagedCoordinatesSection();

    final ti = _section - 4;
    return _checklistTypeSection(selected, ti);
  }

  @override
  Widget build(BuildContext context) {
    return AppShell(
      title: 'Start Inspection',
      child: Center(
        child: ConstrainedBox(
          // Wider than the shared Responsive.contentMaxWidth default (960 on
          // desktop) — this wizard now lays out several fields two-per-row,
          // so it benefits from more breathing room than a plain form.
          constraints: BoxConstraints(
            maxWidth: Responsive.value<double>(
              context,
              mobile: double.infinity,
              tablet: 900,
              desktop: 1200,
            ),
          ),
          child: FutureBuilder<List<ChecklistTemplate>>(
            future: _future,
            builder: (context, snap) {
              if (snap.connectionState == ConnectionState.waiting || !_fieldActiveLoaded) {
                return const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                );
              }

              if (snap.hasError) {
                return Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text('Failed to load template: ${snap.error}'),
                );
              }

              final templates = snap.data ?? [];
              if (templates.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.all(18),
                  child: Text('No active checklist templates found.'),
                );
              }

              final selected = _selectedTemplate ?? templates.first;
              final total = _totalSections(selected);

              if (_section >= total) _section = total - 1;

              final title = _sectionTitle(selected, _section);
              final progress = total == 0 ? 0.0 : (_section + 1) / total;

              return ListView(
                controller: _scrollCtrl,
                // Mobile keeps the exact original padding; tablet/desktop get
                // slightly more breathing room, per Responsive conventions.
                padding: Responsive.value<EdgeInsets>(
                  context,
                  mobile: const EdgeInsets.fromLTRB(18, 18, 18, 28),
                  tablet: const EdgeInsets.fromLTRB(24, 20, 24, 32),
                  desktop: const EdgeInsets.fromLTRB(32, 24, 32, 36),
                ),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.editMode ? 'Edit Inspection' : 'Start Inspection',
                          style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
                        ),
                      ),
                      if (_startingInspection)
                        const Padding(
                          padding: EdgeInsets.only(right: 10),
                          child: SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      else if (_startError != null)
                        TextButton.icon(
                          onPressed: _bootstrapStartInspection,
                          icon: const Icon(Icons.refresh, size: 18),
                          label: const Text('Retry'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  if (templates.length > 1)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            const Text('Checklist Template:', style: TextStyle(fontWeight: FontWeight.w800)),
                            const SizedBox(width: 10),
                            Expanded(
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<ChecklistTemplate>(
                                  value: selected,
                                  isExpanded: true,
                                  items: templates.map((t) => DropdownMenuItem(value: t, child: Text(t.name ?? t.id))).toList(),
                                  onChanged: (v) {
                                    if (v == null) return;
                                    setState(() {
                                      _selectedTemplate = v;
                                      _primeChecklistControllers();
                                      _section = 0;
                                      _progressApplied = false; // allow apply if draft exists
                                    });
                                    _applyProgressIfReady();
                                  },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                  const SizedBox(height: 10),

                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w900))),
                              Text(
                                'Section ${_section + 1} / $total',
                                style: const TextStyle(color: Colors.black54, fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          LinearProgressIndicator(value: progress),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 12),
                  _buildCurrentSection(selected),
                  const SizedBox(height: 12),

                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _section == 0 ? null : _back,
                          icon: const Icon(Icons.arrow_back),
                          label: const Text('Back'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _isLastSection(selected)
                            ? FilledButton.icon(
                                onPressed: (_submitting || _savingDraft) ? null : _submit,
                                icon: _submitting
                                    ? const SizedBox(
                                        height: 18,
                                        width: 18,
                                        child: CircularProgressIndicator(strokeWidth: 2),
                                      )
                                    : const Icon(Icons.check),
                                label: Text(_submitting
                                    ? 'Submitting...'
                                    : (widget.editMode ? 'Resubmit' : 'Submit')),
                              )
                            : FilledButton.icon(
                                onPressed: (_savingDraft || _startingInspection) ? null : () => _next(selected),
                                icon: _savingDraft
                                    ? const SizedBox(
                                        height: 18,
                                        width: 18,
                                        child: CircularProgressIndicator(strokeWidth: 2),
                                      )
                                    : const Icon(Icons.arrow_forward),
                                label: Text(_savingDraft ? 'Saving...' : 'Next'),
                              ),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  // ============================
  // SUBMIT (same as before)
  // ============================
  bool _validateChecklistAll() {
    final t = _selectedTemplate;
    if (t == null) {
      _snack('No active checklist template found', 'error');
      return false;
    }

    for (var ti = 0; ti < t.types.length; ti++) {
      final type = t.types[ti];
      for (var ii = 0; ii < type.checklistItems.length; ii++) {
        final item = type.checklistItems[ii];
        if (!item.isRequired) continue;

        final key = '$ti:$ii';
        final g = _grade[key];
        if (g == null || g.trim().isEmpty) {
          _snack('Please select: ${type.typeName} → ${item.label}', 'warning');
          return false;
        }
      }
    }
    return true;
  }

  Map<String, dynamic> _buildReportPayload() {
    final vehicleDetails = <String, dynamic>{
      'make': makeCtrl.text.trim(),
      'model': modelCtrl.text.trim(),
      'gradeVariant': _resolveCtrl(gradeVariantCtrl, 'gradeVariant'),
      'engineCapacity': engineCapacityCtrl.text.trim(),
      'modelYear': _resolveCtrl(modelYearCtrl, 'modelYear'),
      'cylinderSize': _resolveCtrl(cylinderSizeCtrl, 'cylinderSize'),
      'transmission': _resolveCtrl(transmissionCtrl, 'transmission'),
      'fuelType': _resolveCtrl(fuelTypeCtrl, 'fuelType'),
      'driveTrain': _resolveCtrl(driveTrainCtrl, 'driveTrain'),
      'bodyType': _resolveCtrl(bodyTypeCtrl, 'bodyType'),
      'specs': _specsIsOther ? specsOtherCtrl.text.trim() : specsCtrl.text.trim(),
      'odometerReading': odometerCtrl.text.trim(),
      'registrationNo': registrationNoCtrl.text.trim(),
      'emiratesRegAt': _resolveCtrl(emiratesRegAtCtrl, 'emiratesRegAt'),
      'chassisNo': chassisNoCtrl.text.trim(),
      'chassisPhotoUrl': _chassisNoPhotoUrl ?? '',
      'ownershipType': _resolveCtrl(ownershipTypeCtrl, 'ownershipType'),
    };
    for (final f in _customFields.where((f) => f.section == 'vehicle_details')) {
      vehicleDetails[f.payloadKey] = _resolveCustomField(f);
    }

    final serviceWarranty = <String, dynamic>{
      'serviceHistory': _resolveValue(serviceHistory, 'serviceHistory'),
      'servicedWith': _resolveCtrl(servicedWithCtrl, 'servicedWith'),
      'lastServiceDate': lastServiceDateCtrl.text.trim(),
      'warrantyAvailable': _resolveValue(warrantyAvailable, 'warrantyAvailable'),
      'warrantyEndsIn': warrantyEndsInCtrl.text.trim(),
      'hadAccidents': _resolveValue(hadAccidents, 'hadAccidents'),
    };
    for (final f in _customFields.where((f) => f.section == 'service_warranty')) {
      serviceWarranty[f.payloadKey] = _resolveCustomField(f);
    }

    final interiorDetails = <String, dynamic>{
      'seats': _resolveCtrl(seatsCtrl, 'seats'),
      'interiorColor': _resolveCtrl(interiorColorCtrl, 'interiorColor'),
      'upholstery': _resolveCtrl(upholsteryCtrl, 'upholstery'),
      'numberOfKeys': _resolveCtrl(numberOfKeysCtrl, 'numberOfKeys'),
      'modificationDone': _resolveValue(interiorModificationDone, 'modificationDoneInterior'),
    };
    for (final f in _customFields.where((f) => f.section == 'interior_details')) {
      interiorDetails[f.payloadKey] = _resolveCustomField(f);
    }

    final exteriorDetails = <String, dynamic>{
      'exteriorColor': _resolveCtrl(exteriorColorCtrl, 'exteriorColor'),
      'doors': _resolveCtrl(doorsCtrl, 'doors'),
      'wheelSize': _wheelSizeIsOther ? wheelSizeOtherCtrl.text.trim() : wheelSizeCtrl.text.trim(),
      'wheelType': _wheelType == 'Other' ? wheelTypeOtherCtrl.text.trim() : (_wheelType ?? ''),
      'modificationDone': _resolveValue(exteriorModificationDone, 'modificationDoneExterior'),
    };
    for (final f in _customFields.where((f) => f.section == 'exterior_details')) {
      exteriorDetails[f.payloadKey] = _resolveCustomField(f);
    }

    return {
      'vehicleDetails': vehicleDetails,
      'serviceWarrantyOverview': serviceWarranty,
      'interiorDetails': interiorDetails,
      'exteriorDetails': exteriorDetails,
    };
  }

  List<Map<String, dynamic>> _buildTypesPayload() {
    final t = _selectedTemplate!;
    final out = <Map<String, dynamic>>[];

    for (var ti = 0; ti < t.types.length; ti++) {
      final type = t.types[ti];
      final items = <Map<String, dynamic>>[];

      for (var ii = 0; ii < type.checklistItems.length; ii++) {
        final item = type.checklistItems[ii];
        final key = '$ti:$ii';

        final g = _grade[key];
        final rating = _gradeToRating(g);
        final status = _gradeToStatus(g);

        final remarksText = _remarks[key]!.text.trim();

        items.add({
          'position': item.position,
          'label': item.label,
          'status': status,
          'rating': rating,
          'remarks': remarksText.isEmpty ? '' : remarksText,
          'photos': _itemPhotos[key] ?? [],
        });
      }

      final overallRemarksText = type.allowOverallRemarks ? _overallRemarks[ti]?.text.trim() : null;

      out.add({
        'typeName': type.typeName,
        'checklistItems': items,
        'overallRemarks': (overallRemarksText != null && overallRemarksText.isNotEmpty) ? overallRemarksText : '',
        'overallPhotos': _overallPhotos[ti] ?? [],
        'videos': _overallVideos[ti] ?? [],
      });
    }

    return out;
  }

  Future<void> _submit() async {
    if (_submitting) return;

    if (!_applyMakeModelToControllersNoNetwork()) return;
    if (!_validateChecklistAll()) return;

    if ((_chassisNoPhotoUrl ?? '').trim().isEmpty) {
      _snack('Please upload chassis number photo', 'warning');
      return;
    }

    setState(() => _submitting = true);

    try {
      final makeName = _makeIsOther ? otherMakeCtrl.text.trim().toUpperCase() : (selectedMake ?? '').trim().toUpperCase();

      final modelName = _modelIsOther ? otherModelCtrl.text.trim().toUpperCase() : (selectedModel ?? '').trim().toUpperCase();

      // "OTHER" make/model are saved on the inspection as typed. Vehicle
      // data is managed only in admin → Vehicle Specs, so nothing is
      // written to a separate makes/models list any more.
      makeCtrl.text = makeName;
      modelCtrl.text = modelName;

      final t = _selectedTemplate!;

      final payload = {
        'checklistTemplateId': t.id,
        'inspectionRequestId': widget.requestId,
        'inspectionDate': DateTime.now().toIso8601String(),
        // status intentionally omitted — backend assigns the correct initial
        // status on creation; see "Autoscope Backend Brief" ticket on inspection
        // status contract (previously hardcoded 'draft' here, which was a bug)
        ..._buildReportPayload(),
        'damaged_coordinates': _buildDamagedCoordinatesPayload(),
        'types': _buildTypesPayload(),
        // Make/model typed via "OTHER": the backend adds these details as a
        // PENDING row in Vehicle Specs for the admin to review and approve.
        if (_isMissingFromCatalog) 'vehicleSpecSuggestion': _buildVehicleSpecSuggestion(),
      };

      await inspectionRequestsService.submitInspection(payload);

      if (!mounted) return;
      _snack(
        widget.editMode ? 'Inspection updated and sent for approval again' : 'Inspection submitted successfully',
        'success',
      );

      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/dashboard/inspector');
      }
    } catch (e) {
      if (!mounted) return;
      _snack('Submit failed: $e', 'error');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }
}