import 'dart:async';
import 'dart:io' show File;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../data/services/api_service.dart';
import '../../data/services/device_location.dart';
import '../../data/services/push_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common_widgets.dart';
import 'leads_screen.dart' show kLeadTypeLabels;

/// Human-readable labels for plant-health conditions accepted by the backend.
const Map<String, String> kHealthConditionLabels = {
  'healthy': 'Healthy',
  'needs_attention': 'Needs Attention',
  'pest_attack': 'Pest Attack',
  'overwatering': 'Overwatering',
  'underwatering': 'Underwatering',
  'yellow_leaves': 'Yellow Leaves',
  'root_problem': 'Root Problem',
  'fungus': 'Fungus',
  'plant_dying': 'Plant Dying',
  'repotting_required': 'Repotting Required',
};

/// Human-readable labels for escalation types accepted by the backend.
const Map<String, String> kEscalationTypeLabels = {
  'customer_unavailable': 'Customer Unavailable',
  'access_problem': 'Access Problem',
  'plant_emergency': 'Plant Emergency',
  'accident_damage': 'Accident / Damage',
  'material_required': 'Material Required',
  'customer_complaint': 'Customer Complaint',
  'need_assistance': 'Need Assistance',
  'unsafe_situation': 'Unsafe Situation',
  'harassment': 'Harassment',
  'customer_misbehaviour': 'Customer Misbehaviour',
};

/// Human-readable labels for customer add-on request categories (backend enum).
const Map<String, String> kRequestCategoryLabels = {
  'flowers': 'Flowers',
  'pots_planters': 'Pots & Planters',
  'plant_stands': 'Plant Stands',
  'new_plants': 'New Plants',
  'soil_compost': 'Soil & Compost',
  'repotting': 'Repotting',
  'pest_control': 'Pest Control',
  'garden_lawn_work': 'Garden / Lawn Work',
  'balcony_terrace_setup': 'Balcony / Terrace Setup',
  'other': 'Other',
};

/// Human-readable labels for material types persisted with visit materials.
const Map<String, String> kMaterialTypeLabels = {
  'compost': 'Compost',
  'vermicompost': 'Vermicompost',
  'manure': 'Manure',
  'fertilizer': 'Fertilizer',
  'pest_control': 'Pest Control',
  'other': 'Other',
};

/// Checklist statuses accepted by the backend, with labels. 'recommended'
/// is offered on the paid pest-control treatment item.
const Map<String, String> kChecklistStatusLabels = {
  'done': 'Done',
  'not_required': 'Not Required',
  'no': 'No',
  'recommended': 'Recommended',
};

/// One overall plant-health category per visit (backend enum).
const Map<String, String> kPlantHealthCategoryLabels = {
  'excellent': 'Excellent',
  'good': 'Good',
  'needs_attention': 'Needs attention',
  'pest_disease_suspected': 'Pest / disease suspected',
  'critical': 'Critical',
  'not_assessable': 'Cannot assess',
};

String _ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class JobDetailScreen extends StatefulWidget {
  final int jobId;
  const JobDetailScreen({super.key, required this.jobId});
  @override State<JobDetailScreen> createState() => _JobDetailScreenState();
}
class _JobDetailScreenState extends State<JobDetailScreen> {
  final _api = ApiService();
  final _picker = ImagePicker();
  Map<String, dynamic>? _job;
  bool _loading = true, _acting = false;
  Timer? _locTimer, _refreshTimer, _tickTimer;
  // Wall-clock tick to drive the visit countdown. Rebuilds every second only
  // when a visit is in_progress; cancelled otherwise.
  DateTime _now = DateTime.now();
  final _otpCtrls = List.generate(4, (_) => TextEditingController());
  final _otpFocus  = List.generate(4, (_) => FocusNode());
  final _notesCtrl = TextEditingController();

  // ── Visit extras (paid extra plants / time; one-time visits only) ─────────
  List<Map<String, dynamic>> _extraRequests = [];

  // ── Customer contact attempts / no-show (status 'arrived') ────────────────
  Map<String, dynamic>? _contact;
  bool _contactBusy = false;
  StreamSubscription<Map<String, dynamic>>? _pushSub;

  // ── Visit report state ─────────────────────────────────────────────────────
  List<Map<String, dynamic>> _checklistItems = [];
  bool _checklistLoading = false, _checklistLoaded = false;
  /// { inspection_required, treatment_paid, treatment_source, addon, terms }.
  Map<String, dynamic>? _pestControl;

  /// Three-state checklist responses (visit report module): key → status.
  final Map<String, String> _checkStatus = {};
  /// Optional per-item note (especially for 'no'): key → note.
  final Map<String, String> _checkNote = {};
  /// Material details for 'done' items that collect them: key → details.
  final Map<String, Map<String, dynamic>> _checkDetails = {};
  final _nextActionCtrl = TextEditingController();
  DateTime? _nextActionDate;
  bool _checklistLocked = false;
  DateTime? _checklistSavedAt;
  bool _savedChecklistLoaded = false, _savedChecklistLoading = false;
  /// Raw saved VisitChecklistResponse — drives the read-only view once the
  /// visit is completed.
  Map<String, dynamic>? _savedChecklist;
  /// Anchors the Visit Report card so the checklist completion-gate error can
  /// scroll to it.
  final GlobalKey _visitReportKey = GlobalKey();

  /// Uploaded visit photos grouped by type ('before' | 'after' | 'problem').
  Map<String, List<Map<String, dynamic>>> _photos = {};
  /// Photos taken but not (yet) uploaded — uploading or failed (tap to retry).
  final List<_PendingPhoto> _pending = [];
  bool _reportLoading = false;
  Map<String, dynamic>? _report;

  // Supervisor is the same for every job — fetch once per app session.
  static Map<String, dynamic>? _supervisorCache;
  static bool _supervisorFetched = false;
  Map<String, dynamic>? _supervisor;

  // Fallback when GET /gardener/checklist is unreachable.
  static const _fallbackChecklist = [
    {'key': 'watering', 'label': 'Watering done', 'required': false},
    {'key': 'weeding', 'label': 'Weeding done', 'required': false},
    {'key': 'pruning', 'label': 'Pruning / trimming done', 'required': false},
    {'key': 'fertilizer', 'label': 'Fertilizer applied', 'required': false},
    {'key': 'pest_check', 'label': 'Pest check done', 'required': false},
    {'key': 'cleanup', 'label': 'Garden cleaned up', 'required': false},
  ];

  String get _status => _job?['status'] as String? ?? '';

  @override
  void initState() {
    super.initState();
    _load();
    _loadSupervisor();
    _refreshTimer = Timer.periodic(const Duration(seconds: 15), (_) => _load(quiet: true));
    _pushSub = PushService.instance.foregroundMessages.listen(_onPush);
  }

  /// Visit-extra pushes for this booking refresh the job; a paid extra also
  /// shows the instruction and the new end time.
  void _onPush(Map<String, dynamic> data) {
    if (int.tryParse('${data['booking_id']}') != widget.jobId || !mounted) return;
    final type = '${data['type'] ?? ''}';
    if (!type.startsWith('visit_extra_')) return;
    _load(quiet: true);
    if (type == 'visit_extra_paid') {
      final plants = int.tryParse('${data['extra_plants'] ?? 0}') ?? 0;
      final minutes = int.tryParse('${data['minutes'] ?? 0}') ?? 0;
      final end = DateTime.tryParse('${data['new_planned_end_at'] ?? ''}')?.toLocal();
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text('Customer paid for extras', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
          content: Text(
            '${_extraInstruction(plants, minutes)}'
            '${end != null ? '\nVisit now ends at ${TimeOfDay.fromDateTime(end).format(ctx)}.' : ''}',
            style: GoogleFonts.poppins(fontSize: 14, color: AppColors.text2, height: 1.5),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      );
    } else {
      showAppToast(context, type == 'visit_extra_declined'
          ? 'The customer declined your extra request.'
          : 'Your extra request expired without payment.', isError: true);
    }
  }

  bool get _isOneTime => _job?['booking_type']?.toString() == 'ondemand';

  /// Paid extras on the booking, in order (GET /bookings/:id extras[]).
  List<Map<String, dynamic>> get _paidExtras {
    final raw = _job?['extras'];
    return raw is List ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : [];
  }

  static String _extraInstruction(int plants, int minutes) =>
      [if (plants > 0) '+$plants plant${plants == 1 ? '' : 's'}', if (minutes > 0) '+$minutes min'].join(', ');

  Future<void> _loadExtraRequests() async {
    try {
      final list = await _api.getVisitExtras(widget.jobId);
      if (mounted) setState(() => _extraRequests = list);
    } catch (_) {/* card shows what the booking has */}
  }

  Future<void> _openExtraRequestSheet() async {
    final sent = await _openSheet<bool>(_VisitExtraSheet(bookingId: widget.jobId));
    if (sent == true && mounted) _loadExtraRequests();
  }

  @override
  void dispose() {
    _locTimer?.cancel();
    _refreshTimer?.cancel();
    _tickTimer?.cancel();
    _pushSub?.cancel();
    for (final c in _otpCtrls) c.dispose();
    for (final f in _otpFocus) f.dispose();
    _notesCtrl.dispose();
    _nextActionCtrl.dispose();
    super.dispose();
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Visit countdown — starts ticking when status is `in_progress` (OTP verified).
  // Reads zone-configured `ondemand_visit_minutes` from the booking's geofence,
  // adds any customer-purchased `extra_time_minutes`. Falls back to 60 min.
  // ───────────────────────────────────────────────────────────────────────────
  void _manageTickTimer() {
    final ticking = _status == 'in_progress' || _status == 'arrived';
    if (ticking && _tickTimer == null) {
      _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _now = DateTime.now());
      });
    } else if (!ticking && _tickTimer != null) {
      _tickTimer?.cancel();
      _tickTimer = null;
    }
  }

  DateTime? get _visitStartedAt {
    final raw = _job?['started_at'] ?? _job?['otp_verified_at'];
    if (raw is String && raw.isNotEmpty) return DateTime.tryParse(raw)?.toLocal();
    return null;
  }

  /// Visit length including paid extra time: the server's visit_minutes_total
  /// (zone visit minutes + paid extras); older servers fall back to the zone
  /// minutes + extra_time_minutes.
  int get _visitAllowedMinutes {
    final total = int.tryParse('${_job?['visit_minutes_total'] ?? ''}');
    if (total != null && total > 0) return total;
    final gf = _job?['geofenceRef'];
    int base = 60;
    if (gf is Map && gf['visit_minutes'] != null) {
      base = int.tryParse(gf['visit_minutes'].toString()) ?? 60;
    }
    final extra = int.tryParse((_job?['extra_time_minutes'] ?? 0).toString()) ?? 0;
    return base + extra;
  }

  DateTime? get _plannedEndAt {
    final raw = _job?['planned_end_at'];
    return raw is String && raw.isNotEmpty ? DateTime.tryParse(raw)?.toLocal() : null;
  }

  Future<void> _load({bool quiet = false}) async {
    if (!quiet) setState(() => _loading = true);
    try {
      final res = await _api.getJobDetail(widget.jobId);
      if (mounted) setState(() { _job = res is Map<String,dynamic> ? res : {}; _loading = false; });
      _manageLocation();
      _manageTickTimer();
      // Once the visit becomes actionable, pull the checklist + report.
      if (['arrived', 'in_progress'].contains(_status)) {
        if (!_checklistLoaded && !_checklistLoading) _loadChecklist();
        if (_report == null && !_reportLoading) _loadReport();
        if (_isOneTime) _loadExtraRequests();
      }
      if (_status == 'arrived') _loadContact();
      // Restore any saved checklist response (upserts survive app restarts);
      // once completed it also feeds the read-only checklist card.
      if (['arrived', 'in_progress', 'completed'].contains(_status) &&
          !_savedChecklistLoaded && !_savedChecklistLoading) {
        _loadSavedChecklist();
      }
    } catch (_) {
      if (mounted && !quiet) setState(() => _loading = false);
    }
  }

  Future<void> _loadSupervisor() async {
    if (_supervisorFetched) {
      _supervisor = _supervisorCache;
      return;
    }
    try {
      final res = await _api.getSupervisor();
      _supervisorCache = res;
      _supervisorFetched = true;
      if (mounted) setState(() => _supervisor = res);
    } catch (_) {/* row simply stays hidden */}
  }

  Future<void> _loadChecklist() async {
    _checklistLoading = true;
    try {
      final type = _job?['booking_type']?.toString() == 'subscription' ? 'subscription' : 'ondemand';
      final res = await _api.getChecklist(bookingId: widget.jobId, serviceType: type);
      final raw = res['items'];
      final items = raw is List
          ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      if (mounted) setState(() {
        _checklistItems = items.isNotEmpty ? items : List<Map<String, dynamic>>.from(_fallbackChecklist);
        _pestControl = res['pest_control'] is Map ? Map<String, dynamic>.from(res['pest_control']) : null;
        _checklistLoaded = true;
      });
    } catch (_) {
      if (mounted && _checklistItems.isEmpty) {
        setState(() => _checklistItems = List<Map<String, dynamic>>.from(_fallbackChecklist));
      }
    } finally {
      _checklistLoading = false;
    }
  }

  /// Pulls the saved VisitChecklistResponse (if any) from the full report and
  /// hydrates the three-state selections, notes and next-action fields.
  Future<void> _loadSavedChecklist() async {
    _savedChecklistLoading = true;
    try {
      final full = await _api.getFullVisitReport(widget.jobId);
      final saved = full['checklist'];
      if (!mounted) return;
      setState(() {
        _savedChecklistLoaded = true;
        if (saved is! Map) return;
        _savedChecklist = Map<String, dynamic>.from(saved);
        _checklistLocked = saved['locked'] == true;
        for (final it in (saved['items'] as List? ?? [])) {
          if (it is! Map) continue;
          final key = it['key']?.toString() ?? '';
          if (key.isEmpty) continue;
          final status = it['status']?.toString();
          if (kChecklistStatusLabels.containsKey(status)) _checkStatus[key] = status!;
          final note = it['note']?.toString();
          if (note != null && note.isNotEmpty) _checkNote[key] = note;
          if (it['details'] is Map) _checkDetails[key] = Map<String, dynamic>.from(it['details']);
        }
        final na = saved['next_action']?.toString();
        if (na != null && na.isNotEmpty) _nextActionCtrl.text = na;
        _nextActionDate = DateTime.tryParse(saved['next_action_date']?.toString() ?? '');
        _checklistSavedAt = DateTime.tryParse(saved['submitted_at']?.toString() ?? '');
      });
    } catch (_) {/* checklist simply starts empty */} finally {
      _savedChecklistLoading = false;
    }
  }

  String _checklistLabelFor(String key) {
    for (final it in _checklistItems) {
      if ((it['key'] ?? '').toString() == key) return (it['label'] ?? key).toString();
    }
    return key;
  }

  /// PUT the checklist (upsert — saving repeatedly is fine). Returns true on
  /// success so the sheet can close; a 403 means an admin locked the report.
  Future<bool> _saveChecklist() async {
    final template = _checklistItems.isNotEmpty
        ? _checklistItems
        : List<Map<String, dynamic>>.from(_fallbackChecklist);
    final items = <Map<String, dynamic>>[];
    for (final it in template) {
      final key = (it['key'] ?? it['label'] ?? '').toString();
      final status = _checkStatus[key];
      if (key.isEmpty || status == null) continue;
      final note = (_checkNote[key] ?? '').trim();
      final details = it['details'] == true && status == 'done'
          ? (Map<String, dynamic>.from(_checkDetails[key] ?? const {})..removeWhere((_, v) => v == null || '$v'.trim().isEmpty))
          : const <String, dynamic>{};
      items.add({
        'key': key,
        'label': (it['label'] ?? key).toString(),
        'status': status,
        if (note.isNotEmpty) 'note': note,
        if (details.isNotEmpty) 'details': {
          ...details,
          if (it['material_type'] != null && details['material_type'] == null) 'material_type': it['material_type'],
        },
      });
    }
    if (items.isEmpty) {
      showAppToast(context, 'Mark at least one task first', isError: true);
      return false;
    }
    try {
      final saved = await _api.saveVisitChecklist(
        widget.jobId,
        items: items,
        nextAction: _nextActionCtrl.text.trim(),
        nextActionDate: _nextActionDate != null ? _ymd(_nextActionDate!) : null,
      );
      if (mounted) setState(() {
        _checklistSavedAt = DateTime.now();
        if (saved.isNotEmpty) _savedChecklist = saved;
      });
      return true;
    } on ApiException catch (e) {
      if (mounted) {
        // 403: "This report is locked. Ask your supervisor to reopen it."
        if (e.statusCode == 403) setState(() => _checklistLocked = true);
        showAppToast(context, e.message, isError: true);
      }
      return false;
    } catch (_) {
      if (mounted) showAppToast(context, 'Could not save the checklist', isError: true);
      return false;
    }
  }

  Future<void> _loadReport() async {
    _reportLoading = true;
    try {
      final res = await _api.getVisitReport(widget.jobId);
      if (mounted) setState(() {
        _report = res;
        final grouped = <String, List<Map<String, dynamic>>>{};
        for (final p in (res['photos'] as List? ?? [])) {
          if (p is! Map) continue;
          final t = p['type']?.toString() ?? 'before';
          (grouped[t] ??= []).add(Map<String, dynamic>.from(p));
        }
        _photos = grouped;
      });
    } catch (_) {/* keep whatever we had */} finally {
      _reportLoading = false;
    }
  }

  Future<void> _manageLocation() async {
    final active = ['en_route','arrived','in_progress'].contains(_status);
    if (active && _locTimer == null) {
      // Permission check
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever || permission == LocationPermission.denied) {
        _reportGps('denied');
        if (mounted) showAppToast(context, 'Location permission is required for tracking', isError: true);
        return;
      }

      _locTimer = Timer.periodic(const Duration(seconds: 30), (_) async {
        final fix = await currentFix();
        if (fix.position == null) {
          if (fix.problem == GpsProblem.off) _reportGps('off');
          if (fix.problem == GpsProblem.denied) _reportGps('denied');
          return;
        }
        if (_gpsReported != null) _reportGps('on');
        try {
          await _api.updateLocation(fix.latitude!, fix.longitude!,
              bookingId: widget.jobId, accuracyM: fix.accuracy, speedMps: fix.speed,
              isMocked: fix.isMocked, recordedAt: fix.position!.timestamp);
        } catch (_) {}
      });
    } else if (!active) {
      _locTimer?.cancel(); _locTimer = null;
    }
  }

  /// Last GPS problem told to ops for this visit (null = none reported).
  String? _gpsReported;

  /// Tells ops GPS is off/denied (the visit goes to manual review) or back
  /// on — once per change.
  void _reportGps(String status) {
    if (_gpsReported == status || (status == 'on' && _gpsReported == null)) return;
    _gpsReported = status == 'on' ? null : status;
    _api.reportGpsStatus(widget.jobId, status).catchError((_) {});
  }

  /// Best-effort current GPS fix (reports off/denied GPS to ops).
  Future<GpsFix> _fix() async {
    final fix = await currentFix();
    if (fix.problem == GpsProblem.off) _reportGps('off');
    if (fix.problem == GpsProblem.denied) _reportGps('denied');
    return fix;
  }

  Future<void> _updateStatus(String newStatus) async {
    setState(() => _acting = true);
    HapticFeedback.mediumImpact();
    // Send current GPS with 'arrived' (and 'completed' — see _completeJob).
    final GpsFix? fix = newStatus == 'arrived' ? await _fix() : null;
    try {
      await _api.updateBookingStatus(
        bookingId: widget.jobId, status: newStatus,
        latitude: fix?.latitude, longitude: fix?.longitude, accuracyM: fix?.accuracy,
      );
      await _load(quiet: true);
      if (mounted) showAppToast(context,
        newStatus == 'en_route' ? 'Journey started! Location tracking active' :
        newStatus == 'arrived'  ? 'Arrived! Ask the customer for the OTP to start service.' :
        newStatus == 'completed'? 'Job completed! Great work' : 'Status updated',
        isSuccess: true);
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message, isError: true);
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  // ── CUSTOMER CONTACT / NO-SHOW (policy 4.4) ────────────────────────────────
  Future<void> _loadContact() async {
    try {
      final c = await _api.getContactAttempts(widget.jobId);
      if (mounted) setState(() => _contact = c);
    } catch (_) {/* panel shows what it had */}
  }

  Future<void> _logAttempt(String channel) async {
    if (channel == 'call') _callCustomer();
    setState(() => _contactBusy = true);
    try {
      await _api.logContactAttempt(widget.jobId, channel: channel);
      await _loadContact();
      if (mounted) showAppToast(context, 'Contact attempt logged');
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message, isError: true);
    } finally {
      if (mounted) setState(() => _contactBusy = false);
    }
  }

  Future<void> _markNoShow() async {
    final noteCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Customer not available?', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('The visit closes as "customer not available" and the customer is told to reschedule.',
              style: GoogleFonts.poppins(fontSize: 13, color: AppColors.textMuted)),
          const SizedBox(height: 12),
          TextField(controller: noteCtrl, maxLines: 2, decoration: const InputDecoration(hintText: 'Note (optional)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Back')),
          TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirm', style: TextStyle(color: AppColors.error, fontWeight: FontWeight.w700))),
        ],
      ),
    );
    final note = noteCtrl.text;
    noteCtrl.dispose();
    if (ok != true || !mounted) return;
    setState(() => _acting = true);
    HapticFeedback.heavyImpact();
    try {
      final r = await _api.markCustomerNoShow(widget.jobId, note: note);
      await _load(quiet: true);
      if (mounted) showAppToast(context, '${r['message'] ?? 'Marked customer not available'}');
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message, isError: true);
      _loadContact();
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  /// Cancel an accepted job (dispatch policy: reason mandatory, no fee
  /// deducted, backend re-dispatches and counts monthly warnings).
  Future<void> _cancelJob() async {
    final ask = await _askCancelReason();
    if (ask == null || !mounted) return;
    setState(() => _acting = true);
    HapticFeedback.heavyImpact();
    try {
      final r = await _api.cancelJob(widget.jobId, ask.$1, emergency: ask.$2);
      if (!mounted) return;
      final d = r['data'] is Map ? Map<String, dynamic>.from(r['data']) : <String, dynamic>{};
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text('Job cancelled', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${r['message'] ?? 'The job goes to another gardener. No fee is deducted.'}',
                style: GoogleFonts.poppins(fontSize: 13, color: AppColors.text2, height: 1.5)),
            const SizedBox(height: 10),
            if (d['cancellations_this_month'] != null)
              Text('Cancellations this month: ${d['cancellations_this_month']}',
                  style: GoogleFonts.poppins(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.text)),
            if (d['counted'] == false)
              Text('This one is not counted.', style: GoogleFonts.poppins(fontSize: 12, color: AppColors.success)),
            if (d['emergency_claimed'] == true)
              Text('Ops will verify the emergency; a verified emergency is not counted.',
                  style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted)),
            if (d['offers_paused'] == true)
              Text('New offers are paused until ops reviews your cancellations.',
                  style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.error)),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      );
      if (mounted) Navigator.of(context).pop(); // job is no longer this gardener's
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message, isError: true);
    } catch (_) {
      if (mounted) showAppToast(context, 'Could not cancel. Please try again.', isError: true);
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  /// Bottom sheet with a mandatory reason and an emergency flag. Returns
  /// (reason, emergency) or null on dismiss.
  Future<(String, bool)?> _askCancelReason() {
    final ctrl = TextEditingController();
    var emergency = false;
    return showModalBottomSheet<(String, bool)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) => Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 16 + MediaQuery.of(ctx).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Cancel this job?',
              style: GoogleFonts.poppins(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.text)),
          const SizedBox(height: 4),
          Text('No fee is deducted, but the job goes to another gardener and repeated cancellations lead to an ops review.',
              style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted, height: 1.4)),
          const SizedBox(height: 16),
          TextField(
            controller: ctrl,
            maxLines: 2,
            style: GoogleFonts.poppins(fontSize: 13),
            decoration: InputDecoration(
              hintText: 'Why are you cancelling? (required)',
              hintStyle: GoogleFonts.poppins(fontSize: 13, color: AppColors.textFaint),
              filled: true,
              fillColor: AppColors.bgSubtle,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
            ),
          ),
          CheckboxListTile(
            value: emergency,
            onChanged: (v) => setSheet(() => emergency = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: AppColors.forest,
            title: Text('This is an emergency', style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w600)),
            subtitle: Text('Ops verifies it; a verified emergency is not counted.',
                style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
          ),
          const SizedBox(height: 8),
          GkmButton(label: 'Cancel Job', danger: true, onTap: () {
            final r = ctrl.text.trim();
            if (r.isEmpty) {
              showAppToast(ctx, 'Please enter a reason', isError: true);
              return;
            }
            Navigator.pop(ctx, (r, emergency));
          }),
          const SizedBox(height: 8),
          GkmButton(label: 'Keep the job', outline: true, onTap: () => Navigator.pop(ctx)),
        ]),
      )),
    );
  }

  void _callCustomer() {
    final phone = _job?['customer']?['phone']?.toString();
    if (phone == null || phone.isEmpty) return;
    launchUrl(Uri.parse('tel:$phone'), mode: LaunchMode.externalApplication);
  }

  void _callSupervisor() {
    final phone = _supervisor?['phone']?.toString();
    if (phone == null || phone.isEmpty) return;
    launchUrl(Uri.parse('tel:$phone'), mode: LaunchMode.externalApplication);
  }

  Future<void> _verifyOtp() async {
    final otp = _otpCtrls.map((c) => c.text).join();
    if (otp.length < 4) return;
    if ((_photos['before']?.length ?? 0) < 1) {
      showAppToast(context, 'Take at least one Before photo before starting work', isError: true);
      return;
    }
    setState(() => _acting = true);
    final fix = await _fix();
    try {
      await _api.verifyVisitOtp(widget.jobId, otp,
          latitude: fix.latitude, longitude: fix.longitude, accuracyM: fix.accuracy);
      await _load(quiet: true);
      if (mounted) showAppToast(context, 'OTP verified! Visit started', isSuccess: true);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _acting = false);
        for (final c in _otpCtrls) c.clear();
        _otpFocus[0].requestFocus();
        showAppToast(context, e.message, isError: true);
      }
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _completeJob() async {
    if ((_photos['before']?.length ?? 0) < 1) {
      showAppToast(context, 'Take at least one Before photo first', isError: true);
      return;
    }
    if ((_photos['after']?.length ?? 0) < 1) {
      showAppToast(context, 'Take at least one After photo before completing', isError: true);
      return;
    }
    setState(() => _acting = true);
    final fix = await _fix();
    // Legacy checklist_done field: labels of the tasks marked Done.
    final checklistDone = _checkStatus.entries
        .where((e) => e.value == 'done')
        .map((e) => _checklistLabelFor(e.key))
        .toList();
    try {
      await _api.updateBookingStatus(
        bookingId: widget.jobId, status: 'completed',
        notes: _notesCtrl.text.isNotEmpty ? _notesCtrl.text : null,
        checklistDone: checklistDone,
        latitude: fix.latitude, longitude: fix.longitude, accuracyM: fix.accuracy,
      );
      await _load(quiet: true);
      if (mounted) showAppToast(context, 'Job completed! Excellent work', isSuccess: true);
    } on ApiException catch (e) {
      // Server may 400 with "After photo is required…" or "Complete the visit
      // checklist before finishing the visit" — surface its message.
      if (mounted) {
        showAppToast(context, e.message, isError: true);
        if (e.statusCode == 400 && e.message.toLowerCase().contains('checklist')) {
          _scrollToChecklist();
        }
      }
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  /// Completion-gate helper: brings the Visit Report card into view and opens
  /// the checklist sheet so the gardener can finish it.
  void _scrollToChecklist() {
    final ctx = _visitReportKey.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx,
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOutCubic, alignment: 0.1);
    }
    _openChecklistSheet();
  }

  // ── VISIT PHOTOS ──────────────────────────────────────────────────────────
  int _photoCount(String type) =>
      (_photos[type]?.length ?? 0) + _pending.where((p) => p.type == type).length;

  Future<void> _addVisitPhoto(String type) async {
    if (_photoCount(type) >= 10) {
      showAppToast(context, 'Maximum 10 $type photos allowed', isError: true);
      return;
    }
    final f = await _picker.pickImage(source: ImageSource.camera, imageQuality: 80);
    if (f == null || !mounted) return;
    final p = _PendingPhoto(f, type);
    setState(() => _pending.add(p));
    await _uploadPendingPhoto(p);
  }

  Future<void> _uploadPendingPhoto(_PendingPhoto p) async {
    if (mounted) setState(() { p.uploading = true; p.failed = false; });
    final fix = await _fix();
    try {
      final created = await _api.uploadVisitPhoto(
        bookingId: widget.jobId, photo: p.file, type: p.type,
        latitude: fix.latitude, longitude: fix.longitude, accuracyM: fix.accuracy,
        takenAt: p.takenAt,
      );
      if (!mounted) return;
      setState(() {
        _pending.remove(p);
        (_photos[p.type] ??= []).add(created);
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() { p.uploading = false; p.failed = true; });
      showAppToast(context, e.message, isError: true);
    } catch (_) {
      if (!mounted) return;
      setState(() { p.uploading = false; p.failed = true; });
      showAppToast(context, 'Photo upload failed — tap the photo to retry', isError: true);
    }
  }

  Future<void> _deletePhoto(Map<String, dynamic> photo) async {
    final id = int.tryParse('${photo['id']}');
    if (id == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Remove this photo?', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Remove', style: TextStyle(color: AppColors.error, fontWeight: FontWeight.w700))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _api.deleteVisitPhoto(widget.jobId, id);
      if (!mounted) return;
      setState(() { for (final l in _photos.values) { l.removeWhere((p) => '${p['id']}' == '$id'); } });
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message, isError: true);
    }
  }

  Future<void> _openMaps() async {
    final lat = _job?['service_latitude'];
    final lng = _job?['service_longitude'];
    final addr = _job?['service_address'];
    final uri = lat != null && lng != null
        ? Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$lat,$lng')
        : Uri.parse('https://www.google.com/maps/search/${Uri.encodeComponent(addr ?? '')}');
    if (await canLaunchUrl(uri)) launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  // ── BOTTOM SHEETS ─────────────────────────────────────────────────────────
  Future<T?> _openSheet<T>(Widget sheet) => showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => sheet,
      );

  Future<void> _openChecklistSheet() async {
    if (!_checklistLoaded && !_checklistLoading) await _loadChecklist();
    if (!mounted) return;
    final saved = await _openSheet<bool>(_ChecklistSheet(
      items: _checklistItems.isNotEmpty ? _checklistItems : List<Map<String, dynamic>>.from(_fallbackChecklist),
      statuses: _checkStatus,
      notes: _checkNote,
      details: _checkDetails,
      pestControl: _pestControl,
      nextActionCtrl: _nextActionCtrl,
      nextActionDate: _nextActionDate,
      onNextActionDate: (d) => _nextActionDate = d,
      readOnly: _checklistLocked || _status == 'completed',
      lockedByAdmin: _checklistLocked,
      onSave: _saveChecklist,
    ));
    if (saved == true && mounted) showAppToast(context, 'Checklist saved', isSuccess: true);
    if (mounted) setState(() {}); // reflect selections on the report row
  }

  Future<void> _openRequestSheet() async {
    final submitted = await _openSheet<bool>(_CustomerRequestSheet(bookingId: widget.jobId));
    if (submitted == true && mounted) {
      showAppToast(context, 'Request recorded for the ops team', isSuccess: true);
    }
  }

  Future<void> _openHealthSheet() async {
    final submitted = await _openSheet<bool>(_HealthSheet(bookingId: widget.jobId));
    if (submitted == true && mounted) {
      showAppToast(context, 'Plant health report saved', isSuccess: true);
      _loadReport();
    }
  }

  Future<void> _openMaterialsSheet() async {
    final submitted = await _openSheet<bool>(_MaterialsSheet(bookingId: widget.jobId));
    if (submitted == true && mounted) {
      showAppToast(context, 'Materials recorded', isSuccess: true);
      _loadReport();
    }
  }

  Future<void> _openLeadSheet() async {
    final submitted = await _openSheet<bool>(_LeadSheet(bookingId: widget.jobId));
    if (submitted == true && mounted) {
      showAppToast(context, 'Sent to supervisor for approval', isSuccess: true);
    }
  }

  Future<void> _openEscalationSheet() async {
    final submitted = await _openSheet<bool>(_EscalationSheet(bookingId: widget.jobId));
    if (submitted == true && mounted) {
      showAppToast(context, 'Issue reported to your supervisor', isSuccess: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(backgroundColor: AppColors.bg, body: Center(child: CircularProgressIndicator(color: AppColors.forest)));
    if (_job == null) return Scaffold(appBar: AppBar(backgroundColor: AppColors.forest), body: const EmptyState(title: 'Job not found', subtitle: 'This job may have been cancelled'));

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: CustomScrollView(slivers: [
        // ── HEADER ────────────────────────────────────────────────────────
        SliverToBoxAdapter(child: GradientHeader(
          bottomPadding: 52,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            GestureDetector(
              onTap: () => Navigator.pop(context),
              child: Row(children: [
                const Icon(Icons.arrow_back_ios_rounded, size: 16, color: Colors.white70),
                const SizedBox(width: 4),
                Text('Jobs', style: GoogleFonts.poppins(fontSize: 13, color: Colors.white70)),
              ]),
            ),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_job!['booking_number']?.toString() ?? '#${_job!['id']}',
                  style: GoogleFonts.poppins(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white)),
                const SizedBox(height: 6),
                Row(children: [
                  StatusBadge(_status),
                  if (['en_route','arrived','in_progress'].contains(_status)) ...[
                    const SizedBox(width: 10),
                    const LiveIndicator(),
                  ],
                ]),
              ])),
              GestureDetector(
                onTap: _openMaps,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(color: Colors.white.withOpacity(0.12), borderRadius: BorderRadius.circular(99), border: Border.all(color: Colors.white24)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.navigation_rounded, size: 15, color: Colors.white),
                    const SizedBox(width: 6),
                    Text('Navigate', style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                  ]),
                ),
              ),
            ]),
          ]),
        )),

        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
          sliver: SliverList(delegate: SliverChildListDelegate([
            // ── JOB INFO CARD ────────────────────────────────────────────
            PremiumCard(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('JOB DETAILS', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 1)),
              const SizedBox(height: 14),
              InfoRow(icon: Icons.location_on_rounded, label: 'ADDRESS', value: _job!['service_address'] ?? '—'),
              // Customer row with call button
              Row(children: [
                Expanded(child: InfoRow(icon: Icons.person_rounded, label: 'CUSTOMER', value: _job!['customer']?['name'] ?? '—')),
                if (_job!['customer']?['phone'] != null)
                  GestureDetector(
                    onTap: _callCustomer,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: AppColors.success.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(color: AppColors.success.withOpacity(0.3)),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.call_rounded, size: 13, color: AppColors.success),
                        const SizedBox(width: 5),
                        Text('Call', style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.success)),
                      ]),
                    ),
                  ),
              ]),
              InfoRow(icon: Icons.access_time_rounded, label: 'TIME', value: _job!['scheduled_time'] ?? 'Flexible'),
              InfoRow(icon: Icons.local_florist_rounded, label: 'PLANTS', value: '${_job!['plant_count'] ?? '?'} plants'),
              if (_job!['customer_notes'] != null && _job!['customer_notes'].toString().isNotEmpty)
                InfoRow(icon: Icons.sticky_note_2_outlined, label: 'NOTES', value: _job!['customer_notes'].toString()),
            ])).animate().fadeIn(duration: 300.ms).slideY(begin: 0.1, end: 0),

            const SizedBox(height: 12),

            // ── ADD-ONS ──────────────────────────────────────────────────
            if ((_job!['addons'] as List? ?? []).isNotEmpty) ...[
              PremiumCard(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('ADD-ONS', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 1)),
                const SizedBox(height: 12),
                ...(_job!['addons'] as List).map((a) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(children: [
                    const Icon(Icons.add_circle_outline_rounded, size: 16, color: AppColors.forest),
                    const SizedBox(width: 8),
                    Text(a['addon']?['name'] ?? a['name'] ?? '—', style: GoogleFonts.poppins(fontSize: 14, color: AppColors.text2)),
                  ]),
                )),
              ])).animate().fadeIn(delay: 50.ms),
              const SizedBox(height: 12),
            ],

            // ── PHOTOS (arrived: before only · in_progress: all types) ───
            if (['arrived', 'in_progress'].contains(_status)) ...[
              _buildPhotosCard(),
              const SizedBox(height: 12),
            ],

            // ── OTP SECTION (only once gardener has physically arrived) ──
            if (_status == 'arrived') ...[
              _buildOtpSection(),
              const SizedBox(height: 12),
            ],

            // ── VISIT COUNTDOWN TIMER ────────────────────────────────────
            if (_status == 'in_progress') ...[
              _buildVisitTimer(),
              const SizedBox(height: 12),
            ],

            // ── VISIT EXTRAS (one-time visits only) ──────────────────────
            if (_isOneTime && (['arrived', 'in_progress'].contains(_status) || _paidExtras.isNotEmpty)) ...[
              _buildExtrasCard(),
              const SizedBox(height: 12),
            ],

            // ── VISIT REPORT ─────────────────────────────────────────────
            if (_status == 'in_progress') ...[
              _buildVisitReport(),
              const SizedBox(height: 12),
            ],

            // ── COMPLETE JOB FORM ────────────────────────────────────────
            if (_status == 'in_progress') ...[
              _buildCompleteForm(),
              const SizedBox(height: 12),
            ],

            // ── CHECKLIST (read-only once the visit is completed) ────────
            if (_status == 'completed' && _savedChecklist != null) ...[
              _buildCompletedChecklist(),
              const SizedBox(height: 12),
            ],

            // ── ACTION BUTTONS ───────────────────────────────────────────
            if (_status == 'assigned') ...[
              GkmButton(label: 'Start Journey', icon: Icons.directions_run_rounded, loading: _acting, onTap: () => _updateStatus('en_route'), color: AppColors.info),
              const SizedBox(height: 12),
            ],
            if (_status == 'en_route') ...[
              GkmButton(label: 'Mark Arrived', icon: Icons.location_on_rounded, loading: _acting, onTap: () => _updateStatus('arrived'), color: AppColors.warning),
              const SizedBox(height: 12),
            ],
            // Cancel an accepted job before starting it. No fee is deducted,
            // but the backend counts monthly warnings (ops review on the 3rd).
            if (_status == 'assigned' || _status == 'en_route') ...[
              GkmButton(
                label: 'Cancel Job',
                icon: Icons.close_rounded,
                outline: true,
                danger: true,
                loading: _acting,
                onTap: _cancelJob,
              ),
              const SizedBox(height: 12),
            ],
            // Customer not answering: log contact attempts, wait, then mark
            // the customer not available (only after arriving).
            if (_status == 'arrived') ...[
              _buildContactPanel(),
              const SizedBox(height: 12),
            ],

            // ── RATING RECEIVED ──────────────────────────────────────────
            if (_job!['rating'] != null) ...[
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [AppColors.gold.withOpacity(0.15), AppColors.gold.withOpacity(0.05)]),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.gold.withOpacity(0.3)),
                ),
                child: Row(children: [
                  const Icon(Icons.star_rounded, color: AppColors.gold, size: 28),
                  const SizedBox(width: 12),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${_job!['rating']}/5 stars received', style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text)),
                    if (_job!['review'] != null && _job!['review'].toString().isNotEmpty)
                      Padding(padding: const EdgeInsets.only(top: 4),
                        child: Text('"${_job!['review']}"', style: GoogleFonts.poppins(fontSize: 13, color: AppColors.textMuted, fontStyle: FontStyle.italic))),
                  ])),
                ]),
              ).animate().fadeIn(delay: 200.ms),
            ],
          ])),
        ),
      ]),
    );
  }

  Widget _buildVisitTimer() {
    final startedAt = _visitStartedAt;
    final allowedMinutes = _visitAllowedMinutes;
    final plannedEnd = _plannedEndAt;
    final elapsed = startedAt == null ? Duration.zero : _now.difference(startedAt);
    final total = Duration(minutes: allowedMinutes);
    // The server's planned end already includes paid extra time.
    final remaining = plannedEnd != null ? plannedEnd.difference(_now) : total - elapsed;
    final overtime = remaining.isNegative;
    final progress = startedAt == null
        ? 0.0
        : (elapsed.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);

    Duration display = overtime ? -remaining : (remaining.isNegative ? Duration.zero : remaining);
    final mm = display.inMinutes.toString().padLeft(2, '0');
    final ss = (display.inSeconds % 60).toString().padLeft(2, '0');

    final accent = overtime
        ? AppColors.error
        : (remaining.inMinutes < 10 ? AppColors.warning : AppColors.success);

    final extraMinutes = _paidExtras.isNotEmpty
        ? _paidExtras.fold<int>(0, (s, e) => s + (int.tryParse('${e['minutes'] ?? 0}') ?? 0))
        : int.tryParse((_job?['extra_time_minutes'] ?? 0).toString()) ?? 0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [accent.withOpacity(0.10), accent.withOpacity(0.02)]),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accent.withOpacity(0.30)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(overtime ? Icons.alarm_rounded : Icons.timer_rounded, color: accent, size: 18),
          const SizedBox(width: 8),
          Text(overtime ? 'OVERTIME' : 'VISIT TIMER',
              style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: accent, letterSpacing: 1)),
          const Spacer(),
          Text('Allowed: ${allowedMinutes} min',
              style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textMuted)),
        ]),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(overtime ? '+$mm:$ss' : '$mm:$ss',
              style: GoogleFonts.poppins(fontSize: 42, fontWeight: FontWeight.w900, color: accent, height: 1, letterSpacing: -1)),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(overtime ? 'over' : 'remaining',
                style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.text2)),
          ),
        ]),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            backgroundColor: accent.withOpacity(0.12),
            valueColor: AlwaysStoppedAnimation<Color>(accent),
          ),
        ),
        if (extraMinutes > 0) ...[
          const SizedBox(height: 10),
          Row(children: [
            const Icon(Icons.add_circle_outline_rounded, size: 13, color: AppColors.forest),
            const SizedBox(width: 6),
            Text('Includes $extraMinutes min paid extra time',
                style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.forest)),
          ]),
        ],
        if (startedAt != null || plannedEnd != null) ...[
          const SizedBox(height: 6),
          Text([
            if (startedAt != null) 'Started at ${TimeOfDay.fromDateTime(startedAt).format(context)}',
            if (plannedEnd != null) 'ends at ${TimeOfDay.fromDateTime(plannedEnd).format(context)}',
          ].join(' · '),
              style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
        ],
      ]),
    );
  }

  // ── CUSTOMER CONTACT PANEL ────────────────────────────────────────────────
  Widget _buildContactPanel() {
    final c = _contact ?? const <String, dynamic>{};
    final logged = toNumber(c['attempts_logged']).toInt();
    final required = toNumber(c['attempts_required']).toInt();
    final waitUntil = DateTime.tryParse('${c['wait_until'] ?? ''}')?.toLocal();
    final left = waitUntil?.difference(_now);
    final waiting = left != null && !left.isNegative;
    final attempts = (c['attempts'] as List? ?? const []).whereType<Map>().toList();
    final canMark = c['can_mark_no_show'] == true || (!waiting && waitUntil != null && required > 0 && logged >= required);
    const channels = [
      ('call', 'Call', Icons.call_rounded),
      ('whatsapp', 'WhatsApp', Icons.chat_rounded),
      ('sms', 'SMS', Icons.sms_rounded),
      ('doorbell', 'Doorbell', Icons.doorbell_rounded),
    ];
    final hasPhone = (_job?['customer']?['phone'] ?? '').toString().isNotEmpty;
    return PremiumCard(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.person_search_rounded, size: 20, color: AppColors.warning),
          const SizedBox(width: 10),
          Expanded(child: Text('Customer not answering?',
              style: GoogleFonts.poppins(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.text))),
        ]),
        const SizedBox(height: 6),
        Text(
          _contact == null
              ? 'Log each attempt to reach the customer.'
              : 'Attempts: $logged of $required'
                '${waiting ? ' · wait ${left.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')} more' : waitUntil != null ? ' · wait over' : ''}',
          style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final ch in channels)
            if (ch.$1 != 'call' || hasPhone)
              ActionChip(
                avatar: Icon(ch.$3, size: 16, color: AppColors.forest),
                label: Text(ch.$2, style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.forest)),
                backgroundColor: AppColors.bgSubtle,
                side: const BorderSide(color: AppColors.border),
                onPressed: _contactBusy ? null : () => _logAttempt(ch.$1),
              ),
        ]),
        if (attempts.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final a in attempts)
            Text('• ${a['channel']} at ${formatDate(a['at'], pattern: 'h:mm a')}${(a['note'] ?? '').toString().isNotEmpty ? ' — ${a['note']}' : ''}',
                style: GoogleFonts.poppins(fontSize: 11.5, color: AppColors.text2)),
        ],
        const SizedBox(height: 12),
        GkmButton(
          label: 'Mark customer not available',
          icon: Icons.person_off_rounded,
          outline: true,
          danger: true,
          loading: _acting,
          onTap: canMark ? _markNoShow : null,
        ),
      ]),
    );
  }

  // ── VISIT EXTRAS CARD ─────────────────────────────────────────────────────
  // Paid extras are instructions, in order. Unpaid requests show their status;
  // nothing is added to the booking until the customer pays.
  Widget _buildExtrasCard() {
    final paid = _paidExtras;
    final open = _extraRequests.where((e) => e['status'] != 'paid').toList();
    final active = ['arrived', 'in_progress'].contains(_status);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), border: Border.all(color: AppColors.border), boxShadow: cardShadow()),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 36, height: 36, decoration: BoxDecoration(color: AppColors.earth.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.add_task_rounded, size: 18, color: AppColors.earth)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Extra plants / time', style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text)),
            Text('Only what the customer has paid for', style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
          ])),
        ]),
        if (paid.isNotEmpty) ...[
          const SizedBox(height: 14),
          const FieldLabel('Paid — do these'),
          const SizedBox(height: 6),
          for (var i = 0; i < paid.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${i + 1}.', style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.success)),
                const SizedBox(width: 8),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_extraInstruction(int.tryParse('${paid[i]['extra_plants'] ?? 0}') ?? 0, int.tryParse('${paid[i]['minutes'] ?? 0}') ?? 0),
                      style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
                  Text([
                    if (paid[i]['paid_at'] != null) 'Paid ${formatDate(paid[i]['paid_at'], pattern: 'h:mm a')}',
                    if ((paid[i]['note'] ?? '').toString().isNotEmpty) '${paid[i]['note']}',
                  ].join(' · '), style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
                ])),
              ]),
            ),
        ],
        if (open.isNotEmpty && active) ...[
          const SizedBox(height: 10),
          const FieldLabel('Your requests'),
          const SizedBox(height: 6),
          for (final e in open) _extraRequestRow(e),
        ],
        if (active) ...[
          const SizedBox(height: 12),
          GkmButton(
            label: 'Request extra plants / time',
            icon: Icons.add_rounded,
            outline: true,
            onTap: _openExtraRequestSheet,
          ),
        ],
      ]),
    ).animate().fadeIn(delay: 110.ms);
  }

  Widget _extraRequestRow(Map<String, dynamic> e) {
    final status = '${e['status'] ?? ''}';
    final amount = formatPaise((toNumber(e['total_amount']) * 100).round());
    final (String label, Color color) = switch (status) {
      'requested' => ('Waiting for the customer to pay $amount', AppColors.warning),
      'pending_payment' => ('Customer is paying $amount', AppColors.info),
      'declined' => ('Declined by the customer', AppColors.error),
      'expired' => ('Expired — not paid in time', AppColors.textMuted),
      'cancelled' => ('Cancelled', AppColors.textMuted),
      _ => (status, AppColors.textMuted),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(children: [
        Expanded(child: Text(
          _extraInstruction(int.tryParse('${e['extra_plants'] ?? 0}') ?? 0, int.tryParse('${e['minutes'] ?? 0}') ?? 0),
          style: GoogleFonts.poppins(fontSize: 13, color: AppColors.text2),
        )),
        Flexible(child: Text(label, textAlign: TextAlign.right,
            style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w600, color: color))),
      ]),
    );
  }

  Widget _buildOtpSection() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.gold.withOpacity(0.4), width: 1.5),
        boxShadow: cardShadow(),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 36, height: 36, decoration: BoxDecoration(color: AppColors.forest.withOpacity(0.08), borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.lock_rounded, size: 18, color: AppColors.forest)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Verify Customer OTP', style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text)),
            Text('Ask customer for 4-digit OTP', style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted)),
          ])),
        ]),
        const SizedBox(height: 20),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: List.generate(4, (i) => Padding(
          padding: EdgeInsets.only(left: i == 0 ? 0 : 10),
          child: SizedBox(width: 58, child: TextFormField(
            controller: _otpCtrls[i],
            focusNode: _otpFocus[i],
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            maxLength: 1,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: GoogleFonts.poppins(fontSize: 24, fontWeight: FontWeight.w900, color: AppColors.text),
            decoration: InputDecoration(
              counterText: '',
              contentPadding: const EdgeInsets.symmetric(vertical: 16),
              border:          OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.border)),
              enabledBorder:   OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.border)),
              focusedBorder:   OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.forest, width: 2)),
              filled: true,
              fillColor: _otpCtrls[i].text.isNotEmpty ? AppColors.forest.withOpacity(0.04) : AppColors.bgSubtle,
            ),
            onChanged: (v) {
              if (v.isNotEmpty && i < 3) _otpFocus[i+1].requestFocus();
              if (_otpCtrls.every((c) => c.text.isNotEmpty)) _verifyOtp();
            },
          )),
        ))),
        const SizedBox(height: 20),
        GkmButton(label: 'Verify & Start Visit', loading: _acting, onTap: _verifyOtp),
      ]),
    ).animate().fadeIn(delay: 100.ms).slideY(begin: 0.05, end: 0);
  }

  // ── PHOTOS CARD ───────────────────────────────────────────────────────────
  Widget _buildPhotosCard() {
    final arrivedOnly = _status == 'arrived';
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), border: Border.all(color: AppColors.border), boxShadow: cardShadow()),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 36, height: 36, decoration: BoxDecoration(color: AppColors.info.withOpacity(0.1), borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.camera_alt_rounded, size: 18, color: AppColors.info)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Visit Photos', style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text)),
            Text(arrivedOnly
                ? 'Take at least 1 Before photo to start work'
                : '1 Before photo to start · 1 After photo to complete',
              style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
          ])),
        ]),
        const SizedBox(height: 16),
        _PhotoTypeSection(
          label: 'BEFORE',
          uploaded: _photos['before'] ?? const [],
          pending: _pending.where((p) => p.type == 'before').toList(),
          onAdd: () => _addVisitPhoto('before'),
          onRetry: _uploadPendingPhoto,
          onDelete: _deletePhoto,
        ),
        if (!arrivedOnly) ...[
          const SizedBox(height: 14),
          _PhotoTypeSection(
            label: 'AFTER',
            uploaded: _photos['after'] ?? const [],
            pending: _pending.where((p) => p.type == 'after').toList(),
            onAdd: () => _addVisitPhoto('after'),
            onRetry: _uploadPendingPhoto,
            onDelete: _deletePhoto,
          ),
          const SizedBox(height: 14),
          _PhotoTypeSection(
            label: 'PROBLEM (OPTIONAL)',
            uploaded: _photos['problem'] ?? const [],
            pending: _pending.where((p) => p.type == 'problem').toList(),
            onAdd: () => _addVisitPhoto('problem'),
            onRetry: _uploadPendingPhoto,
            onDelete: _deletePhoto,
          ),
        ],
      ]),
    ).animate().fadeIn(delay: 100.ms);
  }

  // ── VISIT REPORT CARD ─────────────────────────────────────────────────────
  Widget _buildVisitReport() {
    final healthCount = (_report?['health_reports'] as List?)?.length ?? 0;
    final materialsCount = (_report?['materials'] as List?)?.length ?? 0;
    final checklistTotal = _checklistItems.isNotEmpty ? _checklistItems.length : _fallbackChecklist.length;
    final supPhone = _supervisor?['phone']?.toString();

    return Container(
      key: _visitReportKey,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), border: Border.all(color: AppColors.border), boxShadow: cardShadow()),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 36, height: 36, decoration: BoxDecoration(color: AppColors.forest.withOpacity(0.08), borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.assignment_rounded, size: 18, color: AppColors.forest)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Visit Report', style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text)),
            Text('Record what you did during this visit', style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
          ])),
        ]),
        const SizedBox(height: 14),
        _ReportRow(
          icon: Icons.checklist_rounded, color: AppColors.success,
          title: 'Checklist',
          subtitle: _checklistLocked
              ? 'Locked — ask your supervisor to reopen it'
              : '${_checkStatus.length} of $checklistTotal tasks recorded'
                  '${_checklistSavedAt != null ? ' · Saved' : ''}',
          done: _checklistSavedAt != null,
          onTap: _openChecklistSheet,
        ),
        _ReportRow(
          icon: Icons.local_florist_rounded, color: AppColors.forest,
          title: 'Plant Health',
          subtitle: healthCount > 0 ? '$healthCount report${healthCount == 1 ? '' : 's'} submitted' : 'Log plant conditions',
          done: healthCount > 0,
          onTap: _openHealthSheet,
        ),
        _ReportRow(
          icon: Icons.inventory_2_rounded, color: AppColors.info,
          title: 'Materials Used',
          subtitle: materialsCount > 0 ? '$materialsCount item${materialsCount == 1 ? '' : 's'} recorded' : 'Vermicompost, fertiliser, pots...',
          done: materialsCount > 0,
          onTap: _openMaterialsSheet,
        ),
        _ReportRow(
          icon: Icons.add_shopping_cart_rounded, color: AppColors.earth,
          title: 'Customer wants something?',
          subtitle: 'Flowers, pots, repotting… record it for the ops team',
          onTap: _openRequestSheet,
        ),
        _ReportRow(
          icon: Icons.lightbulb_outline_rounded, color: AppColors.goldDark,
          title: 'Suggest Service',
          subtitle: 'Recommend a service to this customer',
          onTap: _openLeadSheet,
        ),
        _ReportRow(
          icon: Icons.report_problem_rounded, color: AppColors.error,
          title: 'Report Issue',
          subtitle: 'Escalate a problem to your supervisor',
          onTap: _openEscalationSheet,
        ),
        if (supPhone != null && supPhone.isNotEmpty)
          _ReportRow(
            icon: Icons.support_agent_rounded, color: AppColors.warning,
            title: 'Call Supervisor',
            subtitle: _supervisor?['name']?.toString() ?? 'Get help on this visit',
            onTap: _callSupervisor,
            isLast: true,
          ),
      ]),
    ).animate().fadeIn(delay: 120.ms);
  }

  // ── COMPLETED CHECKLIST (read-only) ───────────────────────────────────────
  // After completion the server rejects edits (403 "This report is locked…"),
  // so the saved responses are shown as a record of the visit.
  Widget _buildCompletedChecklist() {
    final saved = _savedChecklist!;
    final items = (saved['items'] as List? ?? []).whereType<Map>().toList();
    final nextAction = saved['next_action']?.toString() ?? '';
    final nextDate = DateTime.tryParse(saved['next_action_date']?.toString() ?? '');

    Color statusColor(String s) => s == 'done'
        ? AppColors.success
        : s == 'not_required' ? AppColors.textMuted
        : s == 'recommended' ? AppColors.warning : AppColors.error;
    IconData statusIcon(String s) => s == 'done'
        ? Icons.check_circle_rounded
        : s == 'not_required' ? Icons.remove_circle_outline_rounded : Icons.cancel_rounded;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), border: Border.all(color: AppColors.border), boxShadow: cardShadow()),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 36, height: 36, decoration: BoxDecoration(color: AppColors.forest.withOpacity(0.08), borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.checklist_rounded, size: 18, color: AppColors.forest)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Visit Checklist', style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text)),
            Text('Read-only — the visit is completed', style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
          ])),
          const Icon(Icons.lock_rounded, size: 16, color: AppColors.textFaint),
        ]),
        const SizedBox(height: 14),
        ...items.map((it) {
          final status = it['status']?.toString() ?? '';
          final label = (it['label'] ?? it['key'] ?? '').toString();
          final note = it['note']?.toString() ?? '';
          final color = statusColor(status);
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(statusIcon(status), size: 17, color: color),
                const SizedBox(width: 8),
                Expanded(child: Text(label, style: GoogleFonts.poppins(fontSize: 13, color: AppColors.text2))),
                Text(kChecklistStatusLabels[status] ?? status,
                    style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
              ]),
              if (note.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 25, top: 2),
                  child: Text(note, style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted, fontStyle: FontStyle.italic)),
                ),
            ]),
          );
        }),
        if (nextAction.isNotEmpty || nextDate != null) ...[
          const SizedBox(height: 4),
          const Divider(height: 1),
          const SizedBox(height: 10),
          Text('NEXT ACTION', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
          const SizedBox(height: 4),
          Text(
            [
              if (nextAction.isNotEmpty) nextAction,
              if (nextDate != null) 'by ${_ymd(nextDate)}',
            ].join(' — '),
            style: GoogleFonts.poppins(fontSize: 13, color: AppColors.text2),
          ),
        ],
      ]),
    ).animate().fadeIn(delay: 120.ms);
  }

  Widget _buildCompleteForm() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), border: Border.all(color: AppColors.border), boxShadow: cardShadow()),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 36, height: 36, decoration: BoxDecoration(color: AppColors.success.withOpacity(0.1), borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.check_circle_rounded, size: 18, color: AppColors.success)),
          const SizedBox(width: 12),
          Text('Complete Visit', style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text)),
        ]),
        const SizedBox(height: 20),
        Text('NOTES (OPTIONAL)', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
        const SizedBox(height: 8),
        TextField(
          controller: _notesCtrl,
          maxLines: 3,
          style: GoogleFonts.poppins(fontSize: 14, color: AppColors.text2),
          decoration: const InputDecoration(hintText: 'Any observations about the garden...'),
        ),
        const SizedBox(height: 20),
        GkmButton(label: 'Mark Job Complete', icon: Icons.check_circle_rounded, loading: _acting, onTap: _completeJob),
      ]),
    ).animate().fadeIn(delay: 140.ms);
  }
}

// ── PENDING PHOTO ────────────────────────────────────────────────────────────
class _PendingPhoto {
  final XFile file;
  final String type;
  bool uploading = true;
  bool failed = false;
  final DateTime takenAt = DateTime.now();
  _PendingPhoto(this.file, this.type);
}

// ── PHOTO TYPE SECTION (grid of thumbs + add button) ─────────────────────────
class _PhotoTypeSection extends StatelessWidget {
  final String label;
  final List<Map<String, dynamic>> uploaded;
  final List<_PendingPhoto> pending;
  final VoidCallback onAdd;
  final void Function(_PendingPhoto) onRetry;
  /// Long-press on an uploaded photo removes it (before the report locks).
  final void Function(Map<String, dynamic>)? onDelete;
  const _PhotoTypeSection({
    required this.label, required this.uploaded, required this.pending,
    required this.onAdd, required this.onRetry, this.onDelete,
  });

  String? _url(Map<String, dynamic> p) =>
      (p['url'] ?? p['photo_url'] ?? p['image_url'])?.toString();

  @override
  Widget build(BuildContext context) {
    final count = uploaded.length + pending.length;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Text(label, style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
        const SizedBox(width: 6),
        if (count > 0)
          Text('$count/10', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w600, color: AppColors.textFaint)),
      ]),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        ...uploaded.map((p) {
          final url = _url(p);
          return GestureDetector(
            onLongPress: onDelete == null ? null : () => onDelete!(p),
            child: _thumbFrame(
              border: AppColors.forest,
              child: url != null
                  ? Image.network(url, fit: BoxFit.cover, width: 72, height: 72,
                      errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_rounded, size: 20, color: AppColors.textFaint))
                  : const Icon(Icons.photo_rounded, size: 20, color: AppColors.textFaint),
            ),
          );
        }),
        ...pending.map((p) => GestureDetector(
          onTap: p.failed ? () => onRetry(p) : null,
          child: _thumbFrame(
            border: p.failed ? AppColors.error : AppColors.border,
            child: Stack(fit: StackFit.expand, children: [
              kIsWeb
                  ? Image.network(p.file.path, fit: BoxFit.cover)
                  : Image.file(File(p.file.path), fit: BoxFit.cover),
              Container(color: Colors.black38),
              Center(
                child: p.failed
                    ? const Icon(Icons.refresh_rounded, size: 22, color: Colors.white)
                    : const SizedBox(width: 18, height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
              ),
            ]),
          ),
        )),
        if (count < 10)
          GestureDetector(
            onTap: onAdd,
            child: Container(
              width: 72, height: 72,
              decoration: BoxDecoration(
                color: AppColors.bgSubtle,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: const Icon(Icons.add_a_photo_rounded, size: 20, color: AppColors.textFaint),
            ),
          ),
      ]),
    ]);
  }

  Widget _thumbFrame({required Color border, required Widget child}) => Container(
        width: 72, height: 72,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: border, width: 1.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: child,
      );
}

// ── REPORT ACTION ROW ────────────────────────────────────────────────────────
class _ReportRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title, subtitle;
  final bool done;
  final bool isLast;
  final VoidCallback onTap;
  const _ReportRow({
    required this.icon, required this.color, required this.title,
    required this.subtitle, required this.onTap, this.done = false, this.isLast = false,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () { HapticFeedback.lightImpact(); onTap(); },
      behavior: HitTestBehavior.opaque,
      child: Container(
        margin: EdgeInsets.only(bottom: isLast ? 0 : 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.bgSubtle,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: done ? color.withOpacity(0.4) : AppColors.border),
        ),
        child: Row(children: [
          Container(
            width: 34, height: 34,
            decoration: BoxDecoration(color: color.withOpacity(0.1), borderRadius: BorderRadius.circular(9)),
            child: Icon(icon, size: 17, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.text)),
            Text(subtitle, style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ])),
          if (done)
            const Padding(
              padding: EdgeInsets.only(right: 4),
              child: Icon(Icons.check_circle_rounded, size: 16, color: AppColors.success),
            ),
          const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.textFaint),
        ]),
      ),
    );
  }
}

class _CountBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  const _CountBtn({required this.icon, this.onTap});
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 36, height: 36,
        decoration: BoxDecoration(
          color: onTap != null ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: onTap != null ? AppColors.border : Colors.transparent),
        ),
        child: Icon(icon, size: 18, color: onTap != null ? AppColors.forest : AppColors.textFaint),
      ),
    );
  }
}

// ── SHEET SCAFFOLD (shared chrome for the bottom sheets) ─────────────────────
// ── VISIT EXTRA REQUEST (one-time visits) ────────────────────────────────────
// The gardener asks the customer to add plants and/or time blocks. The price
// comes from the server quote; the customer approves by paying in their app.
class _VisitExtraSheet extends StatefulWidget {
  final int bookingId;
  const _VisitExtraSheet({required this.bookingId});
  @override
  State<_VisitExtraSheet> createState() => _VisitExtraSheetState();
}

class _VisitExtraSheetState extends State<_VisitExtraSheet> {
  final _api = ApiService();
  final _noteCtrl = TextEditingController();
  Map<String, dynamic>? _options;
  Map<String, dynamic>? _quote;
  String? _error;
  int _plants = 0, _blocks = 0;
  bool _quoting = false, _sending = false;
  int _quoteSeq = 0;

  @override
  void initState() {
    super.initState();
    _loadOptions();
  }

  @override
  void dispose() { _noteCtrl.dispose(); super.dispose(); }

  Future<void> _loadOptions() async {
    try {
      final o = await _api.getVisitExtraOptions(widget.bookingId);
      if (mounted) setState(() => _options = o);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  int get _maxBlocks => int.tryParse('${_options?['max_time_blocks'] ?? 0}') ?? 0;
  int get _blockMinutes => int.tryParse('${_options?['time_block_minutes'] ?? 0}') ?? 0;

  String _rupees(dynamic v) => formatPaise((toNumber(v) * 100).round());

  Future<void> _requote() async {
    final seq = ++_quoteSeq;
    if (_plants == 0 && _blocks == 0) { setState(() => _quote = null); return; }
    setState(() => _quoting = true);
    try {
      final q = await _api.quoteVisitExtra(widget.bookingId, extraPlants: _plants, timeBlocks: _blocks);
      if (mounted && seq == _quoteSeq) setState(() { _quote = q; _quoting = false; });
    } on ApiException catch (e) {
      if (mounted && seq == _quoteSeq) { setState(() { _quote = null; _quoting = false; }); showAppToast(context, e.message, isError: true); }
    }
  }

  void _setPlants(int v) { setState(() => _plants = v.clamp(0, 99)); _requote(); }
  void _setBlocks(int v) { setState(() => _blocks = v.clamp(0, _maxBlocks)); _requote(); }

  Future<void> _send() async {
    if (_plants == 0 && _blocks == 0) {
      showAppToast(context, 'Add plants or time first', isError: true);
      return;
    }
    setState(() => _sending = true);
    try {
      final r = await _api.requestVisitExtra(widget.bookingId,
          extraPlants: _plants, timeBlocks: _blocks, note: _noteCtrl.text);
      if (!mounted) return;
      final data = r['data'] is Map ? Map<String, dynamic>.from(r['data']) : <String, dynamic>{};
      final extra = data['extra'] is Map ? Map<String, dynamic>.from(data['extra']) : <String, dynamic>{};
      final amount = data['amount'] ?? extra['total_amount'];
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text('Request sent', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
          content: Text(
            'Tell the customer: ${_rupees(amount)} (incl. GST) for '
            '${_JobDetailScreenState._extraInstruction(_plants, _blocks * _blockMinutes)}.\n'
            'They approve by paying in their app. Do the extra work only after it shows as paid.',
            style: GoogleFonts.poppins(fontSize: 13.5, color: AppColors.text2, height: 1.5),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) { setState(() => _sending = false); showAppToast(context, e.message, isError: true); }
    }
  }

  Widget _counter(String label, String sub, int value, VoidCallback? dec, VoidCallback? inc) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
          Text(sub, style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
        ])),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(color: AppColors.bgSubtle, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.border)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            _CountBtn(icon: Icons.remove, onTap: dec),
            SizedBox(width: 40, child: Text('$value', textAlign: TextAlign.center,
                style: GoogleFonts.poppins(fontSize: 17, fontWeight: FontWeight.w900, color: AppColors.text))),
            _CountBtn(icon: Icons.add, onTap: inc),
          ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final o = _options;
    final children = <Widget>[];
    if (_error != null) {
      children.add(NoticeBox(icon: Icons.error_outline_rounded, color: AppColors.error, text: _error!));
    } else if (o == null) {
      children.add(const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator(color: AppColors.forest))));
    } else if (o['allowed'] != true) {
      children.add(NoticeBox(icon: Icons.block_rounded, color: AppColors.warning,
          text: '${o['reason'] ?? 'Extras are not available on this visit.'}'));
    } else {
      final booked = o['plant_count_booked'];
      final paidExtra = toNumber(o['plants_paid_extra']).toInt();
      children.addAll([
        _counter('Extra plants',
            'Booked: ${booked ?? '?'}${paidExtra > 0 ? ' + $paidExtra already paid' : ''}',
            _plants, _plants > 0 ? () => _setPlants(_plants - 1) : null, () => _setPlants(_plants + 1)),
        if (_maxBlocks > 0)
          _counter('Extra time',
              '$_blockMinutes min per block · up to $_maxBlocks block${_maxBlocks == 1 ? '' : 's'}'
              '${_blocks > 0 ? ' · +${_blocks * _blockMinutes} min' : ''}',
              _blocks, _blocks > 0 ? () => _setBlocks(_blocks - 1) : null, _blocks < _maxBlocks ? () => _setBlocks(_blocks + 1) : null)
        else
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: NoticeBox(icon: Icons.schedule_rounded,
                text: '${o['time_reason'] ?? 'Extra time is not available on this visit.'}'),
          ),
        TextField(
          controller: _noteCtrl,
          maxLength: 300,
          maxLines: 2,
          style: GoogleFonts.poppins(fontSize: 13),
          decoration: const InputDecoration(hintText: 'Note for the customer (e.g. found 6 more plants on the terrace)'),
        ),
        const SizedBox(height: 6),
        if (_quoting)
          const LinearProgressIndicator(color: AppColors.forest)
        else if (_quote != null)
          PremiumCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final l in (_quote!['lines'] as List? ?? const []).whereType<Map>())
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(children: [
                  Expanded(child: Text('${l['description'] ?? l['kind'] ?? ''}',
                      style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2))),
                  Text(_rupees(l['total'] ?? 0),
                      style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.text)),
                ]),
              ),
            if (toNumber(_quote!['gst_amount']) > 0)
              Text('Includes GST ${_rupees(_quote!['gst_amount'])}',
                  style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
            const Divider(height: 16),
            Row(children: [
              Expanded(child: Text('Customer pays', style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.text))),
              Text(_rupees(_quote!['total_amount']),
                  style: GoogleFonts.poppins(fontSize: 18, fontWeight: FontWeight.w900, color: AppColors.forest)),
            ]),
            if (_quote!['beyond_max'] == true)
              Text('Above the price table — ops will confirm the final price.',
                  style: GoogleFonts.poppins(fontSize: 11, color: AppColors.warning)),
            if (_quote!['new_planned_end_at'] != null)
              Text('Visit would end at ${formatDate(_quote!['new_planned_end_at'], pattern: 'h:mm a')}',
                  style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
          ])),
        const SizedBox(height: 14),
        GkmButton(label: 'Send request to customer', icon: Icons.send_rounded, loading: _sending,
            onTap: (_plants > 0 || _blocks > 0) ? _send : null),
        const SizedBox(height: 6),
        Text('Nothing is charged until the customer pays. Unpaid requests expire.',
            style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
      ]);
    }
    return _SheetScaffold(
      title: 'Request extra plants / time',
      subtitle: 'The customer approves by paying in their app',
      children: children,
    );
  }
}

class _SheetScaffold extends StatelessWidget {
  final String title, subtitle;
  final List<Widget> children;
  const _SheetScaffold({required this.title, required this.subtitle, required this.children});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.only(topLeft: Radius.circular(28), topRight: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Center(child: Container(width: 40, height: 4,
                  decoration: BoxDecoration(color: AppColors.border, borderRadius: BorderRadius.circular(99)))),
              const SizedBox(height: 18),
              Text(title, style: GoogleFonts.poppins(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.text)),
              const SizedBox(height: 4),
              Text(subtitle, style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted)),
              const SizedBox(height: 18),
              ...children,
            ]),
          ),
        ),
      ),
    );
  }
}

// ── CHECKLIST SHEET (three-state: Done / Not Required / No) ──────────────────
class _ChecklistSheet extends StatefulWidget {
  final List<Map<String, dynamic>> items;
  final Map<String, String> statuses; // shared with the screen — key → status
  final Map<String, String> notes;    // shared with the screen — key → note
  final Map<String, Map<String, dynamic>> details; // shared — key → material details
  final Map<String, dynamic>? pestControl;
  final TextEditingController nextActionCtrl;
  final DateTime? nextActionDate;
  final ValueChanged<DateTime?> onNextActionDate;
  final bool readOnly;
  final bool lockedByAdmin;
  final Future<bool> Function() onSave;
  const _ChecklistSheet({
    required this.items, required this.statuses, required this.notes,
    required this.details, this.pestControl,
    required this.nextActionCtrl, required this.nextActionDate,
    required this.onNextActionDate, required this.readOnly,
    required this.lockedByAdmin, required this.onSave,
  });
  @override State<_ChecklistSheet> createState() => _ChecklistSheetState();
}
class _ChecklistSheetState extends State<_ChecklistSheet> {
  final Map<String, TextEditingController> _noteCtrls = {};
  final Set<String> _noteOpen = {};
  DateTime? _nextDate;
  bool _saving = false;

  static const _statusColors = <String, Color>{
    'done': AppColors.success,
    'not_required': AppColors.sage,
    'no': AppColors.error,
    'recommended': AppColors.warning,
  };

  /// Answers offered for an item: its server `options`, else the standard
  /// three. A paid treatment that was not bought can't be marked Done.
  List<String> _optionsFor(Map<String, dynamic> item) {
    final raw = item['options'];
    var opts = raw is List
        ? raw.map((e) => '$e').where(kChecklistStatusLabels.containsKey).toList()
        : <String>['done', 'not_required', 'no'];
    if (opts.isEmpty) opts = ['done', 'not_required', 'no'];
    if (item['paid'] == true && item['enabled'] == false) opts = opts.where((o) => o != 'done').toList();
    return opts;
  }

  Widget _detailField(String key, String field, String hint, {TextInputType? type}) {
    final d = widget.details.putIfAbsent(key, () => <String, dynamic>{});
    return TextFormField(
      initialValue: d[field]?.toString() ?? '',
      readOnly: widget.readOnly,
      keyboardType: type,
      style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2),
      decoration: InputDecoration(hintText: hint, isDense: true),
      onChanged: (v) => d[field] = type == null ? v : (num.tryParse(v) ?? v),
    );
  }

  @override
  void initState() {
    super.initState();
    _nextDate = widget.nextActionDate;
    for (final item in widget.items) {
      final key = (item['key'] ?? item['label'] ?? '').toString();
      final ctrl = TextEditingController(text: widget.notes[key] ?? '');
      ctrl.addListener(() {
        final v = ctrl.text;
        if (v.trim().isEmpty) { widget.notes.remove(key); } else { widget.notes[key] = v; }
      });
      _noteCtrls[key] = ctrl;
      if ((widget.notes[key] ?? '').isNotEmpty) _noteOpen.add(key);
    }
  }

  @override
  void dispose() {
    for (final c in _noteCtrls.values) c.dispose();
    super.dispose();
  }

  Future<void> _pickNextDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _nextDate ?? now.add(const Duration(days: 7)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null && mounted) {
      setState(() => _nextDate = picked);
      widget.onNextActionDate(picked);
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final ok = await widget.onSave();
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.pop(context, true);
  }

  Widget _statusChip(String key, String status) {
    final selected = widget.statuses[key] == status;
    final color = _statusColors[status]!;
    return Expanded(
      child: GestureDetector(
        onTap: widget.readOnly ? null : () => setState(() {
          if (selected) {
            widget.statuses.remove(key);
          } else {
            widget.statuses[key] = status;
            // A "No" usually needs a word of explanation — open the note field.
            if (status == 'no') _noteOpen.add(key);
          }
        }),
        child: Container(
          margin: const EdgeInsets.only(right: 6),
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: selected ? color : AppColors.bgSubtle,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: selected ? color : AppColors.border),
          ),
          child: Text(kChecklistStatusLabels[status]!,
              textAlign: TextAlign.center,
              style: GoogleFonts.poppins(
                fontSize: 11, fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? Colors.white : AppColors.text2,
              )),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _SheetScaffold(
      title: 'Visit Checklist',
      subtitle: widget.readOnly
          ? (widget.lockedByAdmin
              ? 'This report is locked. Ask your supervisor to reopen it.'
              : 'Read-only — the visit is completed.')
          : 'Mark each task. Pest inspection is part of every visit.',
      children: [
        ...widget.items.map((item) {
          final key = (item['key'] ?? item['label'] ?? '').toString();
          final label = (item['label'] ?? key).toString();
          final status = widget.statuses[key];
          final noteOpen = _noteOpen.contains(key) || (widget.notes[key] ?? '').isNotEmpty;
          final isInspection = key == 'pest_inspection';
          final unpaidTreatment = item['paid'] == true && item['enabled'] == false;
          final paidTreatment = item['paid'] == true && item['enabled'] == true;
          final showDetails = item['details'] == true && status == 'done';
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: status != null ? _statusColors[status]!.withOpacity(0.05) : AppColors.bgSubtle,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: status != null ? _statusColors[status]!.withOpacity(0.35) : AppColors.border),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(label, style: GoogleFonts.poppins(
                  fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text2))),
                if (!widget.readOnly)
                  GestureDetector(
                    onTap: () => setState(() {
                      if (noteOpen) {
                        _noteOpen.remove(key);
                        _noteCtrls[key]?.clear();
                      } else {
                        _noteOpen.add(key);
                      }
                    }),
                    child: Icon(noteOpen ? Icons.sticky_note_2_rounded : Icons.sticky_note_2_outlined,
                        size: 17, color: noteOpen ? AppColors.forest : AppColors.textFaint),
                  ),
              ]),
              if (isInspection)
                Text('Part of every visit — check all plants for pests.',
                    style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textMuted)),
              if (unpaidTreatment)
                Text('Treatment is a paid service and is not booked on this visit. If you find pests, mark Recommended.',
                    style: GoogleFonts.poppins(fontSize: 11, color: AppColors.warning)),
              if (paidTreatment)
                Text('Paid treatment booked${widget.pestControl?['addon'] is Map ? ' (${widget.pestControl!['addon']['name']})' : ''}.',
                    style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.success)),
              const SizedBox(height: 8),
              Row(children: _optionsFor(item).map((s) => _statusChip(key, s)).toList()),
              if (showDetails) ...[
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(flex: 4, child: _detailField(key, 'material', 'Material used')),
                  const SizedBox(width: 6),
                  Expanded(flex: 2, child: _detailField(key, 'quantity', 'Qty', type: const TextInputType.numberWithOptions(decimal: true))),
                  const SizedBox(width: 6),
                  Expanded(flex: 2, child: _detailField(key, 'unit', 'Unit')),
                ]),
                if (item['material_type'] == 'pest_control') ...[
                  const SizedBox(height: 6),
                  _detailField(key, 'area_treated', 'Area treated (e.g. balcony, 12 pots)'),
                ],
              ],
              if (noteOpen) ...[
                const SizedBox(height: 8),
                widget.readOnly
                    ? Text(widget.notes[key] ?? '', style: GoogleFonts.poppins(fontSize: 12, color: AppColors.textMuted, fontStyle: FontStyle.italic))
                    : TextField(
                        controller: _noteCtrls[key],
                        style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2),
                        decoration: InputDecoration(
                          hintText: status == 'no' ? 'Why not? (recommended)' : 'Note (optional)',
                          isDense: true,
                        ),
                      ),
              ],
            ]),
          );
        }),
        const SizedBox(height: 10),
        Text('NEXT ACTION (OPTIONAL)', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
        const SizedBox(height: 8),
        TextField(
          controller: widget.nextActionCtrl,
          readOnly: widget.readOnly,
          maxLines: 2,
          style: GoogleFonts.poppins(fontSize: 13, color: AppColors.text2),
          decoration: const InputDecoration(hintText: 'e.g. Apply vermicompost on the next visit...'),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: GestureDetector(
              onTap: widget.readOnly ? null : _pickNextDate,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: AppColors.bgSubtle,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _nextDate != null ? AppColors.forest.withOpacity(0.4) : AppColors.border),
                ),
                child: Row(children: [
                  Icon(Icons.event_rounded, size: 16, color: _nextDate != null ? AppColors.forest : AppColors.textFaint),
                  const SizedBox(width: 8),
                  Text(_nextDate != null ? _ymd(_nextDate!) : 'Pick a date (optional)',
                      style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w500,
                          color: _nextDate != null ? AppColors.text2 : AppColors.textFaint)),
                ]),
              ),
            ),
          ),
          if (_nextDate != null && !widget.readOnly)
            GestureDetector(
              onTap: () => setState(() { _nextDate = null; widget.onNextActionDate(null); }),
              child: const Padding(
                padding: EdgeInsets.only(left: 8),
                child: Icon(Icons.close_rounded, size: 18, color: AppColors.textMuted),
              ),
            ),
        ]),
        const SizedBox(height: 16),
        if (widget.readOnly)
          GkmButton(label: 'Close', outline: true, onTap: () => Navigator.pop(context))
        else
          GkmButton(label: 'Save Checklist', icon: Icons.save_rounded, loading: _saving, onTap: _save),
      ],
    );
  }
}

// ── PLANT HEALTH SHEET ───────────────────────────────────────────────────────
class _HealthSheet extends StatefulWidget {
  final int bookingId;
  const _HealthSheet({required this.bookingId});
  @override State<_HealthSheet> createState() => _HealthSheetState();
}
class _HealthSheetState extends State<_HealthSheet> {
  final _api = ApiService();
  final _picker = ImagePicker();
  final _remarksCtrl = TextEditingController();
  final Set<String> _conditions = {};
  String? _overall;
  XFile? _photo;
  bool _submitting = false;

  @override
  void dispose() { _remarksCtrl.dispose(); super.dispose(); }

  Future<void> _pickPhoto() async {
    final f = await _picker.pickImage(source: ImageSource.camera, imageQuality: 80);
    if (f != null && mounted) setState(() => _photo = f);
  }

  Future<void> _submit() async {
    if (_overall == null && _conditions.isEmpty) {
      showAppToast(context, 'Choose the overall plant health', isError: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      String? photoUrl;
      if (_photo != null) {
        final fix = await currentFix();
        final created = await _api.uploadVisitPhoto(
            bookingId: widget.bookingId, photo: _photo!, type: 'health',
            latitude: fix.latitude, longitude: fix.longitude, accuracyM: fix.accuracy);
        photoUrl = (created['url'] ?? created['photo_url'] ?? created['image_url'])?.toString();
      }
      await _api.submitHealthReport(
        widget.bookingId,
        overallCategory: _overall,
        conditions: _conditions.toList(),
        remarks: _remarksCtrl.text.trim(),
        photoUrl: photoUrl,
      );
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) { setState(() => _submitting = false); showAppToast(context, e.message, isError: true); }
    } catch (_) {
      if (mounted) { setState(() => _submitting = false); showAppToast(context, 'Could not save health report', isError: true); }
    }
  }

  @override
  Widget build(BuildContext context) {
    return _SheetScaffold(
      title: 'Plant Health',
      subtitle: 'Overall health, then any symptoms you saw.',
      children: [
        Text('OVERALL', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8, runSpacing: 8,
          children: kPlantHealthCategoryLabels.entries.map((e) {
            final selected = _overall == e.key;
            return ChoiceChip(
              label: Text(e.value, style: GoogleFonts.poppins(fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: selected ? Colors.white : AppColors.text2)),
              selected: selected,
              selectedColor: AppColors.forest,
              backgroundColor: AppColors.bgSubtle,
              showCheckmark: false,
              onSelected: (_) => setState(() => _overall = selected ? null : e.key),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        Text('SYMPTOMS (OPTIONAL)', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8, runSpacing: 8,
          children: kHealthConditionLabels.entries.map((e) {
            final selected = _conditions.contains(e.key);
            return GestureDetector(
              onTap: () => setState(() {
                if (selected) { _conditions.remove(e.key); } else { _conditions.add(e.key); }
              }),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: selected ? AppColors.forest : AppColors.bgSubtle,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: selected ? AppColors.forest : AppColors.border),
                ),
                child: Text(e.value, style: GoogleFonts.poppins(
                  fontSize: 12, fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? Colors.white : AppColors.text2,
                )),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        Text('REMARKS (OPTIONAL)', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
        const SizedBox(height: 8),
        TextField(
          controller: _remarksCtrl,
          maxLines: 3,
          style: GoogleFonts.poppins(fontSize: 14, color: AppColors.text2),
          decoration: const InputDecoration(hintText: 'e.g. Aphids on the rose bushes...'),
        ),
        const SizedBox(height: 16),
        Text('PHOTO (OPTIONAL)', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
        const SizedBox(height: 8),
        GestureDetector(
          onTap: _pickPhoto,
          child: Container(
            height: 90, width: 90,
            decoration: BoxDecoration(
              color: AppColors.bgSubtle,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _photo != null ? AppColors.forest : AppColors.border, width: _photo != null ? 1.5 : 1),
              image: _photo != null
                  ? DecorationImage(
                      image: kIsWeb ? NetworkImage(_photo!.path) : FileImage(File(_photo!.path)) as ImageProvider,
                      fit: BoxFit.cover)
                  : null,
            ),
            child: _photo == null
                ? const Icon(Icons.add_a_photo_rounded, size: 22, color: AppColors.textFaint)
                : null,
          ),
        ),
        const SizedBox(height: 18),
        GkmButton(label: 'Save Health Report', icon: Icons.local_florist_rounded, loading: _submitting, onTap: _submit),
      ],
    );
  }
}

// ── MATERIALS SHEET ──────────────────────────────────────────────────────────
class _MaterialsSheet extends StatefulWidget {
  final int bookingId;
  const _MaterialsSheet({required this.bookingId});
  @override State<_MaterialsSheet> createState() => _MaterialsSheetState();
}
class _MaterialsSheetState extends State<_MaterialsSheet> {
  final _api = ApiService();
  final List<_MaterialRowCtrl> _rows = [_MaterialRowCtrl()];
  bool _submitting = false;

  static const _quickItems = ['Vermicompost', 'Fertiliser', 'Pesticide', 'Pots', 'Other'];

  @override
  void dispose() {
    for (final r in _rows) r.dispose();
    super.dispose();
  }

  void _quickAdd(String name) {
    // Fill the first empty row, otherwise append a new one.
    final target = _rows.where((r) => r.item.text.trim().isEmpty).toList();
    setState(() {
      if (target.isNotEmpty) {
        if (name != 'Other') target.first.item.text = name;
      } else {
        final r = _MaterialRowCtrl();
        if (name != 'Other') r.item.text = name;
        _rows.add(r);
      }
    });
  }

  Future<void> _submit() async {
    final items = <Map<String, dynamic>>[];
    for (final r in _rows) {
      final name = r.item.text.trim();
      if (name.isEmpty) continue;
      final qty = num.tryParse(r.qty.text.trim()) ?? 1;
      final unit = r.unit.text.trim();
      items.add({
        'item': name,
        'quantity': qty,
        if (unit.isNotEmpty) 'unit': unit,
        // Visit report spec §5: compost/fertilizer service history.
        if (r.materialType != null) 'material_type': r.materialType,
        if (r.nextDue != null) 'next_due_date': _ymd(r.nextDue!),
        if (r.area.text.trim().isNotEmpty) 'area_treated': r.area.text.trim(),
        if (r.note.text.trim().isNotEmpty) 'note': r.note.text.trim(),
      });
    }
    if (items.isEmpty) {
      showAppToast(context, 'Add at least one material', isError: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      await _api.submitMaterials(widget.bookingId, items);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) { setState(() => _submitting = false); showAppToast(context, e.message, isError: true); }
    } catch (_) {
      if (mounted) { setState(() => _submitting = false); showAppToast(context, 'Could not save materials', isError: true); }
    }
  }

  @override
  Widget build(BuildContext context) {
    return _SheetScaffold(
      title: 'Materials Used',
      subtitle: 'What did you use or install during this visit?',
      children: [
        Wrap(
          spacing: 8, runSpacing: 8,
          children: _quickItems.map((q) => GestureDetector(
            onTap: () => _quickAdd(q),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: AppColors.forest.withOpacity(0.06),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: AppColors.forest.withOpacity(0.25)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.add_rounded, size: 13, color: AppColors.forest),
                const SizedBox(width: 4),
                Text(q, style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.forest)),
              ]),
            ),
          )).toList(),
        ),
        const SizedBox(height: 14),
        ...List.generate(_rows.length, (i) {
          final r = _rows[i];
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.bgSubtle.withOpacity(0.5),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.borderLight),
            ),
            child: Column(children: [
              Row(children: [
                Expanded(flex: 5, child: TextField(
                  controller: r.item,
                  style: GoogleFonts.poppins(fontSize: 13, color: AppColors.text2),
                  decoration: const InputDecoration(hintText: 'Item', isDense: true),
                )),
                const SizedBox(width: 8),
                Expanded(flex: 2, child: TextField(
                  controller: r.qty,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: GoogleFonts.poppins(fontSize: 13, color: AppColors.text2),
                  decoration: const InputDecoration(hintText: 'Qty', isDense: true),
                )),
                const SizedBox(width: 8),
                Expanded(flex: 3, child: TextField(
                  controller: r.unit,
                  style: GoogleFonts.poppins(fontSize: 13, color: AppColors.text2),
                  decoration: const InputDecoration(hintText: 'Unit (kg)', isDense: true),
                )),
                if (_rows.length > 1)
                  GestureDetector(
                    onTap: () {
                      final removed = _rows.removeAt(i);
                      setState(() {});
                      // Dispose after the frame so the TextFields detach first.
                      WidgetsBinding.instance.addPostFrameCallback((_) => removed.dispose());
                    },
                    child: const Padding(
                      padding: EdgeInsets.only(left: 6),
                      child: Icon(Icons.remove_circle_outline_rounded, size: 20, color: AppColors.error),
                    ),
                  ),
              ]),
              const SizedBox(height: 8),
              // Optional type + next-due date — feed the customer's
              // compost/fertilizer service history (visit report spec §5).
              Row(children: [
                Expanded(child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: r.materialType != null ? AppColors.forest.withOpacity(0.4) : AppColors.border),
                  ),
                  child: DropdownButtonHideUnderline(child: DropdownButton<String?>(
                    value: r.materialType,
                    isExpanded: true,
                    isDense: true,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    hint: Text('Type (optional)', style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textFaint)),
                    icon: const Icon(Icons.expand_more_rounded, size: 16, color: AppColors.textFaint),
                    items: [
                      DropdownMenuItem<String?>(value: null,
                          child: Text('No type', style: GoogleFonts.poppins(fontSize: 11, color: AppColors.textFaint))),
                      ...kMaterialTypeLabels.entries.map((e) => DropdownMenuItem<String?>(
                        value: e.key,
                        child: Text(e.value, style: GoogleFonts.poppins(fontSize: 11, color: AppColors.text2)),
                      )),
                    ],
                    onChanged: (v) => setState(() => r.materialType = v),
                  )),
                )),
                const SizedBox(width: 8),
                Expanded(child: GestureDetector(
                  onTap: () async {
                    final now = DateTime.now();
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: r.nextDue ?? now.add(const Duration(days: 30)),
                      firstDate: now,
                      lastDate: now.add(const Duration(days: 365)),
                    );
                    if (picked != null && mounted) setState(() => r.nextDue = picked);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: r.nextDue != null ? AppColors.forest.withOpacity(0.4) : AppColors.border),
                    ),
                    child: Row(children: [
                      Icon(Icons.event_repeat_rounded, size: 14, color: r.nextDue != null ? AppColors.forest : AppColors.textFaint),
                      const SizedBox(width: 6),
                      Expanded(child: Text(
                        r.nextDue != null ? _ymd(r.nextDue!) : 'Next due (optional)',
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.poppins(fontSize: 11,
                            color: r.nextDue != null ? AppColors.text2 : AppColors.textFaint),
                      )),
                      if (r.nextDue != null)
                        GestureDetector(
                          onTap: () => setState(() => r.nextDue = null),
                          child: const Icon(Icons.close_rounded, size: 14, color: AppColors.textMuted),
                        ),
                    ]),
                  ),
                )),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextField(
                  controller: r.area,
                  style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2),
                  decoration: const InputDecoration(hintText: 'Area treated (optional)', isDense: true),
                )),
                const SizedBox(width: 8),
                Expanded(child: TextField(
                  controller: r.note,
                  style: GoogleFonts.poppins(fontSize: 12, color: AppColors.text2),
                  decoration: const InputDecoration(hintText: 'Note (optional)', isDense: true),
                )),
              ]),
            ]),
          );
        }),
        GestureDetector(
          onTap: () => setState(() => _rows.add(_MaterialRowCtrl())),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.add_circle_outline_rounded, size: 16, color: AppColors.forest),
              const SizedBox(width: 6),
              Text('Add another item', style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.forest)),
            ]),
          ),
        ),
        const SizedBox(height: 14),
        GkmButton(label: 'Save Materials', icon: Icons.inventory_2_rounded, loading: _submitting, onTap: _submit),
      ],
    );
  }
}

class _MaterialRowCtrl {
  final item = TextEditingController();
  final qty = TextEditingController();
  final unit = TextEditingController();
  final area = TextEditingController();
  final note = TextEditingController();
  /// Backend enum (compost, vermicompost, …) — optional.
  String? materialType;
  /// When this material is due again — optional.
  DateTime? nextDue;
  void dispose() { item.dispose(); qty.dispose(); unit.dispose(); area.dispose(); note.dispose(); }
}

// ── SUGGEST SERVICE (LEAD) SHEET ─────────────────────────────────────────────
class _LeadSheet extends StatefulWidget {
  final int bookingId;
  const _LeadSheet({required this.bookingId});
  @override State<_LeadSheet> createState() => _LeadSheetState();
}
class _LeadSheetState extends State<_LeadSheet> {
  final _api = ApiService();
  final _noteCtrl = TextEditingController();
  String? _type;
  bool _submitting = false;

  @override
  void dispose() { _noteCtrl.dispose(); super.dispose(); }

  Future<void> _submit() async {
    if (_type == null) {
      showAppToast(context, 'Select a service type', isError: true);
      return;
    }
    if (_noteCtrl.text.trim().isEmpty) {
      showAppToast(context, 'Add a short note for your supervisor', isError: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      await _api.createLead(bookingId: widget.bookingId, type: _type!, note: _noteCtrl.text.trim());
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) { setState(() => _submitting = false); showAppToast(context, e.message, isError: true); }
    } catch (_) {
      if (mounted) { setState(() => _submitting = false); showAppToast(context, 'Could not send suggestion', isError: true); }
    }
  }

  @override
  Widget build(BuildContext context) {
    return _SheetScaffold(
      title: 'Suggest Service',
      subtitle: 'Recommend an extra service for this customer. Your supervisor will follow up.',
      children: [
        Wrap(
          spacing: 8, runSpacing: 8,
          children: kLeadTypeLabels.entries.map((e) {
            final selected = _type == e.key;
            return GestureDetector(
              onTap: () => setState(() => _type = e.key),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: selected ? AppColors.forest : AppColors.bgSubtle,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: selected ? AppColors.forest : AppColors.border),
                ),
                child: Text(e.value, style: GoogleFonts.poppins(
                  fontSize: 12, fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? Colors.white : AppColors.text2,
                )),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        Text('NOTE', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
        const SizedBox(height: 8),
        TextField(
          controller: _noteCtrl,
          maxLines: 3,
          style: GoogleFonts.poppins(fontSize: 14, color: AppColors.text2),
          decoration: const InputDecoration(hintText: 'e.g. Customer wants 4 large pots for the balcony...'),
        ),
        const SizedBox(height: 18),
        GkmButton(label: 'Send Suggestion', icon: Icons.send_rounded, loading: _submitting, onTap: _submit),
      ],
    );
  }
}

// ── CUSTOMER ADD-ON REQUEST SHEET ────────────────────────────────────────────
// "Customer wants something?" — records an add-on request (flowers, pots,
// repotting…) for the ops team to quote and follow up.
class _CustomerRequestSheet extends StatefulWidget {
  final int bookingId;
  const _CustomerRequestSheet({required this.bookingId});
  @override State<_CustomerRequestSheet> createState() => _CustomerRequestSheetState();
}
class _CustomerRequestSheetState extends State<_CustomerRequestSheet> {
  final _api = ApiService();
  final _detailsCtrl = TextEditingController();
  String? _category;
  bool _submitting = false;

  @override
  void dispose() { _detailsCtrl.dispose(); super.dispose(); }

  Future<void> _submit() async {
    if (_category == null) {
      showAppToast(context, 'Select what the customer wants', isError: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      await _api.createCustomerRequest(
        widget.bookingId,
        category: _category!,
        details: _detailsCtrl.text.trim(),
      );
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) { setState(() => _submitting = false); showAppToast(context, e.message, isError: true); }
    } catch (_) {
      if (mounted) { setState(() => _submitting = false); showAppToast(context, 'Could not record the request', isError: true); }
    }
  }

  @override
  Widget build(BuildContext context) {
    return _SheetScaffold(
      title: 'Customer wants something?',
      subtitle: 'Record it here — the ops team will quote and follow up.',
      children: [
        Wrap(
          spacing: 8, runSpacing: 8,
          children: kRequestCategoryLabels.entries.map((e) {
            final selected = _category == e.key;
            return GestureDetector(
              onTap: () => setState(() => _category = e.key),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: selected ? AppColors.forest : AppColors.bgSubtle,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: selected ? AppColors.forest : AppColors.border),
                ),
                child: Text(e.value, style: GoogleFonts.poppins(
                  fontSize: 12, fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? Colors.white : AppColors.text2,
                )),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        Text('DETAILS', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
        const SizedBox(height: 8),
        TextField(
          controller: _detailsCtrl,
          maxLines: 3,
          style: GoogleFonts.poppins(fontSize: 14, color: AppColors.text2),
          decoration: const InputDecoration(hintText: 'e.g. Wants 2 flowering plants for the balcony...'),
        ),
        const SizedBox(height: 18),
        GkmButton(label: 'Record Request', icon: Icons.add_shopping_cart_rounded, loading: _submitting, onTap: _submit),
      ],
    );
  }
}

// ── REPORT ISSUE (ESCALATION) SHEET ──────────────────────────────────────────
class _EscalationSheet extends StatefulWidget {
  final int bookingId;
  const _EscalationSheet({required this.bookingId});
  @override State<_EscalationSheet> createState() => _EscalationSheetState();
}
class _EscalationSheetState extends State<_EscalationSheet> {
  final _api = ApiService();
  final _picker = ImagePicker();
  final _noteCtrl = TextEditingController();
  String? _type;
  XFile? _photo;
  bool _submitting = false;

  @override
  void dispose() { _noteCtrl.dispose(); super.dispose(); }

  Future<void> _pickPhoto() async {
    final f = await _picker.pickImage(source: ImageSource.camera, imageQuality: 80);
    if (f != null && mounted) setState(() => _photo = f);
  }

  Future<void> _submit() async {
    if (_type == null) {
      showAppToast(context, 'Select the issue type', isError: true);
      return;
    }
    if (_noteCtrl.text.trim().isEmpty) {
      showAppToast(context, 'Describe the issue briefly', isError: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      await _api.createEscalation(
        bookingId: widget.bookingId, type: _type!, note: _noteCtrl.text.trim(), photo: _photo);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) { setState(() => _submitting = false); showAppToast(context, e.message, isError: true); }
    } catch (_) {
      if (mounted) { setState(() => _submitting = false); showAppToast(context, 'Could not report the issue', isError: true); }
    }
  }

  @override
  Widget build(BuildContext context) {
    return _SheetScaffold(
      title: 'Report Issue',
      subtitle: 'This alerts your supervisor immediately.',
      children: [
        Wrap(
          spacing: 8, runSpacing: 8,
          children: kEscalationTypeLabels.entries.map((e) {
            final selected = _type == e.key;
            return GestureDetector(
              onTap: () => setState(() => _type = e.key),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: selected ? AppColors.error : AppColors.bgSubtle,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: selected ? AppColors.error : AppColors.border),
                ),
                child: Text(e.value, style: GoogleFonts.poppins(
                  fontSize: 12, fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? Colors.white : AppColors.text2,
                )),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        Text('WHAT HAPPENED?', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
        const SizedBox(height: 8),
        TextField(
          controller: _noteCtrl,
          maxLines: 3,
          style: GoogleFonts.poppins(fontSize: 14, color: AppColors.text2),
          decoration: const InputDecoration(hintText: 'Describe the problem...'),
        ),
        const SizedBox(height: 16),
        Text('PHOTO (OPTIONAL)', style: GoogleFonts.poppins(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.8)),
        const SizedBox(height: 8),
        GestureDetector(
          onTap: _pickPhoto,
          child: Container(
            height: 90, width: 90,
            decoration: BoxDecoration(
              color: AppColors.bgSubtle,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _photo != null ? AppColors.error : AppColors.border, width: _photo != null ? 1.5 : 1),
              image: _photo != null
                  ? DecorationImage(
                      image: kIsWeb ? NetworkImage(_photo!.path) : FileImage(File(_photo!.path)) as ImageProvider,
                      fit: BoxFit.cover)
                  : null,
            ),
            child: _photo == null
                ? const Icon(Icons.add_a_photo_rounded, size: 22, color: AppColors.textFaint)
                : null,
          ),
        ),
        const SizedBox(height: 18),
        GkmButton(label: 'Report Issue', icon: Icons.report_problem_rounded, danger: true, loading: _submitting, onTap: _submit),
      ],
    );
  }
}
